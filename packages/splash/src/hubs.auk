/// The hub's insides (internal): its messages, its loop, its ticker, and the lines hubs send each
/// other.

pub enum Tell {
  Join(out: Chan<str>, topics: [str]),
  Changed(topic: str?),
  Keep(key: str, view: str),
  Recall(key: str, reply: Chan<str?>),
  Track(topic: str, key: str, meta: str, ticks: int),
  Untrack(topic: str, key: str),
  Present(topic: str, reply: Chan<[(str, str)]>),
  Tick,
  Peer(line: str),
  Admit(stamp: Stamp, reply: Chan<bool>),
}

/// Sends the hub a `Tick` every quarter second, busy or not: presence, keepalives and reloads go
/// by them. After each one it waits for its hub's go-ahead on `go`, so a ticker whose hub has
/// stopped (or been restarted, with a ticker of its own) stops too.
pub async fn ticker(c: Chan<Tell>, go: Chan<int>) {
  let pause: Chan<int> = chan()
  loop {
    let _ = pause.recv_for(250)
    if catch c.send(Tick) is err(_) { break }
    if go.recv_for(5000) is none { break }
  }
}

/// Someone present on a topic: what `track` said about them, and how many of the hub's quarter
/// seconds they have left.
pub struct Here { topic: str, key: str, meta: str, left: int }

/// An open page's stream, and the topics it listens to (none: all).
pub struct Listener { out: Chan<str>, topics: [str] }

/// Remember `view` (whose hash is `key`) as one an open page shows.
pub fn keep(h: splash.Hub, key: str, view: str) = h.ch.send(Keep(key, view))

/// The view whose hash is `key`, if the hub still has it (none too if the hub doesn't answer).
pub fn recall(h: splash.Hub, key: str): str? {
  let reply: Chan<str?> = chan()
  h.ch.send(Recall(key, reply))
  let got = reply.recv_for(200)?
  got
}

/// The topics of a stream's query (`topics=a,b`, each percent-encoded).
pub fn topics_of(query: str): [str] {
  for (k, v) in url.parse_query(query) {
    if k == "topics" && v != "" {
      return v.split(",").map(t => encoding.percent_decode(t) else t)
    }
  }
  []
}

/// Topics as a page sends them back: each percent-encoded, joined with ",".
pub fn topics_value(ts: [str]): str = ts.map(t => encoding.percent_encode(t)).join(",")

/// Does a page listening to `topics` hear a change about `topic` (none: everything)?
pub fn hears(topics: [str], topic: str?): bool = match topic {
  none => true
  some(t) => topics.len() == 0 || topics.contains(t)
}

/// Send `what` to the pages that hear `topic` ("": a keepalive); the ones whose stream has closed
/// (the page went away) drop out.
pub fn tell(log: splash.Log, pages: [Listener], what: str, topic: str?): [Listener] {
  let msg = if what == "" { ": still here\n\n" } else { "data: {what}\n\n" }
  var left: [Listener] = []
  var told = 0
  var gone = 0
  for l in pages {
    if !hears(l.topics, topic) {
      left.push(l)
    } else if catch l.out.send(msg) is ok(_) {
      left.push(l)
      told += 1
    } else {
      gone += 1
    }
  }
  if what != "" && splash.logs.says(log, splash.Debug) {
    let about = match topic {
      some(t) => " about {t}"
      none => ""
    }
    splash.logs.say(log, splash.Debug, "hub: pushed \"{what}\"{about} to {told} page(s)")
  }
  if gone > 0 {
    splash.logs.say(log, splash.Info, "hub: {gone} page(s) left ({left.len()} open)")
  }
  left
}

/// A hub message as a line for other hubs: `change`, `change <topic>`, `track <topic> <key>
/// <meta> <ticks>` or `untrack <topic> <key>`, each field percent-encoded.
pub fn relay_encode(m: Tell?): str {
  let e = (x: str) => encoding.percent_encode(x)
  match m {
    some(Changed(none)) => "change"
    some(Changed(some(t))) => "change " + e(t)
    some(Track(t, k, meta, ticks)) => "track {e(t)} {e(k)} {e(meta)} {ticks}"
    some(Untrack(t, k)) => "untrack {e(t)} {e(k)}"
    _ => ""
  }
}

/// A line from another hub as a hub message (none if it makes no sense).
pub fn relay_decode(line: str): Tell? {
  let f = line.split(" ").map(x => encoding.percent_decode(x) else x)
  match f.first() {
    some("change") => if f.len() == 1 { some(Changed(none)) } else { some(Changed(some(f[1]))) }
    some("track") => if f.len() == 5 {
      some(Track(f[1], f[2], f[3], max(int.parse(f[4]) else 1, 1)))
    } else {
      none
    }
    some("untrack") => if f.len() == 3 { some(Untrack(f[1], f[2])) } else { none }
    _ => none
  }
}

/// Where a relay batch comes from: its node, that node's epoch (growing across its restarts),
/// and the batch's number in that epoch.
pub struct Stamp { node: str, epoch: int, seq: int }

