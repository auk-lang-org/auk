// Hooks: script the server can't render, attached to elements with splash-hook="name".
// Loaded with Page.with_script(splash.asset("hooks.js", text)).

// The board sends where your pointer is, in thousandths of its width and height. The element
// has splash-throttle="60", so this.send goes out at most every 60 ms. Others see your cursor.
splash.hooks.cursors = {
  mounted() {
    this.move = (e) => {
      const r = this.el.getBoundingClientRect();
      const x = Math.round(((e.clientX - r.left) / r.width) * 1000);
      const y = Math.round(((e.clientY - r.top) / r.height) * 1000);
      if (x >= 0 && x <= 1000 && y >= 0 && y <= 1000) this.send("cursor", x + "," + y);
    };
    this.el.addEventListener("pointermove", this.move);
  },
  destroyed() {
    this.el.removeEventListener("pointermove", this.move);
  },
};

// A cumulative flow chart, drawn from data-flow="todo,doing,done;…". The canvas has
// splash-ignore, so patches leave the drawing alone; updated() runs when data-flow changes.
splash.hooks.flow = {
  mounted() { this.draw(); },
  updated() { this.draw(); },
  draw() {
    const c = this.el, g = c.getContext("2d");
    const rows = (c.dataset.flow || "").split(";").filter(Boolean).map((r) => r.split(",").map(Number));
    const w = c.width, h = c.height, pad = 8;
    g.clearRect(0, 0, w, h);
    if (rows.length < 2) {
      g.fillStyle = "#8889";
      g.font = "14px system-ui";
      g.fillText("Move some cards to see the flow.", pad, h / 2);
      return;
    }
    const top = Math.max(1, ...rows.map((r) => r[0] + r[1] + r[2]));
    const x = (i) => pad + (i / (rows.length - 1)) * (w - 2 * pad);
    const y = (v) => h - pad - (v / top) * (h - 2 * pad);
    // done at the bottom, then doing, then todo, stacked
    const bands = [[2, "#06d6a0"], [1, "#ffd166"], [0, "#60a5fa"]];
    let base = rows.map(() => 0);
    for (const [k, color] of bands) {
      const upper = rows.map((r, i) => base[i] + r[k]);
      g.beginPath();
      upper.forEach((v, i) => (i ? g.lineTo(x(i), y(v)) : g.moveTo(x(i), y(v))));
      for (let i = rows.length - 1; i >= 0; i--) g.lineTo(x(i), y(base[i]));
      g.closePath();
      g.fillStyle = color + "cc";
      g.fill();
      base = upper;
    }
  },
};
