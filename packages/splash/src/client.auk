/// The page's script (internal): the client that polls, sends events, patches `#splash` and runs
/// hooks, as one string the page carries.

/// `js` without its comment lines (`// …` on a line of their own) and its indentation, so pages
/// don't carry the client's notes. (No line of the client is inside a multi-line string.)
pub fn slim(js: str): str =
  js.lines().map(l => l.trim_start()).filter(l => l != "" && !l.starts_with("//")).join("\n")

/// The client. Polls with `setTimeout` (paused while the tab is hidden, backing off to 5 s while
/// the server is unreachable, when `<html>` gets the class `splash-offline`); sends events as
/// form-encoded POSTs; moves between pages with `history.pushState`; patches `#splash` node by
/// node (`morph`), so an input being typed in keeps its focus, cursor and text, and a drag keeps
/// its card and its current target; runs hooks. Sent without its comment lines and indentation.
pub let CLIENT = slim(r"""
  <script>
  (() => {
    // ---- logging: `splash.log("debug" | "info" | "quiet")` in the console (remembered) ----
    const levels = { quiet: 0, info: 1, debug: 2 };
    const stored = () => { try { return localStorage.getItem("splash-log"); } catch (e) { return null; } };
    let level = levels[stored() || splashLog] ?? 0;
    const say = (min, ...args) => { if (level >= min) console.log("[splash]", ...args); };
    const warn = (...args) => console.warn("[splash]", ...args);
    // hooks may be defined before this script runs (a script in <head>) or after (`with_script`)
    const hooks = (self.splash && self.splash.hooks) || {};
    self.splash = {
      hooks,
      log(l) {
        try { localStorage.setItem("splash-log", l); } catch (e) {}
        level = levels[l] ?? 0;
        console.info("[splash] log level:", l, "(levels: quiet, info, debug)");
      },
      // an event from your own script: Js(name, value) on the server, scoped to el's parts
      // (paced by the element's splash-throttle, if it has one)
      // (it gives a promise of the server's hook_reply, or null; a throttled send gives null)
      send(el, name, value) {
        const go = () => send("event", params("js", scoped(el, name), value == null ? "" : String(value)));
        if (el && el.hasAttribute && el.hasAttribute("splash-throttle")) { later(el, go); return Promise.resolve(null); }
        return go();
      },
      // move to another page of this site without a reload
      go(url) { go(url); },
    };
    const ATTRS = ["splash-click", "splash-change", "splash-input", "splash-submit", "splash-validate", "splash-blur", "splash-focus", "splash-keydown", "splash-keyup", "splash-window-keydown", "splash-click-away", "splash-viewport-bottom", "splash-viewport-top", "splash-drag", "splash-drop", "splash-hook", "splash-show", "splash-hide", "splash-toggle", "splash-toggle-class", "splash-add-class", "splash-remove-class", "splash-set-attr", "splash-remove-attr", "splash-dispatch", "splash-focus-on"];
    // a short readable path to an element, for logs: #splash > ul > li[splash-key=3]
    const where = (n) => {
      const parts = [];
      for (let e = n.nodeType === 1 ? n : n.parentElement; e && e.id !== "splash"; e = e.parentElement) {
        const k = e.getAttribute("splash-key"), p = e.getAttribute("splash-part"), ev = ATTRS.find((x) => e.hasAttribute(x));
        parts.unshift(e.tagName.toLowerCase() + (e.id ? "#" + e.id : "") + (p !== null ? `[splash-part=${p}]` : "") + (k !== null ? `[splash-key=${k}]` : "") + (ev ? `[${ev}=${e.getAttribute(ev)}]` : ""));
      }
      return ["#splash", ...parts].join(" > ") + (n.nodeType === 3 ? " (text)" : "");
    };
    const decode = (body) => body ? Object.fromEntries(new URLSearchParams(body)) : undefined;
    // an event's name inside parts: "cart/add" for splash-click="add" inside splash-part="cart"
    const scoped = (el, name) => {
      const ids = [];
      for (let p = el && el.closest("[splash-part]"); p; p = p.parentElement && p.parentElement.closest("[splash-part]")) ids.unshift(p.getAttribute("splash-part"));
      return [...ids, name].join("/");
    };

    // with push, polling is only a fallback (in case the stream is down)
    // (a browser without EventSource keeps polling at the normal rate)
    // the session cookie is the server's (HttpOnly: no script reads it); on a first visit it is
    // made from this random nonce, sent with every request. A tab keeps its own id.
    const uuid = () => self.crypto && crypto.randomUUID ? crypto.randomUUID()
      : Array.from({ length: 4 }, () => Math.random().toString(36).slice(2)).join("-");
    const nonce = uuid();
    const tab = (() => { try { let t = sessionStorage.getItem("splash-tab"); if (!t) sessionStorage.setItem("splash-tab", t = uuid()); return t; } catch (e) { return nonce; } })();
    const push = splashPush && !!self.EventSource;
    const every = push ? Math.max(splashEvery, 5000) : splashEvery;
    let hash = splashHash, delay = every, timer, sent = 0, shown = 0, lastEvent = 0, offline = false;
    const root = document.documentElement;
    let changes = null;  // what the current patch changed (for logs)
    const note = (what) => { if (changes) changes.push(what); };
    const same = (x, y) => x.nodeType === y.nodeType && x.nodeName === y.nodeName;
    const key = (n) => n.nodeType === 1 ? n.getAttribute("splash-key") ?? (n.id || null) : null;
    // ---- what the page owns, so a patch leaves it be. Classes the client sets for a moment
    // (a drag, a request in flight) are its own: the server's classes (a green unlock, a red
    // conflict) still patch around them. An element can also be owned for a while: classes and
    // `hidden` set by splash-show/hide/toggle and the class attributes, `disabled` and the text of
    // a splash-disable-with button, upload progress, the tabindex that lets a heading take focus.
    // The self-check skips the same things, so it never throws #splash away over them.
    const CLIENT_CLASS = (c) => c === "splash-dragging" || c === "splash-dragover" || c === "splash-loading" || c === "splash-dropping";
    // classes a transition puts on an element for a moment (fade-in, fade-out)
    const passing = new WeakMap();
    const isClient = (el, c) => CLIENT_CLASS(c) || !!(passing.get(el) && passing.get(el).has(c));
    const owned = new WeakMap();  // el -> { add: Set, remove: Set, attrs: Map(name -> value or null), hold }
    const own = (el) => { let o = owned.get(el); if (!o) owned.set(el, o = { add: new Set(), remove: new Set(), attrs: new Map(), hold: false }); return o; };
    const words = (s) => (s || "").split(/\s+/).filter(Boolean);
    // the class an element should have, given the server's: theirs, less what the page took off,
    // plus what it put on, plus its passing classes
    const classFor = (el, server) => {
      const o = owned.get(el), out = words(server).filter((c) => !isClient(el, c) && !(o && o.remove.has(c)));
      if (o) for (const c of o.add) if (!out.includes(c)) out.push(c);
      for (const c of words(el.getAttribute("class"))) if (isClient(el, c) && !out.includes(c)) out.push(c);
      return out.join(" ");
    };
    const sameClass = (x, y) => words(x).sort().join(" ") === words(y).sort().join(" ");
    const ownsAttr = (el, name) => { const o = owned.get(el); return !!(o && o.attrs.has(name)); };
    const held = (el) => { const o = owned.get(el); return !!(o && o.hold); };
    const setOwned = (el, name, value) => {
      own(el).attrs.set(name, value);
      if (value === null) el.removeAttribute(name); else el.setAttribute(name, value);
    };
    const release = (el, name) => { const o = owned.get(el); if (o) o.attrs.delete(name); };
    // ---- transitions: `splash-transition="fade"` puts `fade-in` on an element for the length of
    // its animation when it appears (shown, or added by a patch), and `fade-out` when it goes
    // (hidden, or removed by a patch: then a copy fades where it was). BASE_CSS has fade and
    // slide; write your own `name-in`/`name-out` for others.
    const duration = (el) => {
      const cs = getComputedStyle(el), ms = (v) => Math.max(0, ...v.split(",").map((x) => parseFloat(x) * (x.trim().endsWith("ms") ? 1 : 1000) || 0));
      return Math.max(ms(cs.animationDuration) + ms(cs.animationDelay), ms(cs.transitionDuration) + ms(cs.transitionDelay));
    };
    const pass = (el, cls, then) => {
      let p = passing.get(el);
      if (!p) passing.set(el, p = new Set());
      for (const c of [...p]) { el.classList.remove(c); p.delete(c); }
      p.add(cls);
      el.classList.add(cls);
      const token = {};
      el.splashPass = token;
      setTimeout(() => {
        if (el.splashPass !== token) return;
        el.classList.remove(cls); p.delete(cls);
        if (then) then();
      }, duration(el) + 20);
    };
    const appear = (el) => {
      if (el.nodeType !== 1) return;
      const all = [el, ...el.querySelectorAll("[splash-transition]")].filter((x) => x.hasAttribute("splash-transition"));
      for (const x of all) pass(x, x.getAttribute("splash-transition") + "-in");
    };
    // a node a patch takes away: tell scripts (`splash-removed`), and let a transition play on a copy
    const bye = (n) => {
      if (n.nodeType !== 1) return;
      for (const x of [n, ...n.querySelectorAll("[splash-removed]")]) if (x.hasAttribute("splash-removed")) x.dispatchEvent(new CustomEvent(x.getAttribute("splash-removed"), { bubbles: true }));
      const t = n.getAttribute("splash-transition");
      if (!t || !n.isConnected || !n.getClientRects().length) return;
      const r = n.getBoundingClientRect(), ghost = n.cloneNode(true);
      ghost.removeAttribute("id"); ghost.removeAttribute("splash-key");
      ghost.style.cssText += `;position:fixed;left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px;margin:0;pointer-events:none;box-sizing:border-box;`;
      document.body.appendChild(ghost);
      pass(ghost, t + "-out", () => ghost.remove());
    };
    let gesture = null; // { id, el, x, y, armed, over } while a pointer is down on splash-drag
    const pinning = (n) => !!(gesture && gesture.armed && (n === gesture.el || n === gesture.over));
    const morph = (a, b) => {
      if (!same(a, b)) {
        if (pinning(a)) { warn(`kept ${where(a)} through the patch: a drag is holding it`); return; }
        note(`replaced ${where(a)}`); const c = b.cloneNode(true); bye(a); a.replaceWith(c); appear(c); return;
      }
      if (a.nodeType === 3 || a.nodeType === 8) {
        if (a.nodeValue !== b.nodeValue) { note(`text ${where(a)}: ${JSON.stringify(a.nodeValue)} -> ${JSON.stringify(b.nodeValue)}`); a.nodeValue = b.nodeValue; }
        return;
      }
      if (a.nodeType !== 1) return;
      const resetWas = a.getAttribute("splash-reset");
      for (const { name } of [...a.attributes]) if (!b.hasAttribute(name) && name !== "class" && !ownsAttr(a, name)) { note(`removed ${name} on ${where(a)}`); a.removeAttribute(name); }
      for (const { name, value } of [...b.attributes]) {
        if (name !== "class" && !ownsAttr(a, name) && a.getAttribute(name) !== value) { note(`set ${name}=${JSON.stringify(value)} on ${where(a)}`); a.setAttribute(name, value); }
      }
      const cls = classFor(a, b.getAttribute("class"));
      if ((a.getAttribute("class") || "") !== cls) { note(`set class=${JSON.stringify(cls)} on ${where(a)}`); if (cls) a.setAttribute("class", cls); else a.removeAttribute("class"); }
      // what's inside belongs to a script (a chart, an editor), or to the page for now (a button
      // showing its splash-disable-with text): leave it alone
      if (a.hasAttribute("splash-ignore") || held(a)) return;
      // a list the server adds to: rows it sends that the page has are patched where they are,
      // new ones go at the end (or the start); rows it no longer sends stay
      // (a row with `splash-delete` takes the page's row with its key away; `splash-limit="n"`
      // keeps the newest n rows; a new `splash-reset` value starts the list over)
      const grow = a.getAttribute("splash-update");
      if (grow === "append" || grow === "prepend") {
        const del = (n) => n.nodeType === 1 && n.hasAttribute("splash-delete");
        if ((b.getAttribute("splash-reset") ?? null) !== resetWas) {
          note(`started ${where(a)} over (splash-reset)`);
          for (const c of [...a.childNodes]) { bye(c); c.remove(); }
          for (const n of b.childNodes) if (!del(n)) { const c = n.cloneNode(true); a.appendChild(c); appear(c); }
          return;
        }
        const scrolls = a.scrollHeight > a.clientHeight + 1, sh = a.scrollHeight, st = a.scrollTop;
        const have = new Map();
        for (const c of a.childNodes) { const k = key(c); if (k !== null) have.set(k, c); }
        const fresh = [];
        for (const n of b.childNodes) {
          const k = key(n);
          if (k !== null && del(n)) { const c = have.get(k); if (c) { note(`removed ${where(c)}`); bye(c); c.remove(); have.delete(k); } }
          else if (k !== null && have.has(k)) morph(have.get(k), n);
          else if (k !== null) fresh.push(n.cloneNode(true));
          else if (n.nodeType === 1) warn(`${where(a)} has splash-update="${grow}": give its rows a splash-key (or id), or they can't be added`);
        }
        const first = a.firstChild;
        for (const c of fresh) { if (grow === "append") a.appendChild(c); else a.insertBefore(c, first); note(`added ${where(c)}`); appear(c); }
        const limit = parseInt(a.getAttribute("splash-limit"), 10);
        if (limit >= 0) {
          const rows = [...a.childNodes].filter((c) => key(c) !== null);
          const extra = rows.length - limit;
          const cut = grow === "append" ? rows.slice(0, Math.max(0, extra)) : rows.slice(rows.length - Math.max(0, extra));
          for (const c of cut) { note(`removed ${where(c)} (splash-limit)`); c.remove(); }
        }
        // rows added above, in a list that scrolls: the rows in view stay in view
        if (grow === "prepend" && scrolls && fresh.length) a.scrollTop = st + (a.scrollHeight - sh);
        return;
      }
      // children: keyed ones (`splash-key`, or `id`) are matched by key, wherever they moved;
      // the rest by position, looking a few nodes ahead for one inserted or removed, so the
      // nodes after it (a field being typed in) stay themselves
      const keyed = new Map();
      for (const c of a.childNodes) { const k = key(c); if (k !== null) keyed.set(k, c); }
      const news = [...b.childNodes];
      let i = 0;
      for (let j = 0; j < news.length; j++) {
        const n = news[j], k = key(n);
        let cur = a.childNodes[i] || null, match = null;
        if (k !== null) { match = keyed.get(k) || null; keyed.delete(k); }
        else if (cur && key(cur) === null) {
          if (same(cur, n)) match = cur;
          else if (!news.slice(j + 1, j + 4).some((x) => key(x) === null && same(x, cur))) {
            // not an insertion: were nodes removed before one like n?
            const gone = [cur];
            for (let s = cur.nextSibling, t = 0; s && t < 3; s = s.nextSibling, t++) {
              if (key(s) === null && same(s, n)) { match = s; break; }
              gone.push(s);
            }
            if (match) { for (const g of gone) { note(`removed ${where(g)}`); bye(g); g.remove(); } cur = match; }
            else match = cur;  // morph replaces it
          }
        }
        if (match) { if (match !== cur) { note(`moved ${where(match)}`); a.insertBefore(match, cur); } morph(match, n); }
        else { const c = n.cloneNode(true); a.insertBefore(c, cur); note(`added ${where(c)}`); appear(c); }
        i++;
      }
      while (a.childNodes.length > i) {
        if (pinning(a.lastChild)) { warn(`kept ${where(a.lastChild)} through the patch: a drag is holding it`); break; }
        note(`removed ${where(a.lastChild)}`); bye(a.lastChild); a.lastChild.remove();
      }
      // a field the server owns (an event field) shows the server's state: browsers display a
      // field's current state, which stops following its attributes once touched (an option the
      // user picked ignores `selected` from then on). Spared: only a text field being typed in
      // (focused, in a focused window). A choice (select, checkbox, radio) was sent the moment it
      // was made, and keeps focus long after, so it always follows the server.
      const choice = a.tagName === "SELECT" || a.type === "checkbox" || a.type === "radio";
      const typing = !choice && a === document.activeElement && document.hasFocus();
      if ((a.hasAttribute("splash-change") || a.hasAttribute("splash-input")) && !typing) {
        if (a.tagName === "SELECT") {
          if (a.selectedIndex !== b.selectedIndex) { note(`synced ${where(a)}: option ${a.selectedIndex} -> ${b.selectedIndex}`); a.selectedIndex = b.selectedIndex; }
        } else if (a.type === "checkbox" || a.type === "radio") {
          if (a.checked !== b.hasAttribute("checked")) { note(`synced ${where(a)}: checked ${a.checked} -> ${!a.checked}`); a.checked = b.hasAttribute("checked"); }
        } else if (a.tagName === "TEXTAREA") {
          if (a.value !== b.textContent) { note(`synced ${where(a)}: value`); a.value = b.textContent; }
        } else if ("value" in a) {
          const v = b.getAttribute("value") ?? "";
          if (a.value !== v) { note(`synced ${where(a)}: ${JSON.stringify(a.value)} -> ${JSON.stringify(v)}`); a.value = v; }
        }
      } else if (a.hasAttribute("splash-change") || a.hasAttribute("splash-input")) {
        say(2, `kept ${where(a)} as is: it's being typed in`);
      }
    };
    // the first place two trees differ (null: none), for the self-check
    const differ = (a, b) => {
      if (!same(a, b)) return `${where(a)}: <${a.nodeName}> where the server has <${b.nodeName}>`;
      if ((a.nodeType === 3 || a.nodeType === 8) && a.nodeValue !== b.nodeValue) return `${where(a)}: ${JSON.stringify(a.nodeValue)} where the server has ${JSON.stringify(b.nodeValue)}`;
      if (a.nodeType === 1) {
        if (!sameClass(a.getAttribute("class"), classFor(a, b.getAttribute("class")))) return `${where(a)}: class=${JSON.stringify(a.getAttribute("class"))} where the server has ${JSON.stringify(b.getAttribute("class"))}`;
        for (const { name, value } of [...b.attributes]) {
          if (name !== "class" && !ownsAttr(a, name) && a.getAttribute(name) !== value) return `${where(a)}: ${name}=${JSON.stringify(a.getAttribute(name))} where the server has ${JSON.stringify(value)}`;
        }
        for (const { name } of [...a.attributes]) if (name !== "class" && !b.hasAttribute(name) && !ownsAttr(a, name)) return `${where(a)}: extra attribute ${name}`;
        if (a.hasAttribute("splash-ignore") || held(a)) return null;
        const grow = a.getAttribute("splash-update");
        if (grow === "append" || grow === "prepend") return null;
        if (a.childNodes.length !== b.childNodes.length) return `${where(a)}: ${a.childNodes.length} children where the server has ${b.childNodes.length}`;
        for (let i = 0; i < a.childNodes.length; i++) { const d = differ(a.childNodes[i], b.childNodes[i]); if (d) return d; }
      }
      return null;
    };

    // ---- hooks: splash.hooks.name = { mounted() {}, updated() {}, destroyed() {} } ----
    // `this.el` is the element, `this.send(name, value)` sends Js(name, value). `updated` runs
    // when the server changed the element's attributes (pass data in data-* attributes).
    const live = new Map();
    // what the server pushed (`push_event`): to every hook that asked with this.handleEvent(name, fn),
    // and as a DOM event `splash:<name>` on window
    const deliver = (name, payload) => {
      say(1, `pushed ${name}:`, payload);
      for (const [, h] of live) for (const [n, fn] of h.handlers) if (n === name) { try { fn.call(h.ctx, payload); } catch (e) { warn(`hook ${h.name}: handleEvent(${JSON.stringify(name)}) failed:`, e); } }
      dispatchEvent(new CustomEvent("splash:" + name, { detail: payload }));
    };
    const attrs = (el) => [...el.attributes].map((x) => x.name + "=" + x.value).join("\n");
    const call = (h, fn) => { try { if (typeof h.ctx[fn] === "function") h.ctx[fn](); } catch (e) { warn(`hook ${h.name}: ${fn} failed:`, e); } };
    const runHooks = () => {
      const top = document.getElementById("splash");
      const els = top ? [...top.querySelectorAll("[splash-hook]")] : [];
      const now = new Set(els);
      for (const [el, h] of live) if (!now.has(el) || el.getAttribute("splash-hook") !== h.name) { live.delete(el); say(1, `hook ${h.name}: destroyed`); call(h, "destroyed"); }
      for (const el of els) {
        const name = el.getAttribute("splash-hook"), h = live.get(el);
        if (!h) {
          const def = hooks[name];
          if (!def) { warn(`no hook named ${JSON.stringify(name)} (define splash.hooks[${JSON.stringify(name)}] = { mounted() {...} })`); continue; }
          const fresh = { name, attrs: attrs(el), handlers: [] };
          const ctx = Object.assign(Object.create(def), { el, send: (n, v) => self.splash.send(el, n, v), handleEvent: (n, fn) => { fresh.handlers.push([n, fn]); } });
          fresh.ctx = ctx;
          live.set(el, fresh);
          say(1, `hook ${name}: mounted on ${where(el)}`);
          call(fresh, "mounted");
        } else if (h.attrs !== attrs(el)) {
          h.attrs = attrs(el);
          say(2, `hook ${name}: updated`);
          call(h, "updated");
        }
      }
      // `splash-mounted="name"`: a DOM event `name` on the element when it appears
      if (top) for (const el of top.querySelectorAll("[splash-mounted]")) if (!mountedSeen.has(el)) { mountedSeen.add(el); el.dispatchEvent(new CustomEvent(el.getAttribute("splash-mounted"), { bubbles: true })); }
    };
    const mountedSeen = new WeakSet();

    // ---- flash: a message the server sent with an answer ----
    // shown in a live region that's on the page from the start, so screen readers announce it
    let region = null;
    const toast = (msg, kind) => {
      say(1, "flash:", msg, kind ? `(${kind})` : "");
      if (region && !region.isConnected) region = null;
      makeRegion();
      const t = document.createElement("div");
      t.className = "splash-flash" + (kind ? " splash-flash-" + kind.replace(/[^\w-]/g, "") : "");
      if (kind === "error") t.setAttribute("role", "alert");
      t.textContent = msg;
      region.appendChild(t);
      setTimeout(() => t.remove(), 4000);
    };
    // the region must exist before the message for it to be announced
    const makeRegion = () => { if (!region) { region = document.createElement("div"); region.id = "splash-flash"; region.setAttribute("role", "status"); region.setAttribute("aria-live", "polite"); document.body.appendChild(region); } };

    // ---- splash-disable-with: the button says so, and can't be pressed, until the answer is in ----
    const disable = (el) => {
      const els = el.tagName === "FORM" ? [...el.querySelectorAll("[splash-disable-with]")] : el.hasAttribute("splash-disable-with") ? [el] : [];
      const undo = [];
      for (const b of els) {
        const o = own(b);
        if (o.hold) continue;
        const was = { html: b.innerHTML, disabled: b.hasAttribute("disabled") };
        o.hold = true;
        setOwned(b, "disabled", "");
        b.textContent = b.getAttribute("splash-disable-with");
        undo.push(() => {
          if (!o.hold) return;
          o.hold = false;
          b.innerHTML = was.html;
          release(b, "disabled");
          if (!was.disabled) b.removeAttribute("disabled");
        });
      }
      return () => { for (const u of undo) u(); };
    };

    // a page's own check before it sends: `splash-confirm="Delete it?"`
    const confirmed = (el) => !el || !el.hasAttribute("splash-confirm") || confirm(el.getAttribute("splash-confirm"));

    // the FNV-1a of a string's UTF-16 units, as the server computes it for a diff
    const fnv = (s) => { let h = 0x811c9dc5; for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193) >>> 0; return h; };
    // the texts of the views this page showed lately, as the server sent them, by hash: a diff
    // applies to the view its request was sent from (a full page load's text isn't known)
    const texts = new Map();
    const remember = (h, text) => {
      if (text === null || !h) return;
      texts.delete(h);
      texts.set(h, text);
      while (texts.size > 8) texts.delete(texts.keys().next().value);
    };
    const MAIN = '<main id="splash">', END = "</" + "main>";
    // (the head, when sent, comes first, and its stylesheet ends at the first </style>)
    const viewOf = (text, head) => {
      const from = head ? text.indexOf("</style>") : 0, i = text.indexOf(MAIN, from < 0 ? 0 : from);
      return i < 0 || !text.endsWith(END) ? null : text.slice(i + MAIN.length, text.length - END.length);
    };

    // XMLHttpRequest, for a body whose upload progress matters, as a fetch-like answer
    const upload = (url, opts, onProgress) => new Promise((resolve, reject) => {
      const x = new XMLHttpRequest();
      x.open(opts.method, url);
      for (const k in opts.headers) x.setRequestHeader(k, opts.headers[k]);
      x.upload.onprogress = (e) => { if (e.lengthComputable) onProgress(e.loaded / e.total); };
      x.onload = () => resolve({ ok: x.status >= 200 && x.status < 300, status: x.status, headers: { get: (k) => x.getResponseHeader(k) }, text: async () => x.responseText });
      x.onerror = () => reject(new Error("network error"));
      x.send(opts.body);
    });

    // `el`: the element that sent an event, marked `splash-loading` until the answer is in;
    // `after(ok)`: runs once the answer is in (and patched), or the request failed;
    // `opts.undo`: gives back what the page took for the request (a disabled button), just before
    // the answer is patched in; `opts.progress(fraction)`: the upload's progress
    const send = async (kind, body, el, after, opts = {}) => {
      const my = ++sent, t0 = performance.now();
      if (kind !== "poll") lastEvent = my;
      const base = hash, headers = { "x-splash": kind, "x-splash-hash": hash, "x-splash-seq": String(my), "x-splash-nonce": nonce, "x-splash-tab": tab };
      if (texts.has(base)) headers["x-splash-text"] = "1";
      if (body) headers["content-type"] = "application/x-www-form-urlencoded";
      say(kind === "poll" ? 2 : 1, `#${my} -> ${kind} ${kind === "nav" ? location.pathname + location.search : ""}`, ...(body && body.length < 4096 ? [decode(body)] : body ? [`(${body.length} bytes)`] : []), `(page shows ${hash || "nothing yet"})`);
      if (el) { el.classList.add("splash-loading"); el.setAttribute("aria-busy", "true"); own(el).attrs.set("aria-busy", "true"); }
      const undo = () => { if (opts.undo) { opts.undo(); opts.undo = null; } };
      let ok = false, reply = null, pushes = [];
      try {
        const how = { method: body ? "POST" : "GET", headers, body };
        const r = opts.progress ? await upload(location.href, how, opts.progress) : await fetch(location.href, how);
        ok = r.ok;
        const rep = r.headers.get("x-splash-reply");
        if (rep !== null) reply = decodeURIComponent(rep);
        const pushed = r.headers.get("x-splash-push");
        if (pushed) pushes = [...new URLSearchParams(pushed)];
        if (offline) { offline = false; say(1, "server reachable again"); setTimeout(recover, 0); }
        root.classList.remove("splash-offline");
        delay = every;
        const ms = Math.round(performance.now() - t0);
        const flash = r.headers.get("x-splash-flash"), flashKind = r.headers.get("x-splash-flash-kind");
        if (flash) toast(decodeURIComponent(flash), flashKind ? decodeURIComponent(flashKind) : "");
        const to = r.headers.get("x-splash-goto");
        if (to) { say(1, `#${my} <- ${r.status} in ${ms} ms: go to ${to}`); go(to); return reply; }
        if (r.status === 429) { say(1, `#${my} <- 429 in ${ms} ms: the server is busy with this page's earlier requests; dropped`); return reply; }
        // a later request's answer is already on the page, or this one was sent before the
        // latest event and shows the state from before it
        if (my < shown || my < lastEvent) {
          say(1, `#${my} <- ${r.status} in ${ms} ms: dropped, ` + (my < shown ? `a newer answer (#${shown}) is on the page` : `sent before event #${lastEvent}, so it shows the state from before it`));
          return reply;
        }
        shown = my;
        // the server changed the URL without a move (`patch`): this answer is that URL's view
        const patchTo = r.headers.get("x-splash-patch");
        if (patchTo) {
          const u = new URL(patchTo, location.href);
          if (u.origin === location.origin && u.href !== location.href) {
            say(1, `#${my}: URL now ${u.pathname + u.search}`);
            clearTimeout(saving); saveScroll();
            if (r.headers.get("x-splash-replace")) history.replaceState({}, "", u.href); else history.pushState({}, "", u.href);
          }
        }
        if (r.status === 204) { say(2, `#${my} <- 204 in ${ms} ms: unchanged`); return reply; }
        const topicsNow = r.headers.get("x-splash-topics");
        if (topicsNow !== null && topicsNow !== topics) { topics = topicsNow; say(1, "topics now:", topics || "(all)"); listen(); }
        let text = await r.text();
        let view;
        if (r.headers.get("x-splash-diff")) {
          // a diff against the view this request was sent from: "check;at,cut,len;..." and a
          // newline, then the replacements' text, one after another
          const nl = text.indexOf("\n"), [check, ...hunks] = text.slice(0, nl).split(";");
          const old = texts.get(base);
          view = null;
          if (old !== undefined) {
            const parts = [];
            let pos = 0, from = nl + 1;
            for (const h of hunks) {
              const [at, cut, len] = h.split(",").map(Number);
              parts.push(old.slice(pos, at), text.slice(from, from + len));
              pos = at + cut; from += len;
            }
            parts.push(old.slice(pos));
            view = parts.join("");
          }
          if (view === null || fnv(view) !== Number(check)) {
            warn(`#${my}: a diff didn't apply to view ${base}; asking for the whole view`);
            texts.delete(base); hash = ""; now(); return reply;
          }
          say(2, `#${my}: a diff of ${text.length} chars made a view of ${view.length}`);
          text = "<title>" + (r.headers.get("x-splash-title") ? decodeURIComponent(r.headers.get("x-splash-title")).replace(/&/g, "&amp;").replace(/</g, "&lt;") : document.title) + "</title>" + MAIN + view + END;
        } else view = viewOf(text, r.headers.get("x-splash-head") !== "same");
        const doc = new DOMParser().parseFromString(text, "text/html");
        if (doc.title && doc.title !== document.title) document.title = doc.title;
        const now_ = document.getElementById("splash"), next = doc.getElementById("splash");
        const newHash = r.headers.get("x-splash-hash") || "";
        undo();
        if (now_ && next) {
          changes = [];
          morph(now_, next);
          const done = changes; changes = null;
          if (done.length) say(1, `#${my} <- ${r.status} in ${ms} ms (${text.length} bytes): view ${newHash}, ${done.length} change(s)`, level >= 2 ? done : "");
          else say(2, `#${my} <- ${r.status} in ${ms} ms: view ${newHash}, nothing to change`);
          // self-check: the page must now match the server's view; if not, say where, and heal
          // by taking the server's version whole
          const live = document.getElementById("splash"), d = differ(live, next);
          if (d) {
            if (gesture && gesture.armed) {
              warn(`#${my}: after patching, the page doesn't match the server's view: ${d}. A drag is in progress, so the tree stays. (Please report this: it's a splash bug.)`);
            } else {
              warn(`#${my}: after patching, the page doesn't match the server's view: ${d}. Replacing it whole. (Please report this: it's a splash bug.)`);
              live.replaceWith(document.importNode(next, true));
            }
          }
          hash = newHash;
          remember(newHash, view);
          runHooks();
          bottoms();
          tops();
        }
        // the head: sent only when it changed
        if (r.headers.get("x-splash-head") !== "same") {
          // linked stylesheets: follow the new page's list (an edited asset has a new ?v=)
          const hrefs = (d) => [...d.querySelectorAll("link[data-splash]")].map((l) => l.getAttribute("href"));
          if (hrefs(document).join("\n") !== hrefs(doc).join("\n")) {
            say(1, "stylesheets now:", hrefs(doc));
            const css = document.getElementById("splash-css");
            for (const l of document.querySelectorAll("link[data-splash]")) l.remove();
            for (const l of doc.querySelectorAll("link[data-splash]")) document.head.insertBefore(l.cloneNode(true), css);
          }
          const cs = document.getElementById("splash-css"), ns = doc.getElementById("splash-css");
          if (ns && !cs) document.head.appendChild(ns.cloneNode(true));
          else if (cs && !ns) cs.remove();
          else if (cs && ns && cs.textContent !== ns.textContent) { say(1, "stylesheet (CSS) changed"); cs.textContent = ns.textContent; }
        }
      } catch (e) {
        root.classList.add("splash-offline");
        delay = Math.min(delay * 2, 5000);
        if (!offline) { offline = true; say(1, `#${my}: server unreachable (${e.message || e}); retrying every ${delay / 1000} s or less`); }
        else say(2, `#${my}: still unreachable; next try in ${delay} ms`);
      } finally {
        undo();
        if (el) { el.classList.remove("splash-loading"); release(el, "aria-busy"); el.removeAttribute("aria-busy"); }
        if (after) after(ok);
        for (const [n, v] of pushes) deliver(n, v);
      }
      return reply;
    };
    const params = (kind, name, value, more) => new URLSearchParams({ "splash-kind": kind, "splash-event": name, value, ...more }).toString();
    const busy = (el) => el.classList.contains("splash-loading");
    // a form's fields; with `files`, its files too, base64 (field "splash-file:<name>:<i>")
    const b64 = async (file) => {
      const u8 = new Uint8Array(await file.arrayBuffer());
      let s = "";
      for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
      return btoa(s);
    };
    // `refs`: for fields whose files went to a splash-upload-url, what it answered for each
    const fields = async (f, kind, name, files, refs = {}) => {
      const p = new URLSearchParams(), names = {};
      for (const [k, v] of new FormData(f)) {
        if (typeof v === "string") { p.append(k, v); continue; }
        if (!v.name && !v.size) continue;  // a file field left empty
        const list = names[k] = names[k] || [];
        if (files && !refs[k]) p.append(`splash-file:${k}:${list.length}`, `${v.name}\n${v.type}\n${await b64(v)}`);
        list.push(v.name);
      }
      for (const k in names) p.set(k, names[k].join(", "));
      for (const k in refs) refs[k].forEach((r, i) => p.append(`splash-ref:${k}:${i}`, r));
      if (kind === "validate") p.set("splash-used", [...touched(f)].join(","));
      p.set("splash-kind", kind);
      p.set("splash-event", name);
      return p.toString();
    };
    // the fields of a form the user has been at (typed in, or left): `used` on the server
    const touchedBy = new WeakMap();
    const touched = (f) => { let t = touchedBy.get(f); if (!t) touchedBy.set(f, t = new Set()); return t; };
    const touch = (e) => { const t = e.target, f = t && t.form; if (f && t.name) touched(f).add(t.name); };
    document.addEventListener("input", touch, true);
    document.addEventListener("focusout", touch, true);
    // back from offline (the server restarted, and its state with it): forms with something typed
    // in send it again, so the server's view catches up (`splash-recover="name"` to name the
    // event; a `splash-validate` form sends its Validate)
    const dirty = (f) => [...f.elements].some((x) => x.type === "checkbox" || x.type === "radio" ? x.checked !== x.defaultChecked
      : x.tagName === "SELECT" ? [...x.options].some((o) => o.selected !== o.defaultSelected) : x.type !== "file" && "defaultValue" in x && x.value !== x.defaultValue);
    const recover = async () => {
      for (const f of document.querySelectorAll("#splash form[splash-validate], #splash form[splash-recover]")) {
        if (!dirty(f)) continue;
        const n = f.getAttribute("splash-recover") || f.getAttribute("splash-validate");
        say(1, `recovering ${where(f)}: sending what was typed again`);
        send("event", await fields(f, "validate", scoped(f, n), false));
      }
    };
    const poll = async () => {
      if (!document.hidden) await send("poll");
      timer = setTimeout(poll, delay);
    };
    const now = () => { clearTimeout(timer); poll(); };
    document.addEventListener("visibilitychange", () => { if (!document.hidden) { say(2, "tab visible again: refreshing"); now(); } });
    // push: the server says something changed; fetch now (EventSource reconnects by itself). The
    // stream names the page's topics, and is opened again when the view names others.
    let es = null, topics = splashTopics;
    function listen() {
      if (!push) return;
      if (es) es.close();
      es = new EventSource(location.pathname + "?splash=events" + (topics ? "&topics=" + encodeURIComponent(topics) : ""));
      es.onopen = () => say(2, "push stream open" + (topics ? " for " + topics : ""));
      es.onerror = () => say(2, "push stream interrupted (the browser reconnects by itself)");
      es.onmessage = (e) => { say(1, `push <- ${e.data}`); if (!document.hidden) now(); };
    }
    listen();

    // ---- moving between pages: splash-nav links, back and forward, the server's redirects ----
    // Each history entry remembers its scroll position, and Back puts it back. A move puts focus
    // on the new page's `autofocus` element, else its first heading, else #splash, so a screen
    // reader starts reading the new page.
    if ("scrollRestoration" in history) history.scrollRestoration = "manual";
    let saving = 0;
    const saveScroll = () => {
      saving = 0;
      try { history.replaceState({ ...(history.state || {}), splashScroll: [scrollX, scrollY] }, ""); } catch (e) {}
    };
    addEventListener("scroll", () => { if (!saving) saving = setTimeout(saveScroll, 200); }, { passive: true });
    const focusPage = () => {
      const top = document.getElementById("splash");
      if (!top) return;
      const t = top.querySelector("[autofocus]") || top.querySelector("h1") || top;
      if (t.tabIndex < 0 && !t.hasAttribute("tabindex")) setOwned(t, "tabindex", "-1");
      t.focus({ preventScroll: true });
    };
    const go = (url, back, replace) => {
      const u = new URL(url, location.href);
      if (u.origin !== location.origin) { location.assign(u.href); return; }
      if (!back) { clearTimeout(saving); saveScroll(); if (replace) history.replaceState({}, "", u.href); else history.pushState({}, "", u.href); }
      send("nav").then(() => {
        if (back) {
          const at = history.state && history.state.splashScroll;
          if (at) scrollTo(at[0], at[1]);
          return;
        }
        const target = u.hash && document.getElementById(decodeURIComponent(u.hash.slice(1)));
        if (target) target.scrollIntoView(); else scrollTo(0, 0);
        focusPage();
      });
    };
    addEventListener("popstate", () => { say(1, "back/forward to", location.pathname + location.search); go(location.href, true); });

    // ---- dragging. Pointer moves stay here. The server hears a column when the pointer
    // enters it, when it leaves, and when the card is dropped: one round trip at a time.
    let dragQ = [], dragBusy = false, swallowClick = false;
    const courseOf = (el) => el.getAttribute("splash-value") ?? el.getAttribute("splash-drag") ?? "";
    const targetOf = (el) => el.getAttribute("splash-value") ?? el.getAttribute("splash-drop") ?? "";
    const pumpDrag = () => {
      if (dragBusy || !dragQ.length) return;
      const item = dragQ[0];
      if (!item.zone.isConnected || !item.el.isConnected) { dragQ.shift(); pumpDrag(); return; }
      dragBusy = true;
      dragQ.shift();
      const name = item.zone.getAttribute("splash-drop") || item.name;
      send("event", params(item.kind, scoped(item.zone, name), courseOf(item.el), { target: targetOf(item.zone) }), null, () => { dragBusy = false; pumpDrag(); });
    };
    const enqueueDrag = (kind, el, zone) => {
      const name = zone.getAttribute("splash-drop") || "";
      const target = targetOf(zone);
      const last = dragQ[dragQ.length - 1];
      if (last && last.kind === "enter" && kind === "leave" && last.name === name && last.target === target) { dragQ.pop(); return; }
      if (last && last.kind === "leave" && kind === "enter" && last.name === name && last.target === target) { dragQ.pop(); return; }
      dragQ.push({ kind, el, zone, name, target });
      pumpDrag();
    };
    // an event target can be a text node; closest only exists on elements
    const elOf = (t) => { const n = t && t.nodeType === 1 ? t : t && t.parentElement; return n && n.closest ? n : null; };
    // rectangles, not elementFromPoint: the lifted card sits under the cursor, and pointer
    // capture makes some browsers report that card as the only hit
    const zoneAt = (x, y) => {
      let found = null;
      for (const zone of document.querySelectorAll("[splash-drop]")) {
        if ((zone.getAttribute("splash-drop") || "") === "") continue;
        const r = zone.getBoundingClientRect();
        if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) found = zone;
      }
      return found;
    };
    const lift = (el, x, y) => {
      const r = el.getBoundingClientRect();
      const ghost = el.cloneNode(true);
      ghost.removeAttribute("splash-key");
      ghost.classList.remove("splash-dragging");
      ghost.classList.add("splash-ghost");
      const dx = x - r.left, dy = y - r.top;
      ghost.style.cssText = `position:fixed;left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px;margin:0;pointer-events:none;z-index:40;box-sizing:border-box;`;
      document.body.appendChild(ghost);
      gesture.ghost = ghost;
      gesture.dx = dx;
      gesture.dy = dy;
    };
    const placeGhost = (x, y) => {
      const g = gesture && gesture.ghost;
      if (!g) return;
      g.style.left = (x - gesture.dx) + "px";
      g.style.top = (y - gesture.dy) + "px";
    };
    const syncDrag = (x, y) => {
      if (!gesture || !gesture.armed) return;
      placeGhost(x, y);
      const zone = zoneAt(x, y);
      if (zone === gesture.over) return;
      if (gesture.over) { gesture.over.classList.remove("splash-dragover"); enqueueDrag("leave", gesture.el, gesture.over); }
      gesture.over = zone;
      if (zone) { zone.classList.add("splash-dragover"); enqueueDrag("enter", gesture.el, zone); }
    };
    const endDrag = (e, commit) => {
      if (!gesture || e.pointerId !== gesture.id) return;
      const g = gesture;
      if (g.armed) syncDrag(e.clientX, e.clientY);
      if (g.armed && commit && g.over) enqueueDrag("drop", g.el, g.over);
      else if (g.armed && g.over) { g.over.classList.remove("splash-dragover"); enqueueDrag("leave", g.el, g.over); }
      g.el.classList.remove("splash-dragging");
      if (g.over) g.over.classList.remove("splash-dragover");
      if (g.ghost) g.ghost.remove();
      try { if (g.el.hasPointerCapture && g.el.hasPointerCapture(e.pointerId)) g.el.releasePointerCapture(e.pointerId); } catch (err) {}
      if (g.armed) { swallowClick = true; setTimeout(() => { swallowClick = false; }, 400); }
      gesture = null;
      noselect(false);
      clearSelect();
    };
    const clearSelect = () => {
      const sel = window.getSelection && window.getSelection();
      if (sel && !sel.isCollapsed && sel.removeAllRanges) sel.removeAllRanges();
    };
    const noselect = (on) => document.documentElement.classList.toggle("splash-noselect", on);
    document.addEventListener("selectstart", (e) => {
      const hit = elOf(e.target);
      if (gesture || (hit && hit.closest("[splash-drag]"))) e.preventDefault();
    });
    document.addEventListener("selectionchange", () => { if (gesture) clearSelect(); });
    document.addEventListener("dragstart", (e) => {
      const el = elOf(e.target);
      if (el && el.closest("[splash-drag]")) e.preventDefault();
    });
    document.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 || gesture) return;
      const hit = elOf(e.target);
      const el = hit && hit.closest("[splash-drag]");
      if (!el || (el.getAttribute("splash-drag") || "") === "" && el.getAttribute("splash-value") === null) return;
      const control = hit.closest("input, textarea, select, button, a");
      if (control && control !== el) return;
      gesture = { id: e.pointerId, el, x: e.clientX, y: e.clientY, armed: false, over: null, ghost: null, dx: 0, dy: 0 };
      noselect(true);
      clearSelect();
    });
    document.addEventListener("pointermove", (e) => {
      if (!gesture || e.pointerId !== gesture.id) return;
      if (e.cancelable) e.preventDefault();
      clearSelect();
      if (!gesture.armed) {
        if (Math.hypot(e.clientX - gesture.x, e.clientY - gesture.y) < 5) return;
        gesture.armed = true;
        // captured only now: captured from the press, a click inside the card (a splash-click
        // on its title) would be retargeted to the card itself
        try { if (gesture.el.setPointerCapture) gesture.el.setPointerCapture(e.pointerId); } catch (err) {}
        gesture.el.classList.add("splash-dragging");
        lift(gesture.el, e.clientX, e.clientY);
      }
      syncDrag(e.clientX, e.clientY);
    }, { passive: false });
    document.addEventListener("pointerup", (e) => endDrag(e, true));
    document.addEventListener("pointercancel", (e) => endDrag(e, false));
    document.addEventListener("click", (e) => {
      if (!swallowClick) return;
      swallowClick = false;
      e.preventDefault();
      e.stopPropagation();
    }, true);

    // ---- changes the page makes by itself, with no trip to the server: tabs, menus, accordions.
    // `splash-show`, `splash-hide` and `splash-toggle` set, clear or flip `hidden` on the elements
    // a selector names ("" for the element itself). `splash-add-class`, `splash-remove-class`
    // and `splash-toggle-class` take classes, and "on <selector>" for elements other than
    // itself: "active on .tab". Hides run first, then shows, then the rest. What the page
    // changed this way is its own: patches keep it.
    const LOCAL = "[splash-show], [splash-hide], [splash-toggle], [splash-add-class], [splash-remove-class], [splash-toggle-class], [splash-set-attr], [splash-remove-attr], [splash-dispatch], [splash-focus-on]";
    const pick = (el, sel) => sel ? [...document.querySelectorAll(sel)] : [el];
    const FOCUSABLE = 'a[href], button:not([disabled]), input:not([disabled]):not([type="hidden"]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"]), [contenteditable]';
    const focusables = (el) => [...el.querySelectorAll(FOCUSABLE)].filter((x) => x.getClientRects().length);
    // hidden or shown, with the element's transition if it has one; a focus wrap that appears
    // takes focus
    const hide = (t, on) => {
      const tr = t.getAttribute("splash-transition");
      if (on) {
        if (t.hasAttribute("hidden")) return;
        if (tr) pass(t, tr + "-out", () => setOwned(t, "hidden", "")); else setOwned(t, "hidden", "");
      } else {
        setOwned(t, "hidden", null);
        if (tr) pass(t, tr + "-in");
        if (t.hasAttribute("splash-focus-wrap")) { const f = focusables(t)[0]; if (f) f.focus(); }
      }
    };
    // "name=value on selector" (or "name on selector": an empty value)
    const spec = (s) => { const m = s.match(/^(.*?)(?:\s+on\s+(.+))?$/); return [m[1].trim(), m[2] && m[2].trim()]; };
    const classOp = (el, spec, op) => {
      const m = spec.match(/^(.*?)(?:\s+on\s+(.+))?$/), cls = words(m[1]);
      for (const t of pick(el, m[2] && m[2].trim())) {
        const o = own(t);
        for (const c of cls) {
          const on = op === "add" || (op === "toggle" && !t.classList.contains(c));
          if (on) { o.add.add(c); o.remove.delete(c); t.classList.add(c); }
          else { o.remove.add(c); o.add.delete(c); t.classList.remove(c); }
        }
      }
    };
    const local = (el) => {
      say(2, `on the page: ${where(el)}`);
      if (el.hasAttribute("splash-hide")) for (const t of pick(el, el.getAttribute("splash-hide"))) hide(t, true);
      if (el.hasAttribute("splash-show")) for (const t of pick(el, el.getAttribute("splash-show"))) hide(t, false);
      if (el.hasAttribute("splash-toggle")) for (const t of pick(el, el.getAttribute("splash-toggle"))) hide(t, !t.hasAttribute("hidden"));
      if (el.hasAttribute("splash-remove-class")) classOp(el, el.getAttribute("splash-remove-class"), "remove");
      if (el.hasAttribute("splash-add-class")) classOp(el, el.getAttribute("splash-add-class"), "add");
      if (el.hasAttribute("splash-toggle-class")) classOp(el, el.getAttribute("splash-toggle-class"), "toggle");
      if (el.hasAttribute("splash-set-attr")) {
        const [what, sel] = spec(el.getAttribute("splash-set-attr")), i = what.indexOf("=");
        const name = i < 0 ? what : what.slice(0, i), value = i < 0 ? "" : what.slice(i + 1).replace(/^["']|["']$/g, "");
        for (const t of pick(el, sel)) setOwned(t, name, value);
      }
      if (el.hasAttribute("splash-remove-attr")) {
        const [name, sel] = spec(el.getAttribute("splash-remove-attr"));
        for (const t of pick(el, sel)) setOwned(t, name, null);
      }
      if (el.hasAttribute("splash-dispatch")) {
        const [name, sel] = spec(el.getAttribute("splash-dispatch"));
        for (const t of pick(el, sel)) t.dispatchEvent(new CustomEvent(name, { bubbles: true, detail: el.getAttribute("splash-value") }));
      }
      if (el.hasAttribute("splash-focus-on")) {
        const t = pick(el, el.getAttribute("splash-focus-on"))[0];
        if (t) { if (t.tabIndex < 0 && !t.hasAttribute("tabindex")) setOwned(t, "tabindex", "-1"); t.focus(); }
      }
    };
    // `splash-focus-wrap`: Tab and Shift+Tab go round inside the element while focus is in it (a
    // dialog)
    document.addEventListener("keydown", (e) => {
      if (e.key !== "Tab") return;
      const w = document.activeElement && document.activeElement.closest && document.activeElement.closest("[splash-focus-wrap]");
      if (!w) return;
      const fs = focusables(w);
      if (!fs.length) { e.preventDefault(); return; }
      const first = fs[0], last = fs[fs.length - 1];
      if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
    });

    // `splash-click-away="name"`: a click anywhere outside the element (while it's shown) sends
    // Click(name, its splash-value): closing a menu or a dialog
    document.addEventListener("click", (e) => {
      for (const el of document.querySelectorAll("#splash [splash-click-away]")) {
        if (el.contains(e.target) || !el.getClientRects().length || busy(el)) continue;
        send("event", params("click", scoped(el, el.getAttribute("splash-click-away")), el.getAttribute("splash-value") || ""), el);
      }
    }, true);

    document.addEventListener("click", (e) => {
      const loc = e.target.closest(LOCAL);
      if (loc && loc.closest("#splash")) local(loc);
      const el = e.target.closest("[splash-click]");
      if (el) {
        e.preventDefault();
        if (busy(el)) { say(1, `click on ${where(el)} ignored: still waiting on the last one`); return; }
        if (!confirmed(el)) { say(1, `click on ${where(el)}: not confirmed`); return; }
        send("event", params("click", scoped(el, el.getAttribute("splash-click")), el.getAttribute("splash-value") || ""), el, null, { undo: disable(el) });
        return;
      }
      if (loc) { if (loc.tagName === "A" || loc.closest("a[href]") === loc) e.preventDefault(); return; }
      // a link inside (or with) splash-nav, to this site, opened plainly, moves without a reload
      const a = e.target.closest("a[href]"), scope = a && a.closest("[splash-nav]");
      if (!scope || scope.getAttribute("splash-nav") === "off") return;
      if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      if ((a.target && a.target !== "_self") || a.hasAttribute("download")) return;
      const u = new URL(a.href, location.href);
      if (u.origin !== location.origin) return;
      if (u.pathname === location.pathname && u.search === location.search && u.hash) return;  // an anchor on this page
      e.preventDefault();
      go(u.href, false, scope.getAttribute("splash-nav") === "replace");
    });
    // ---- files: checked before they're sent, and their upload's progress shown ----
    // `splash-max-size="5MB"` (on the file field or the form; B, KB, MB, GB, or KiB, MiB, GiB)
    // and the field's `accept` are checked in the page; a file that fails says why on its field
    // and nothing is sent. While a form's files upload, the form has `splash-progress` (0 to
    // 100) and every `<progress splash-progress>` in it shows the same.
    const SIZES = { b: 1, kb: 1e3, mb: 1e6, gb: 1e9, kib: 1024, mib: 1024 ** 2, gib: 1024 ** 3 };
    const sizeOf = (s) => { const m = /^\s*([\d.]+)\s*([a-z]*)\s*$/i.exec(s || ""); return m ? +m[1] * (SIZES[(m[2] || "b").toLowerCase()] || 1) : Infinity; };
    const nice = (n) => n >= 1e9 ? (n / 1e9).toFixed(1) + " GB" : n >= 1e6 ? (n / 1e6).toFixed(1) + " MB" : n >= 1e3 ? Math.round(n / 1e3) + " KB" : n + " bytes";
    const accepts = (accept, file) => !accept || accept.split(",").map((a) => a.trim().toLowerCase()).filter(Boolean).some((a) =>
      a.startsWith(".") ? file.name.toLowerCase().endsWith(a) : a.endsWith("/*") ? file.type.toLowerCase().startsWith(a.slice(0, -1)) : file.type.toLowerCase() === a);
    const fileProblem = (f) => {
      for (const input of f.querySelectorAll('input[type="file"]')) {
        const max = sizeOf(input.getAttribute("splash-max-size") ?? f.getAttribute("splash-max-size"));
        for (const file of input.files || []) {
          let why = "";
          if (file.size > max) why = `${file.name} is ${nice(file.size)}; the limit is ${nice(max)}.`;
          else if (!accepts(input.getAttribute("accept"), file)) why = `${file.name} isn't a kind of file this takes (${input.getAttribute("accept")}).`;
          if (why) { input.setCustomValidity(why); input.reportValidity(); return why; }
        }
        input.setCustomValidity("");
      }
      return "";
    };
    document.addEventListener("change", (e) => { if (e.target.type === "file" && e.target.setCustomValidity) e.target.setCustomValidity(""); }, true);
    const showProgress = (f) => (x) => {
      const pct = String(Math.round(x * 100));
      setOwned(f, "splash-progress", pct);
      for (const p of f.querySelectorAll("progress[splash-progress]")) { setOwned(p, "value", pct); setOwned(p, "max", "100"); }
    };
    const endProgress = (f) => {
      release(f, "splash-progress");
      for (const p of f.querySelectorAll("progress[splash-progress]")) { release(p, "value"); release(p, "max"); }
    };

    // ---- files sent ahead: `splash-upload-url="/uploads"` (on the file field or the form) sends
    // each file there before the form, as its own request: raw bytes, no base64, with its
    // progress, in pieces of `splash-chunk` ("5MB") if it has one. The form then carries what
    // the URL answered for each file (`refs` on the server). `splash-upload-cancel` on a button
    // stops the upload. Another site's URL (a presigned one) gets one plain PUT per file.
    const uploading = new WeakMap();  // form -> the requests in flight
    const putPiece = (f, url, headers, blob, onProgress) => new Promise((resolve, reject) => {
      const x = new XMLHttpRequest();
      (uploading.get(f) || uploading.set(f, new Set()).get(f)).add(x);
      x.open("PUT", url);
      for (const k in headers) x.setRequestHeader(k, headers[k]);
      x.upload.onprogress = (e) => { if (e.lengthComputable) onProgress(e.loaded); };
      x.onload = () => { uploading.get(f).delete(x); x.status >= 200 && x.status < 300 ? resolve(x) : reject(new Error(`the upload URL answered ${x.status}`)); };
      x.onerror = () => { uploading.get(f).delete(x); reject(new Error("network error")); };
      x.onabort = () => { uploading.get(f).delete(x); reject(new Error("cancelled")); };
      x.send(blob);
    });
    const sendAhead = async (f, progress) => {
      const inputs = [...f.querySelectorAll('input[type="file"]')].filter((i) => i.files && i.files.length && (i.getAttribute("splash-upload-url") ?? f.getAttribute("splash-upload-url")));
      if (!inputs.length) return {};
      const all = inputs.flatMap((i) => [...i.files]), total = all.reduce((n, x) => n + x.size, 0) || 1;
      let done = 0;
      const refs = {};
      for (const input of inputs) {
        const url = new URL(input.getAttribute("splash-upload-url") ?? f.getAttribute("splash-upload-url"), location.href);
        const own = url.origin === location.origin;
        const piece = own ? sizeOf(input.getAttribute("splash-chunk") ?? f.getAttribute("splash-chunk") ?? "") : Infinity;
        const list = refs[input.name] = [];
        for (const file of input.files) {
          const id = uuid();
          let x = null;
          for (let at = 0; at < file.size || at === 0; at += piece) {
            const blob = file.slice(at, Math.min(file.size, at + piece));
            const headers = own ? { "x-splash": "upload", "x-splash-upload-id": id, "x-splash-upload-name": encodeURIComponent(file.name), "x-splash-upload-mime": encodeURIComponent(file.type), "x-splash-upload-offset": String(at), "x-splash-upload-total": String(file.size), "content-type": "application/octet-stream" } : { "content-type": file.type || "application/octet-stream" };
            say(1, `upload ${file.name}: ${blob.size} bytes at ${at} of ${file.size} to ${url.pathname}`);
            x = await putPiece(f, url.href, headers, blob, (n) => progress((done + n) / total));
            done += blob.size;
            if (!isFinite(piece)) break;
          }
          list.push(own ? x.responseText : x.responseURL.split("?")[0]);
        }
      }
      return refs;
    };
    document.addEventListener("click", (e) => {
      const c = e.target.closest && e.target.closest("[splash-upload-cancel]");
      if (!c) return;
      const f = c.closest("form");
      const xs = f && uploading.get(f);
      e.preventDefault();
      if (xs && xs.size) { say(1, `upload in ${where(f)} cancelled`); for (const x of [...xs]) x.abort(); }
    });
    // `<img splash-preview="pic">`: shows the image chosen in the file field named "pic" (of its
    // form, or of the page) before it's sent
    const previews = new Map();  // img -> object URL
    const preview = (input) => {
      const scope = input.form || document.getElementById("splash");
      if (!scope || !input.name) return;
      for (const img of scope.querySelectorAll(`[splash-preview="${CSS.escape(input.name)}"]`)) {
        if (previews.has(img)) URL.revokeObjectURL(previews.get(img));
        const file = input.files && input.files[0];
        if (file && file.type.startsWith("image/")) { const u = URL.createObjectURL(file); previews.set(img, u); setOwned(img, "src", u); setOwned(img, "hidden", null); }
        else { previews.delete(img); release(img, "src"); release(img, "hidden"); }
      }
    };
    const unpreview = (f) => { for (const [img, u] of previews) if (f.contains(img)) { URL.revokeObjectURL(u); previews.delete(img); release(img, "src"); release(img, "hidden"); } };
    document.addEventListener("change", (e) => { if (e.target.type === "file") preview(e.target); });
    // `splash-drop-files="pic"`: files dropped on the element go into the file field named "pic"
    const dropInput = (zone) => {
      const scope = zone.closest("form") || document.getElementById("splash");
      return scope && scope.querySelector(`input[type="file"][name="${CSS.escape(zone.getAttribute("splash-drop-files"))}"]`);
    };
    const hasFiles = (e) => e.dataTransfer && [...e.dataTransfer.types].includes("Files");
    for (const ev of ["dragenter", "dragover"]) document.addEventListener(ev, (e) => {
      const z = e.target.closest && e.target.closest("[splash-drop-files]");
      if (!z || !hasFiles(e)) return;
      e.preventDefault();
      z.classList.add("splash-dropping");
    });
    document.addEventListener("dragleave", (e) => {
      const z = e.target.closest && e.target.closest("[splash-drop-files]");
      if (z && !z.contains(e.relatedTarget)) z.classList.remove("splash-dropping");
    });
    document.addEventListener("drop", (e) => {
      const z = e.target.closest && e.target.closest("[splash-drop-files]");
      if (!z || !hasFiles(e)) return;
      e.preventDefault();
      z.classList.remove("splash-dropping");
      const input = dropInput(z);
      if (!input) { warn(`${where(z)}: no file field named ${z.getAttribute("splash-drop-files")}`); return; }
      const dt = new DataTransfer();
      for (const file of input.multiple ? e.dataTransfer.files : [...e.dataTransfer.files].slice(0, 1)) dt.items.add(file);
      input.files = dt.files;
      input.dispatchEvent(new Event("change", { bubbles: true }));
    });

    document.addEventListener("submit", async (e) => {
      const f = e.target.closest("[splash-submit]");
      if (!f) return;
      e.preventDefault();
      if (busy(f)) { say(1, `submit of ${where(f)} ignored: still waiting on the last one`); return; }
      if (!confirmed(f) || !confirmed(e.submitter)) { say(1, `submit of ${where(f)}: not confirmed`); return; }
      const problem = fileProblem(f);
      if (problem) { say(1, `submit of ${where(f)}: not sent: ${problem}`); return; }
      clearTimeout(typing.get(f));  // a validation still waiting is moot
      blurred.delete(f);
      const undoDisable = disable(f);
      f.classList.add("splash-loading");  // busy while its files are read and sent ahead, too
      const files = [...f.querySelectorAll('input[type="file"]')].some((i) => i.files && i.files.length);
      let body;
      try {
        const refs = await sendAhead(f, showProgress(f));
        body = await fields(f, "submit", scoped(f, f.getAttribute("splash-submit")), true, refs);
      } catch (err) {
        f.classList.remove("splash-loading"); undoDisable(); if (files) endProgress(f);
        if (err.message === "cancelled") return;
        warn(`submit of ${where(f)}: couldn't send its files:`, err);
        toast(`The upload failed: ${err.message}`, "error");
        return;
      }
      // cleared once the server took it: an answer marking a field invalid keeps what was typed
      send("event", body, f, (ok) => { if (files) endProgress(f); if (ok && !f.querySelector('[aria-invalid="true"]')) { f.reset(); touched(f).clear(); unpreview(f); } },
        { undo: () => { undoDisable(); if (files) endProgress(f); }, progress: files ? showProgress(f) : null });
    });
    // `splash-debounce="ms"`: send once the typing pauses that long (250 ms by default).
    // `splash-throttle="ms"`: send at once, then at most once per that many ms while it goes on
    // (the last one always goes): for a stream of events, like a hook sending scroll or pointer
    // positions with `this.send`.
    const typing = new WeakMap(), paced = new WeakMap();
    const later = (el, fn) => {
      const t = el.getAttribute("splash-throttle");
      if (t !== null) {
        const ms = +t || 250, now = performance.now();
        let p = paced.get(el);
        if (!p) paced.set(el, p = { last: -Infinity, timer: 0, fn: null });
        if (!p.timer && now - p.last >= ms) { p.last = now; fn(); return; }
        p.fn = fn;
        if (!p.timer) p.timer = setTimeout(() => { p.timer = 0; p.last = performance.now(); const f = p.fn; p.fn = null; if (f) f(); }, Math.max(0, ms - (now - p.last)));
        return;
      }
      // `splash-debounce="blur"`: send when the field (or form) loses focus, not as it's typed in
      if (el.getAttribute("splash-debounce") === "blur") { blurred.set(el, fn); return; }
      clearTimeout(typing.get(el));
      typing.set(el, setTimeout(fn, +(el.getAttribute("splash-debounce") || 250)));
    };
    const blurred = new WeakMap();
    document.addEventListener("focusout", (e) => {
      for (let x = e.target; x && x.nodeType === 1; x = x.parentElement) {
        const fn = blurred.get(x);
        if (fn && !x.contains(e.relatedTarget)) { blurred.delete(x); fn(); }
      }
    });
    document.addEventListener("input", (e) => {
      const el = e.target.closest("[splash-input]");
      if (el) later(el, () => send("event", params("input", scoped(el, el.getAttribute("splash-input")), el.value)));
      const f = e.target.closest("form[splash-validate]");
      if (f) later(f, async () => send("event", await fields(f, "validate", scoped(f, f.getAttribute("splash-validate")), false)));
    });
    document.addEventListener("change", (e) => {
      const el = e.target.closest("[splash-change]");
      if (!el) return;
      const choice = el.type === "checkbox" || el.type === "radio";
      if (!confirmed(el)) { if (el.type === "checkbox") el.checked = !el.checked; say(1, `change of ${where(el)}: not confirmed`); return; }
      const v = choice ? (el.checked ? el.value || "on" : "") : el.value;
      send("event", params("change", scoped(el, el.getAttribute("splash-change")), v), el);
    });
    document.addEventListener("focusout", (e) => {
      const el = e.target.closest && e.target.closest("[splash-blur]");
      if (el && el.contains(e.target) && (el === e.target || !el.contains(e.relatedTarget))) {
        send("event", params("blur", scoped(el, el.getAttribute("splash-blur")), e.target.value ?? ""));
      }
    });
    document.addEventListener("focusin", (e) => {
      const el = e.target.closest && e.target.closest("[splash-focus]");
      if (el && (el === e.target || !el.contains(e.relatedTarget))) {
        send("event", params("focus", scoped(el, el.getAttribute("splash-focus")), e.target.value ?? ""));
      }
    });
    document.addEventListener("keyup", (e) => {
      const el = e.target.closest && e.target.closest("[splash-keyup]");
      if (!el) return;
      const only = el.getAttribute("splash-keys");
      if (only && !only.split(/\s+/).includes(e.key)) return;
      const go = () => send("event", params("keyup", scoped(el, el.getAttribute("splash-keyup")), e.target.value ?? "", { key: e.key }));
      if (el.hasAttribute("splash-throttle")) later(el, go); else go();
    });
    // `splash-window-focus="name"` and `splash-window-blur="name"`: the window got or lost focus
    // (Focus or Blur with the element's splash-value): pause what nobody is looking at
    for (const [ev, attr, kind] of [["focus", "splash-window-focus", "focus"], ["blur", "splash-window-blur", "blur"]]) {
      addEventListener(ev, (e) => {
        if (e.target !== window) return;
        for (const el of document.querySelectorAll(`#splash [${attr}]`)) send("event", params(kind, scoped(el, el.getAttribute(attr)), el.getAttribute("splash-value") || ""));
      });
    }
    document.addEventListener("keydown", (e) => {
      const el = e.target.closest && e.target.closest("[splash-keydown]");
      if (!el) return;
      const only = el.getAttribute("splash-keys");
      if (only && !only.split(/\s+/).includes(e.key)) return;
      if (only && e.key === "Enter") e.preventDefault();  // it's handled: don't also submit a form
      const go = () => send("event", params("key", scoped(el, el.getAttribute("splash-keydown")), e.target.value ?? "", { key: e.key }));
      if (el.hasAttribute("splash-throttle")) later(el, go); else go();
    });
    // `splash-window-keydown="name"`: a key anywhere on the page sends Key(name, key, its
    // splash-value), for shortcuts (Escape to close, "/" to search). Only `splash-keys` when it
    // has them (and those don't do their usual thing). While a field is being typed in, only
    // Escape gets through.
    document.addEventListener("keydown", (e) => {
      const t = e.target, typingIn = t && t.closest && t.closest("input, textarea, select, [contenteditable]");
      for (const el of document.querySelectorAll("#splash [splash-window-keydown]")) {
        const only = el.getAttribute("splash-keys");
        if (only && !only.split(/\s+/).includes(e.key)) continue;
        if (typingIn && e.key !== "Escape") continue;
        if (only) e.preventDefault();
        const go = () => send("event", params("key", scoped(el, el.getAttribute("splash-window-keydown")), el.getAttribute("splash-value") || "", { key: e.key }));
        if (el.hasAttribute("splash-throttle")) later(el, go); else go();
      }
    });

    // ---- splash-viewport-bottom="name": the end of the element came into view (within 300 px,
    // of the window, or of the element itself when it scrolls): Bottom(name, its splash-value).
    // Once per arrival: it asks again only after the element has grown.
    const asked = new WeakMap(), asking = new WeakSet();
    const atBottom = (el) => {
      if (!el.getClientRects().length) return false;
      const scrolls = el.scrollHeight > el.clientHeight + 1 && /(auto|scroll)/.test(getComputedStyle(el).overflowY);
      return scrolls ? el.scrollTop + el.clientHeight >= el.scrollHeight - 300 : el.getBoundingClientRect().bottom <= innerHeight + 300;
    };
    function bottoms() {
      for (const el of document.querySelectorAll("#splash [splash-viewport-bottom]")) {
        if (asking.has(el) || asked.get(el) === el.scrollHeight || !atBottom(el)) continue;
        asked.set(el, el.scrollHeight);
        asking.add(el);
        say(1, `${where(el)}: its end is in view`);
        send("event", params("bottom", scoped(el, el.getAttribute("splash-viewport-bottom")), el.getAttribute("splash-value") || ""), null, () => { asking.delete(el); bottoms(); });
      }
    }
    // `splash-viewport-top="name"`: the same at the start of the element (Top): a chat's history
    const askedTop = new WeakMap(), askingTop = new WeakSet();
    const atTop = (el) => {
      if (!el.getClientRects().length) return false;
      const scrolls = el.scrollHeight > el.clientHeight + 1 && /(auto|scroll)/.test(getComputedStyle(el).overflowY);
      return scrolls ? el.scrollTop <= 300 : el.getBoundingClientRect().top >= -300;
    };
    function tops() {
      for (const el of document.querySelectorAll("#splash [splash-viewport-top]")) {
        if (askingTop.has(el) || askedTop.get(el) === el.scrollHeight || !atTop(el)) continue;
        askedTop.set(el, el.scrollHeight);
        askingTop.add(el);
        say(1, `${where(el)}: its start is in view`);
        send("event", params("top", scoped(el, el.getAttribute("splash-viewport-top")), el.getAttribute("splash-value") || ""), null, () => { askingTop.delete(el); tops(); });
      }
    }
    let looking = 0;
    const lookSoon = () => { if (!looking) looking = requestAnimationFrame(() => { looking = 0; bottoms(); tops(); }); };
    document.addEventListener("scroll", lookSoon, { capture: true, passive: true });
    addEventListener("resize", lookSoon);

    say(1, `started: nonce ${nonce.slice(0, 8)}, tab ${tab.slice(0, 8)} (server logs name the session; this tab's request #n is <session>#n), log level ${Object.keys(levels)[level]}, ${push ? "push + polling every " + every / 1000 + " s" : "polling every " + every + " ms"}, view ${splashHash}`);
    // the first refresh goes at once: it brings the session cookie on a first visit, and the
    // tab's own view for sessions per tab (a refresh with nothing new is a bare 204)
    timer = setTimeout(poll, 0);
    // hooks mount once the page's own scripts (`with_script`, deferred) have run
    const ready = () => { makeRegion(); runHooks(); bottoms(); tops(); };
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", ready);
    else ready();
  })();
  </script>
  """)