/// What a batch's signature covers: its stamp and its body.
pub fn signed(st: Stamp, body: str): str = "relay:{st.node}:{st.epoch}:{st.seq}\n" + body

/// A batch's stamp, from its request's headers.
pub fn stamp_of(headers: {str: str}): Stamp? {
  let node = headers.get("x-splash-relay-node")?
  let epoch = int.parse(headers.get("x-splash-relay-epoch")?) else return none
  let seq = int.parse(headers.get("x-splash-relay-seq")?) else return none
  if node == "" || seq < 1 { return none }
  some(Stamp { node, epoch, seq })
}

pub async fn relay_to(peer: str, body: str, sig: str, st: Stamp): int! uses net {
  let to = if peer.contains("?") { peer + "&splash=relay" } else { peer + "?splash=relay" }
  let r = await http.request(http.Req {
    method: "POST",
    url: to,
    headers: {
      "content-type": "text/plain; charset=utf-8",
      splash.RELAY: sig,
      "x-splash-relay-node": st.node,
      "x-splash-relay-epoch": "{st.epoch}",
      "x-splash-relay-seq": "{st.seq}",
    },
    body,
  })?
  r.status
}

/// The hub's loop (`splash.run_hub`).
pub fn run(h: splash.Hub): ()! {
  var pages: [Listener] = []
  var here: {str: Here} = {}
  var kept: {str: str} = {}
  var order: [str] = []
  var seen = reloads()
  var idle = 0
  let go: Chan<int> = chan()
  let clock = ticker(h.ch, go)
  var marks: {str: (int, int)} = {}  // the newest batch taken from each node: (epoch, seq)
  loop {
    let got = h.ch.recv_for(250)
    // what other hubs sent is applied here and not sent on (each hub tells all the others)
    let (msg, local) = match got {
      some(Peer(line)) => (relay_decode(line), false)
      _ => (got, true)
    }
    if local && h.relay {
      match msg {
        some(Changed(_)) => h.out.send(relay_encode(msg))
        some(Track(_, _, _, _)) => h.out.send(relay_encode(msg))
        some(Untrack(_, _)) => h.out.send(relay_encode(msg))
        _ => {}
      }
    }
    match msg {
      some(Join(out, topics)) => {
        pages.push(Listener { out, topics })
        let about = if topics.len() == 0 { "" } else { " about {topics.join(", ")}" }
        splash.logs.say(h.log, splash.Info, "hub: a page joined{about} ({pages.len()} open)")
      }
      some(Changed(topic)) => pages = tell(h.log, pages, "change", topic)
      some(Keep(key, view)) => if !kept.contains(key) {
        kept[key] = view
        order.push(key)
        while order.len() > splash.KEEP_VIEWS {
          let old = order.remove(0)
          let _ = kept.remove(old)
        }
      }
      some(Recall(key, reply)) => {
        let _ = catch reply.send(kept.get(key))
      }
      some(Track(topic, key, meta, ticks)) => {
        let k = topic + "\n" + key
        let news = match here.get(k) {
          some(was) => was.meta != meta
          none => true
        }
        here[k] = Here { topic, key, meta, left: ticks }
        if news {
          splash.logs.say(h.log, splash.Info, "hub: {key} is present on {topic}")
          pages = tell(h.log, pages, "change", some(topic))
        }
      }
      some(Untrack(topic, key)) => if here.remove(topic + "\n" + key) is some(_) {
        splash.logs.say(h.log, splash.Info, "hub: {key} left {topic}")
        pages = tell(h.log, pages, "change", some(topic))
      }
      some(Present(topic, reply)) => {
        var out: [(str, str)] = []
        for _, x in here {
          if x.topic == topic { out.push((x.key, x.meta)) }
        }
        let _ = catch reply.send(out.sort())
      }
      some(Tick) => {
        go.send(1)
        idle += 1
        if reloads() != seen {
          seen = reloads()
          splash.logs.say(h.log, splash.Info, "hub: code reloaded")
          pages = tell(h.log, pages, "reload", none)
        } else if idle >= 60 {
          idle = 0
          pages = tell(h.log, pages, "", none)
        }
        var gone: [str] = []
        for k, x in here {
          if x.left <= 1 { gone.push(k) } else { here[k] = Here { left: x.left - 1, ..x } }
        }
        for k in gone {
          match here.remove(k) {
            some(x) => {
              splash.logs.say(h.log, splash.Info, "hub: {x.key} timed out of {x.topic}")
              pages = tell(h.log, pages, "change", some(x.topic))
            }
            none => {}
          }
        }
      }
      some(Peer(_)) => {}
      some(Admit(st, reply)) => {
        let ok = match marks.get(st.node) {
          some((e, n)) => st.epoch > e || st.epoch == e && st.seq > n
          none => true
        }
        if ok { marks[st.node] = (st.epoch, st.seq) }
        let _ = catch reply.send(ok)
      }
      // (quiet for a moment, or a line from another hub that made no sense: the ticker's next
      // Tick does the rounds)
      none => if clock.done() { fail("the hub's ticker stopped") }
    }
  }
}
