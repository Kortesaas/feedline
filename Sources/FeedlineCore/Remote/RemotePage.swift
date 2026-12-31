/// The page of the remote control. Everything is in one piece, so it works without the internet.
public enum RemotePage {
    public static let html = #"""
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#1c1c1c">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <title>Feedline</title>
    <style>
    * { box-sizing: border-box; margin: 0; -webkit-tap-highlight-color: transparent; }
    html, body { height: 100%; }
    body { background: #282828; color: #c2c2c2; font: 14px system-ui, -apple-system, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; user-select: none; -webkit-user-select: none; display: flex; flex-direction: column; overflow: hidden; }
    button, input { font: inherit; color: inherit; }
    button { cursor: pointer; border: 0; background: none; touch-action: manipulation; }
    button:focus-visible, input:focus-visible { outline: 2px solid #ed7a29; outline-offset: 2px; }
    [hidden] { display: none !important; }
    header { background: linear-gradient(#131313, #212121); border-bottom: 1px solid #000; display: flex; align-items: stretch; padding: env(safe-area-inset-top) max(10px, env(safe-area-inset-right)) 0 max(10px, env(safe-area-inset-left)); }
    #tabs { display: flex; overflow-x: auto; scrollbar-width: none; flex: 1; }
    #tabs button { display: flex; align-items: center; gap: 8px; min-height: 48px; padding: 0 14px; white-space: nowrap; }
    #tabs button[aria-selected=true] { background: rgba(0,0,0,.55); color: #ed7a29; }
    .lamp { width: 8px; height: 8px; border-radius: 50%; background: #555; flex: none; }
    .lamp.green { background: #5cdb29; } .lamp.red { background: #ff2b21; box-shadow: 0 0 6px #ff2b21; } .lamp.yellow { background: #ffd61f; }
    main { flex: 1; min-height: 0; overflow-y: auto; padding: 12px; display: grid; gap: 14px; align-content: start; grid-template-columns: minmax(0, 1fr); }
    .screen { position: relative; background: #000; aspect-ratio: 16/9; overflow: hidden; }
    .screen img { position: absolute; inset: 0; width: 100%; height: 100%; }
    #programs { display: grid; gap: 8px; width: 100%; max-width: 760px; margin: 0 auto; }
    #programs.many { grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); }
    #programs .screen { outline: 1px solid #4d4d4d; } #programs .screen.red { outline: 2px solid #ff2b21; }
    .tag { position: absolute; left: 50%; bottom: 5%; transform: translateX(-50%); background: rgba(20,20,20,.8); color: #fff; padding: 2px 8px; font-size: 12px; max-width: 90%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    #figures { text-align: center; color: #808080; font-size: 12px; font-variant-numeric: tabular-nums; min-height: 15px; }
    #figures.warn { color: #ffd61f; }
    #timers { display: flex; flex-wrap: wrap; gap: 8px; justify-content: center; margin-top: 8px; }
    #timers button { background: #363636; border: 1px solid #000; border-radius: 5px; padding: 11px 16px; color: #dbdbdb; font-weight: 600; } #timers button:disabled { opacity: .5; }
    #sources { display: grid; gap: 10px; grid-template-columns: repeat(auto-fill, minmax(104px, 1fr)); width: 100%; max-width: 1100px; margin: 0 auto; }
    .source { background: #1d1d1d; border: 2px solid #0e0e0e; border-radius: 5px; overflow: hidden; text-align: left; padding: 0; }
    .source .name { display: flex; gap: 6px; align-items: center; padding: 8px; font-weight: 600; font-size: 13px; color: #dbdbdb; }
    .source .name span:last-child { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    .source .number { color: #808080; font-weight: 400; font-variant-numeric: tabular-nums; }
    .source.live { border-color: #8c2620; } .source.green { border-color: #5cdb29; } .source.green .name { background: #2e6b16; color: #fff; }
    .source.red { border-color: #ff2b21; box-shadow: 0 0 10px rgba(255,43,33,.5); } .source.red .name { background: #c9241c; color: #fff; }
    .source.red .number, .source.green .number { color: rgba(255,255,255,.75); }
    footer { background: #1d1d1d; border-top: 1px solid #000; padding: 12px max(12px, env(safe-area-inset-right)) max(12px, env(safe-area-inset-bottom)) max(12px, env(safe-area-inset-left)); display: flex; gap: 8px; justify-content: center; }
    .key { flex: 1; max-width: 110px; min-height: 58px; border-radius: 5px; border: 2px solid #000; background: radial-gradient(#f4f4f4, #cfcfcf); color: #242424; font-weight: 700; font-size: 13px; padding: 4px; }
    .key small { display: block; font-weight: 600; font-size: 11px; opacity: .75; font-variant-numeric: tabular-nums; }
    .key.yellow { background: radial-gradient(#ffe975, #f2c80f); box-shadow: 0 0 10px rgba(255,214,31,.45); }
    .key.red { background: radial-gradient(#ff6a5e, #e3261c); color: #fff; box-shadow: 0 0 12px rgba(255,43,33,.6); }
    .key.ask { background: #111; color: #ff5a50; border-color: #ff2b21; }
    .key:active, .source:active { filter: brightness(.85); }
    .key:disabled, .source:disabled { filter: brightness(.55); cursor: default; }
    #rate { display: flex; flex-direction: column; border-radius: 5px; overflow: hidden; border: 2px solid #000; background: #000; width: 52px; }
    #rate button { flex: 1; background: #363636; font-size: 11px; } #rate output { text-align: center; color: #ed7a29; padding: 2px 0; font-variant-numeric: tabular-nums; }
    #lost { position: fixed; left: 50%; top: calc(60px + env(safe-area-inset-top)); transform: translateX(-50%); background: #c9241c; color: #fff; padding: 8px 16px; border-radius: 5px; font-weight: 600; z-index: 2; }
    #door { position: fixed; inset: 0; background: #282828; display: grid; place-items: center; z-index: 3; }
    #door form { width: 250px; display: grid; gap: 14px; text-align: center; }
    #door h1 { font-size: 22px; font-weight: 500; color: #dbdbdb; }
    #door input { background: #181818; border: 1px solid #000; border-radius: 5px; padding: 12px; font-size: 26px; letter-spacing: .3em; text-align: center; color: #ed7a29; width: 100%; user-select: text; -webkit-user-select: text; }
    #door button { background: #363636; border: 1px solid #000; border-radius: 5px; padding: 12px; color: #dbdbdb; font-weight: 600; }
    #door p { min-height: 18px; color: #ff6a5e; }
    #compact { flex: 1; min-height: 0; display: flex; flex-direction: column; }
    body.wide #compact, body:not(.wide) #app { display: none; }

    /* From here on the same measures as in the app. */
    #app { display: flex; flex-direction: column; font-size: 12px; background: #282828; }
    #app .bar { height: 52px; flex: none; display: flex; align-items: center; justify-content: center; gap: 10px; background: linear-gradient(#131313, #212121); border-bottom: 1px solid #000; font-size: 18px; font-weight: 500; letter-spacing: .3px; color: #dbdbdb; }
    #app nav { height: 47px; flex: none; display: flex; justify-content: center; gap: 6px; background: linear-gradient(#212121, #141414); border-top: 1px solid #000; }
    #app nav button { width: 86px; font-size: 10.5px; font-weight: 600; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; padding: 0; }
    #app nav button[aria-selected=true] { color: #ed7a29; background: rgba(0,0,0,.55); } #app nav svg { height: 13px; fill: currentColor; }
    .page { flex: 1; min-height: 0; display: flex; }
    .stage { flex: 1; min-width: 0; padding: 14px 18px; display: flex; }
    .stage > div { flex: 1; min-width: 0; container-type: size; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 20px; }
    .view { width: min(100cqw, (100cqh - 182px) * 8 / 3); aspect-ratio: 8 / 3; flex: none; display: grid; grid-template-columns: 4fr 1fr 1fr; grid-template-rows: repeat(4, minmax(0, 1fr)); background: #000; outline: 1px solid #4d4d4d; }
    .view > :first-child { grid-row: 1 / 5; }
    .box { position: relative; background: #000; min-width: 0; min-height: 0; overflow: hidden; padding: 0; display: block; }
    .box img { position: absolute; inset: 0; width: 100%; height: 100%; }
    .box::after { content: ""; position: absolute; inset: 0; border: .5px solid #4d4d4d; pointer-events: none; }
    .box.red::after { border: 2px solid #ff2b21; } .box.green::after { border: 2px solid #5cdb29; }
    .box .label { position: absolute; left: 6px; right: 6px; bottom: 5px; text-align: center; font-size: 10px; font-weight: 500; line-height: 12px; pointer-events: none; }
    .box .label span { display: inline-block; max-width: 100%; padding: 2px 7px; background: rgba(0,0,0,.72); color: #fff; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; vertical-align: bottom; } .box .label span:empty { display: none; }
    .box .none { position: absolute; inset: 0; display: grid; place-items: center; font-size: 10.5px; color: #808080; } .box.red .none, .box.green .none { color: #ffd61f; }
    .panels { display: flex; gap: 10px; align-items: flex-start; }
    .panel h2 { font-size: 12px; font-weight: 400; color: #808080; line-height: 15px; margin: 0 0 7px 8px; }
    .panel > div { padding: 11px; border-radius: 5px; background: #1d1d1d; box-shadow: inset 0 0 0 1px rgba(0,0,0,.5), 0 1px 0 rgba(255,255,255,.06); display: grid; gap: 12px 5px; justify-items: center; }
    .cap { width: 52px; height: 52px; padding: 5px; position: relative; border-radius: 4px; box-shadow: 0 0 0 1.5px #000; background: linear-gradient(#ccc, #8c8c8c); color: rgba(0,0,0,.86); font-weight: 700; line-height: 1.2; white-space: pre-line; display: grid; place-items: center; overflow: visible; }
    .cap::before { content: ""; position: absolute; inset: 3px; border-radius: 3px; background: radial-gradient(circle at center, #f5f5f5 4px, #ccc 36px); box-shadow: inset 0 0 0 .5px rgba(255,255,255,.3); }
    .cap::after { content: ""; position: absolute; inset: 6px; border-radius: 50%; border: 1px solid rgba(255,255,255,.35); }
    .cap span { position: relative; z-index: 1; text-align: center; }
    .cap.empty, .cap:disabled { background: linear-gradient(#6b6b6b, #454545); color: rgba(0,0,0,.42); box-shadow: 0 0 0 1.5px #000; cursor: default; }
    .cap.empty::before, .cap:disabled::before { background: radial-gradient(circle at center, #595959 4px, #4a4a4a 36px); box-shadow: inset 0 0 0 .5px rgba(255,255,255,.05); }
    .cap.empty::after, .cap:disabled::after { border-color: rgba(255,255,255,.05); }
    .cap.red:enabled { background: linear-gradient(#db5c54, #991a14); box-shadow: 0 0 0 1.5px #000, 0 0 16px rgba(255,43,33,.65); } .cap.red:enabled::before { background: radial-gradient(circle at center, #ff5c4f 4px, #f21c14 36px); }
    .cap.green:enabled { background: linear-gradient(#99d67a, #38851f); box-shadow: 0 0 0 1.5px #000, 0 0 16px rgba(92,219,41,.5); } .cap.green:enabled::before { background: radial-gradient(circle at center, #8cf554 4px, #4dc21f 36px); }
    .cap.yellow:enabled { background: linear-gradient(#edd675, #a38014); box-shadow: 0 0 0 1.5px #000, 0 0 16px rgba(255,214,31,.45); } .cap.yellow:enabled::before { background: radial-gradient(circle at center, #ffed6b 4px, #f7c212 36px); }
    .cap.ask:enabled { background: #000; color: #ff5a50; } .cap.ask:enabled::before { background: #1a1a1a; }
    .cap:enabled:active { filter: brightness(.88); }
    .readout { height: 26px; border-radius: 3px; background: #000; color: #808080; font-size: 14px; font-variant-numeric: tabular-nums; display: grid; place-items: center; width: 52px; } .readout.lit { color: #ed7a29; } .readout.long { width: 78px; }
    .rate { grid-column: 1 / 3; height: 52px; display: flex; gap: 5px; } .rate > div { width: 52px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 5px; color: #808080; } .rate > div:last-child { gap: 3px; }
    .rate button { width: 30px; height: 23px; border-radius: 3px; background: #363636; box-shadow: inset 0 0 0 1px #000; padding: 0; display: grid; place-items: center; } .rate svg { width: 9px; fill: none; stroke: #c2c2c2; stroke-width: 2; }
    .side { width: 288px; flex: none; background: #2c2c2c; border-left: 1px solid #000; padding: 18px; overflow-y: auto; scrollbar-width: none; display: flex; flex-direction: column; gap: 22px; }
    .palette h2 { font-size: 12.5px; font-weight: 600; color: #dbdbdb; padding-bottom: 10px; border-bottom: 1px solid rgba(0,0,0,.7); box-shadow: 0 1px 0 rgba(255,255,255,.06); margin-bottom: 11px; }
    .palette > div { display: grid; gap: 10px; }
    .line { display: flex; align-items: center; gap: 10px; min-height: 24px; } .line > :first-child { width: 66px; flex: none; color: #808080; } .line > :last-child { flex: 1; min-width: 0; overflow-wrap: anywhere; user-select: text; -webkit-user-select: text; }
    #app select, #app input { width: 100%; height: 24px; padding: 0 9px; border: 0; border-radius: 3px; background: #181818; box-shadow: inset 0 0 0 1px rgba(0,0,0,.6); color: #dbdbdb; font-size: 12px; appearance: none; -webkit-appearance: none; }
    #app select { padding-right: 22px; text-overflow: ellipsis; background: #181818 url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 8 7'%3E%3Cpath d='M0 0h8L4 7z' fill='%23c2c2c2'/%3E%3C/svg%3E") no-repeat right 9px center / 6px; }
    .bridges { gap: 2px !important; }
    .bridges button { display: flex; align-items: center; gap: 9px; height: 38px; padding: 0 9px; border-radius: 3px; text-align: left; width: 100%; }
    .bridges button[aria-selected=true] { background: #181818; } .bridges button > div { min-width: 0; } .bridges p { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: #dbdbdb; line-height: 15px; } .bridges [aria-selected=true] p:first-child { color: #ed7a29; }
    .bridges p + p { font-size: 10.5px; color: #808080; line-height: 14px; } #app .warn { color: #ffd61f; }
    .strip { display: flex; height: 24px; border-radius: 12px; overflow: hidden; background: linear-gradient(#404040, #333); box-shadow: inset 0 0 0 1px rgba(0,0,0,.75); flex: none; } .strip button { flex: 1; } .strip button + button { border-left: 1px solid rgba(0,0,0,.7); } .strip [aria-selected=true] { color: #ed7a29; background: #181818; }
    .palette canvas { width: 100%; height: 64px; background: #000; border-radius: 3px; display: block; }
    .readings { display: flex; justify-content: space-between; } .readings > div { display: grid; gap: 5px; justify-items: center; font-size: 10.5px; color: #808080; }
    .small { height: 24px; padding: 0 14px; border-radius: 3px; background: #363636; box-shadow: inset 0 0 0 1px rgba(0,0,0,.7); color: #dbdbdb; } .small:active { background: #262626; } .small:disabled { color: #4d4d4d; }
    #all { flex-direction: column; } #strips { flex: 1; min-height: 0; overflow-y: auto; padding: 18px; display: flex; flex-direction: column; gap: 14px; align-items: center; }
    .bridge { width: 100%; max-width: 1240px; padding: 14px; display: flex; gap: 10px; justify-content: space-between; background: #2c2c2c; border-radius: 5px; box-shadow: inset 0 0 0 1px rgba(0,0,0,.5); flex: none; } .bridge.chosen { box-shadow: inset 0 0 0 1px rgba(237,122,41,.75); }
    .bridge > div:first-child { width: 300px; flex: none; cursor: pointer; } .bridge .head { display: flex; align-items: center; gap: 8px; height: 16px; margin-bottom: 8px; color: #808080; font-size: 10.5px; white-space: pre; }
    .bridge .head p { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; font-size: 12.5px; font-weight: 600; color: #dbdbdb; } .bridge.chosen .head p { color: #ed7a29; } .bridge .box { width: 300px; height: 168.75px; }
    #together { flex: none; background: #2c2c2c; border-top: 1px solid #000; padding: 14px 18px; } #together > div { max-width: 1240px; margin: 0 auto; display: flex; gap: 10px; } #together p { flex: 1; text-align: right; font-size: 12.5px; font-weight: 600; color: #dbdbdb; line-height: 160px; white-space: nowrap; }
    .empty-note { margin: auto; font-size: 13px; color: #808080; }
    @media (orientation: landscape) and (min-width: 700px) {
      main { grid-template-columns: minmax(260px, 2fr) minmax(0, 3fr); } #left { position: sticky; top: 0; }
    }
    </style>
    </head>
    <body>
    <div id="app">
      <div class="bar"><svg width="25" height="22" fill="#dbdbdb"><rect x=".9" y=".9" width="23.2" height="12.2" rx="2" fill="none" stroke="#dbdbdb" stroke-width="1.8"/><rect y="16.5" width="6.6" height="5" rx="1.5"/><rect x="9.2" y="16.5" width="6.6" height="5" rx="1.5" fill="#ed7a29"/><rect x="18.4" y="16.5" width="6.6" height="5" rx="1.5"/></svg>Feedline</div>
      <div class="page" id="switcher"><div class="stage"><div><div class="view"></div><div class="panels"></div></div></div><div class="side"></div></div>
      <div class="page" id="all"><div id="strips"></div><div id="together"><div></div></div></div>
      <nav role="tablist">
        <button role="tab" data-page="switcher"><svg viewBox="0 0 20 13"><path d="M0 0h6v6H0zM7 0h6v6H7zM14 0h6v6h-6zM0 7h6v6H0zM7 7h6v6H7zM14 7h6v6h-6z"/></svg>Switcher</button>
        <button role="tab" data-page="all"><svg viewBox="0 0 18 13"><rect width="18" height="6" rx="1.5"/><rect y="7" width="18" height="6" rx="1.5"/></svg>Bridges</button>
      </nav>
    </div>
    <div id="compact">
    <header><div id="tabs" role="tablist"></div></header>
    <main>
      <div id="left"><div id="programs"></div><p id="figures"></p><div id="timers"></div></div>
      <div id="sources"></div>
    </main>
    <footer>
      <button class="key" id="cut">CUT</button>
      <button class="key" id="mix">MIX</button>
      <div id="rate"><button id="more" aria-label="Longer">▲</button><output></output><button id="less" aria-label="Shorter">▼</button></div>
      <button class="key" id="black">FTB</button>
      <button class="key" id="onair">ON AIR</button>
    </footer>
    </div>
    <div id="lost" role="status" hidden>Connecting…</div>
    <div id="door" hidden><form>
      <h1>Feedline</h1>
      <input id="pin" inputmode="numeric" autocomplete="off" maxlength="6" aria-label="PIN" placeholder="PIN">
      <button>Open</button><p role="alert"></p>
    </form></div>
    <script>
    "use strict";
    const $ = id => document.getElementById(id);
    const store = { get: k => { try { return localStorage.getItem(k) } catch { return null } }, set: (k, v) => { try { v === null ? localStorage.removeItem(k) : localStorage.setItem(k, v) } catch {} } };
    let socket, state = { sources: [], bridges: [], transition: "cut", rate: 1 }, chosen = store.get("bridge"), welcome = false, asking = 0, heard = 0;
    let edition;
    const pictures = new Map();

    function connect() {
      const own = socket = new WebSocket((location.protocol === "https:" ? "wss://" : "ws://") + location.host + "/socket");
      own.binaryType = "arraybuffer";
      heard = Date.now();
      own.onopen = () => { const token = store.get("token"); if (token) own.send(JSON.stringify({ token })); else door(""); };
      own.onmessage = event => {
        if (own !== socket) return;
        heard = Date.now();
        if (typeof event.data !== "string") { picture(event.data); return; }
        const data = JSON.parse(event.data);
        if (data.denied) { store.set("token", null); door(data.wait ? "Too many tries. Wait " + data.wait + " seconds." : $("door").hidden ? "" : "Wrong PIN"); return; }
        if (data.token) { store.set("token", data.token); if (edition && edition !== data.page) { location.reload(); return; } edition = data.page; welcome = true; shown = ""; $("door").hidden = true; $("lost").hidden = true; return; }
        state = data; arrived = Date.now(); draw(); want();
      };
      own.onclose = () => { if (own !== socket) return; welcome = false; $("lost").hidden = !$("door").hidden; draw(); setTimeout(connect, 1000); };
    }
    // Phones cut connections without a word when they sleep.
    document.addEventListener("visibilitychange", () => { if (!document.hidden && welcome && Date.now() - heard > 4000) { const old = socket; socket = null; old.close(); welcome = false; $("lost").hidden = false; connect(); } });

    function door(text) { $("lost").hidden = true; $("door").hidden = false; $("door").querySelector("p").textContent = text; $("pin").value = ""; $("pin").focus(); }
    $("door").querySelector("form").onsubmit = event => { event.preventDefault(); if (socket.readyState === 1 && $("pin").value) socket.send(JSON.stringify({ pin: $("pin").value })); };

    function picture(buffer) {
      const bytes = new Uint8Array(buffer), id = new TextDecoder().decode(bytes.subarray(1, 1 + bytes[0])), body = bytes.subarray(1 + bytes[0]);
      const old = pictures.get(id), url = body.length ? URL.createObjectURL(new Blob([body], { type: "image/jpeg" })) : "";
      pictures.set(id, url);
      for (const image of document.querySelectorAll("img")) if (image.dataset.id === id) show(image);
      if (old) setTimeout(() => URL.revokeObjectURL(old), 1000);
    }
    function show(image) { const url = pictures.get(image.dataset.id); image.hidden = !url; if (url && image.src !== url) image.src = url; }

    // Only the pictures on this page are sent, and none while it is out of sight.
    let shown = "";
    function want() {
      if (!welcome || socket.readyState !== 1) return;
      const ids = document.hidden ? [] : [...new Set([...document.querySelectorAll("img")].filter(i => i.dataset.id && i.parentElement.offsetParent).map(i => i.dataset.id))], next = JSON.stringify({ show: ids });
      if (next !== shown) { shown = next; socket.send(next); }
    }
    document.addEventListener("visibilitychange", want);

    const say = (...parts) => { if (welcome && socket.readyState === 1) socket.send(parts.map(encodeURIComponent).join("/")); };
    const targets = () => chosen === "all" ? state.bridges : state.bridges.filter(b => b.id === chosen);

    // Elements are kept and only changed, so a tap never lands on something that was just replaced.
    function list(parent, items, make, change) {
      while (parent.children.length > items.length) parent.lastChild.remove();
      items.forEach((item, i) => { if (!parent.children[i]) parent.append(make()); change(parent.children[i], item); });
    }
    const element = (tag, name, ...children) => { const e = document.createElement(tag); if (name) e.className = name; e.append(...children); return e; };
    const lit = (e, name, on) => e.classList.toggle(name, !!on);
    const text = (e, value) => { if (e.textContent !== value) e.textContent = value; };

    // MARK: The view of the app

    const every = (now, test) => now.length > 0 && now.every(test), lampOf = b => b.stream === "onair" ? "red" : b.stream === "connecting" ? "yellow" : b.isReachable ? "green" : "";
    const silentOf = b => (b.isReachable || b.stream !== "off") && state.sources.find(s => s.id === b.source && !s.hasPicture);
    // Bridges fixed to a multiview are left alone by the source keys.
    const switched = now => now.filter(b => !b.multiview), shownOn = b => (state.multiviews.find(m => m.id === b.multiview) ?? state.sources.find(s => s.id === b.source))?.name ?? "No source";
    const keyLabel = name => name.split(/[ \-–]+/).filter(Boolean).slice(0, 2).map(w => [...w].slice(0, 10).join("")).join("\n");
    let page = store.get("page") === "all" ? "all" : "switcher", tab = "output", arrived = 0;

    const at = key => state.sources.find(s => s.number === key + 1);
    function cap(label, act) { const b = element("button", "cap", element("span")); if (label) relabel(b, label); if (act) b.onclick = act; return b; }
    function relabel(b, label) { text(b.firstChild, label); b.firstChild.style.fontSize = Math.min(10.5, Math.max(7, 74 / Math.max(1, ...label.split(/\s/).map(w => w.length)))) + "px"; }
    function light(b, name) { for (const n of ["red", "green", "yellow", "ask"]) lit(b, n, n === name); }
    function panel(title, columns, ...children) { const inner = element("div", "", ...children); inner.style.gridTemplateColumns = "repeat(" + columns + ", auto)"; return element("div", "panel", element("h2", "", title), inner); }

    function sourcePanel(of) {
      const keys = Array.from({ length: 16 }, () => cap("", null)), own = panel("Source", 8, ...keys);
      keys.forEach(k => k.onclick = () => { if (k.dataset.id) say("bridges", of(), "source", k.dataset.id); });
      own.draw = all => keys.forEach((k, i) => {
        const now = switched(all);
        const s = at(i), on = s && every(now, b => b.source === s.id);
        lit(k, "empty", !s); k.disabled = !s || !now.length || !welcome; k.dataset.id = s?.id ?? ""; relabel(k, s ? keyLabel(s.name) : ""); k.title = s?.name ?? ""; k.ariaLabel = s?.name ?? ""; k.ariaHidden = !s; k.ariaPressed = !!on;
        light(k, on ? now.some(b => b.stream === "onair") ? "red" : "green" : "");
      });
      return own;
    }
    function transitionPanel() {
      const chevron = d => { const b = element("button"); b.innerHTML = '<svg viewBox="0 0 10 7"><path d="' + d + '"/></svg>'; return b; };
      const cut = cap("CUT", () => say("transition", "cut")), mix = cap("MIX", () => say("transition", "mix")), rate = element("div", "readout lit"), up = chevron("M1 6l4-4 4 4"), down = chevron("M1 1l4 4 4-4");
      up.ariaLabel = "Longer"; down.ariaLabel = "Shorter"; up.onclick = () => step(.1); down.onclick = () => step(-.1);
      const own = panel("Transition", 2, cut, mix, element("div", "rate", element("div", "", "Rate", rate), element("div", "", up, down)));
      own.draw = () => { light(cut, state.transition === "cut" ? "yellow" : ""); light(mix, state.transition === "mix" ? "yellow" : ""); text(rate, state.rate.toFixed(1)); for (const b of [cut, mix, up, down]) b.disabled = !welcome; };
      return own;
    }
    function blackPanel(of) {
      let now = [];
      const key = cap("FTB", () => say("bridges", of(), "black", every(now, b => b.isBlack) ? "off" : "on")), gap = element("div"), own = panel("Fade to Black", 1, key, gap);
      gap.style.cssText = "width:72px;height:52px";
      own.draw = next => { now = next; light(key, every(now, b => b.isBlack) ? "red" : ""); key.disabled = !welcome || !now.length; };
      return own;
    }
    function streamPanel(of) {
      let now = [], until = 0;
      const time = element("div", "readout long"), hold = element("div", "", time);
      hold.style.cssText = "height:52px;display:grid;place-items:center";
      // Going off air takes a second tap.
      const key = cap("ON\nAIR", () => {
        if (!every(now, b => b.stream !== "off")) say("bridges", of(), "onair", "on");
        else if (Date.now() < until) { until = 0; say("bridges", of(), "onair", "off"); } else { until = Date.now() + 3000; setTimeout(draw, 3050); }
        draw();
      });
      const own = panel("Live Stream", 1, key, hold);
      own.draw = next => {
        now = next;
        const ask = Date.now() < until && every(now, b => b.stream !== "off"), blink = now.some(b => b.stream === "connecting") && Math.floor(Date.now() / 500) % 2;
        relabel(key, ask ? "STOP?" : "ON\nAIR"); light(key, ask ? "ask" : every(now, b => b.stream === "onair") || blink ? "red" : ""); key.disabled = !welcome || !now.some(b => b.isReachable || b.stream !== "off");
        const live = now.filter(b => b.stream === "onair").length, one = now[0], seconds = one?.stream === "onair" ? one.seconds + (welcome ? Math.floor((Date.now() - arrived) / 1000) : 0) : 0;
        lit(time, "lit", live); text(time, now.length > 1 ? live + " / " + now.length : [seconds / 3600, seconds / 60 % 60, seconds % 60].map(n => String(Math.floor(n)).padStart(2, "0")).join(":"));
      };
      return own;
    }
    function box() { const b = element("button", "box", element("img"), element("div", "none", "No picture"), element("div", "label", element("span"))); b.children[0].alt = ""; b.children[1].hidden = true; return b; }
    function fill(b, id, name, frame) { const image = b.firstChild; if (image.dataset.id !== id) { image.dataset.id = id; image.removeAttribute("src"); } show(image); text(b.lastChild.firstChild, name); lit(b, "red", frame === "red"); lit(b, "green", frame === "green"); }

    const palette = (title, ...children) => element("div", "palette", element("h2", "", title), element("div", "", ...children));
    const line = (title, content) => element("div", "line", element("span", "", title + ":"), content);
    function menu(name, act) { const s = element("select"); s.ariaLabel = name; s.onchange = () => { say("bridges", chosen, act, s.value); s.blur(); }; return s; }
    function options(select, items, value) {
      const key = JSON.stringify(items);
      if (select.dataset.key !== key) { select.dataset.key = key; select.replaceChildren(...items.map(([v, n]) => new Option(n, v))); }
      if (document.activeElement !== select) select.value = value;
      select.disabled = !welcome;
    }

    const id = () => chosen, everyone = () => "all";
    const mainPanels = [sourcePanel(id), transitionPanel(), blackPanel(id), streamPanel(id)], allPanels = [transitionPanel(), sourcePanel(everyone), blackPanel(everyone), streamPanel(everyone)];
    document.querySelector("#switcher .panels").append(...mainPanels);
    const allTitle = element("p", "", "All Bridges");
    document.querySelector("#together > div").append(allPanels[0], allTitle, ...allPanels.slice(1));
    const view = document.querySelector(".view"), boxes = Array.from({ length: 9 }, box);
    view.append(...boxes);
    boxes.slice(1).forEach(b => b.onclick = () => { if (b.dataset.id) say("bridges", chosen, "source", b.dataset.id); });
    boxes[0].tabIndex = -1; boxes[0].style.cursor = "default";

    const rows = element("div", "bridges"), format = menu("Format", "format"), quality = menu("Quality", "quality"), multiview = menu("Multiview", "multiview"), fallback = menu("Fallback", "fallback"), graph = element("canvas");
    const reading = unit => { const r = element("div", "readout long"); return { r, e: element("div", "", r, unit) }; }, rate = reading("Mb/s"), delay = reading("ms"), lost = reading("lost");
    const strip = element("div", "strip", ...[["output", "Output"], ["setup", "Setup"]].map(([key, name]) => { const b = element("button", "", name); b.dataset.tab = key; b.onclick = () => { tab = key; draw(); }; return b; }));
    const output = palette("Live Stream", line("Format", format), line("Quality", quality), line("Multiview", multiview), line("Fallback", fallback)), status = palette("Status", graph, element("div", "readings", rate.e, delay.e, lost.e));
    const label = element("input"), address = element("span"), software = element("span"), input = element("span"), timers = palette("Timers");
    label.ariaLabel = "Name"; label.maxLength = 64; label.onchange = () => { if (label.value.trim()) say("bridges", chosen, "name", label.value.trim()); }; label.onkeydown = e => { if (e.key === "Enter") label.blur(); };
    const setup = palette("Bridge", line("Name", label), line("Address", address), line("Software", software), line("Input", input));
    document.querySelector(".side").append(element("div", "palette", element("h2", "", "Bridges"), rows), strip, output, status, setup, timers);
    for (const b of document.querySelectorAll("nav button")) b.onclick = () => { page = b.dataset.page; store.set("page", page); draw(); want(); };

    function drawApp() {
      const one = state.bridges.find(b => b.id === chosen), now = one ? [one] : [], live = one?.stream === "onair";
      for (const b of document.querySelectorAll("nav button")) b.ariaSelected = b.dataset.page === page;
      $("switcher").hidden = page !== "switcher"; $("all").hidden = page !== "all";
      if (page === "all") {
        list($("strips"), state.bridges, () => {
          const head = element("div", "head", element("span", "lamp"), element("p"), element("span")), picture = box(), left = element("div", "", head, picture), own = element("div", "bridge", left), which = () => own.dataset.id;
          own.keys = [sourcePanel(which), blackPanel(which), streamPanel(which)]; own.append(...own.keys); picture.tabIndex = -1;
          left.onclick = () => { chosen = own.dataset.id; store.set("bridge", chosen); draw(); want(); };
          return own;
        }, (own, b) => {
          const [lamp, name, figures] = own.querySelector(".head").children, silent = silentOf(b);
          own.dataset.id = b.id; lit(own, "chosen", b.id === chosen); lamp.className = "lamp " + lampOf(b); text(name, b.name); lit(figures, "warn", silent);
          text(figures, silent ? "No picture" : b.stream === "onair" ? b.megabits.toFixed(1) + " Mb/s   " + b.delay + " ms" : b.isReachable ? "" : "Not reachable");
          fill(own.querySelector(".box"), "bridge:" + b.id, "", b.stream === "onair" ? "red" : ""); for (const p of own.keys) p.draw([b]);
        });
        for (const p of allPanels) p.draw(state.bridges);
        for (const p of allPanels.slice(1)) p.hidden = state.bridges.length < 2; allTitle.hidden = state.bridges.length < 2;
        return;
      }
      fill(boxes[0], one ? "bridge:" + one.id : "", one?.name ?? "", live ? "red" : "");
      boxes.slice(1).forEach((b, i) => {
        const s = at(i); b.dataset.id = s?.id ?? ""; b.disabled = !s || !welcome || !!one?.multiview;
        fill(b, s ? "source:" + s.id : "", s?.name ?? "", s && one?.source === s.id ? live ? "red" : "green" : ""); b.children[1].hidden = !s || s.hasPicture;
      });
      for (const p of mainPanels) p.draw(now);
      list(rows, state.bridges, () => { const b = element("button", "", element("span", "lamp"), element("div", "", element("p"), element("p"))); b.onclick = () => { chosen = b.dataset.id; store.set("bridge", chosen); draw(); want(); }; return b; }, (row, b) => {
        const silent = silentOf(b), [name, detail] = row.children[1].children;
        row.dataset.id = b.id; row.ariaSelected = b.id === chosen; row.children[0].className = "lamp " + lampOf(b); text(name, b.name); lit(detail, "warn", silent);
        text(detail, !b.isReachable && b.stream === "off" ? "Not reachable" : silent ? silent.name + " has no picture" : shownOn(b));
      });
      for (const b of strip.children) b.ariaSelected = b.dataset.tab === tab;
      strip.hidden = !one; output.hidden = status.hidden = !one || tab !== "output"; setup.hidden = !one || tab !== "setup";
      const clocks = state.sources.filter(s => s.timer); timers.hidden = !clocks.length;
      list(timers.lastChild, clocks, () => { const b = element("button", "small"); b.onclick = () => say("timers", b.dataset.id, b.dataset.act); return b; }, (b, s) => { b.dataset.id = s.id; b.dataset.act = s.timer === "running" ? "reset" : "start"; b.disabled = !welcome; text(b, (s.timer === "running" ? "Reset " : "Start ") + s.name); });
      if (!one) return;
      options(format, state.formats.map(f => [f, f]), one.format); options(quality, state.qualities.map(q => [String(q), q + " Mb/s"]), String(one.quality));
      options(multiview, [["none", "Off"], ...state.multiviews.map(m => [m.id, m.name])], one.multiview ?? "none");
      options(fallback, [["none", "None"], ...state.sources.map(s => [s.id, s.name])], one.fallback ?? "none");
      for (const [r, value] of [[rate.r, live ? one.megabits.toFixed(1) : null], [delay.r, live && one.delay > 0 ? String(one.delay) : null], [lost.r, live ? String(one.lost) : null]]) { lit(r, "lit", value !== null); text(r, value ?? "–"); }
      if (document.activeElement !== label && label.value !== one.name) label.value = one.name;
      label.disabled = !welcome || !one.isReachable; text(address, one.address || "–"); text(software, one.software || "–"); text(input, one.input || "–");
      const ratio = devicePixelRatio || 1, w = graph.width = Math.round(graph.clientWidth * ratio), h = graph.height = Math.round(graph.clientHeight * ratio), pen = graph.getContext("2d");
      pen.fillStyle = "rgba(255,255,255,.09)"; for (let i = 1; i < 4; i++) pen.fillRect(0, Math.round(h * i / 4), w, Math.max(ratio / 2, 1));
      const top = Math.max(1, ...one.history.map(v => v * 1.2)), wide = w / 60; pen.fillStyle = "#ed7a29";
      one.history.forEach((v, i) => { const high = Math.max(h * v / top, 1); pen.fillRect(w - (one.history.length - i) * wide, h - high, Math.max(wide - ratio, 1), high); });
    }

    // The app's own view needs room. It gets a little smaller on tablets, and phones have their own page.
    function fit() {
      // Not the inner size, which on phones grows with the content.
      const { clientWidth: across, clientHeight: down } = document.documentElement;
      const wide = across >= 960 && down >= 560, size = Math.min(1, across / 1220, down / 640), app = $("app");
      document.body.classList.toggle("wide", wide);
      app.style.zoom = size; app.style.width = across / size + "px"; app.style.height = down / size + "px";
      draw();
    }
    addEventListener("resize", () => { fit(); want(); });
    setInterval(() => { if (document.body.classList.contains("wide") && state.bridges.some(b => b.stream !== "off")) drawApp(); }, 500);
    // The same keys as in the app.
    addEventListener("keydown", e => {
      if (!document.body.classList.contains("wide") || !$("door").hidden || e.metaKey || e.ctrlKey || e.altKey || e.repeat || /INPUT|SELECT/.test(e.target.tagName)) return;
      const s = /^[1-9]$/.test(e.key) && at(e.key - 1);
      if (s && page === "switcher") say("bridges", chosen, "source", s.id);
      if (e.key === "b" && page === "switcher") mainPanels[2].querySelector("button").click();
    });

    // MARK: The page for phones

    function draw() {
      if (document.body.classList.contains("wide")) {
        if (!state.bridges.some(b => b.id === chosen)) chosen = state.bridges[0]?.id ?? null;
        drawApp();
        return;
      }
      const many = state.bridges.length > 1;
      if (!targets().length || (chosen === "all" && !many)) chosen = state.bridges[0]?.id ?? null;
      const tabs = state.bridges.map(b => ({ id: b.id, name: b.name, lamp: b.stream === "onair" ? "red" : b.stream === "connecting" ? "yellow" : b.isReachable ? "green" : "" }));
      if (many) tabs.push({ id: "all", name: "All Bridges" });
      list($("tabs"), tabs, () => { const b = element("button", "", element("span", "lamp"), element("span")); b.role = "tab"; b.onclick = () => { chosen = b.dataset.id; store.set("bridge", chosen); asking = 0; draw(); want(); }; return b; }, (b, item) => {
        b.dataset.id = item.id; b.ariaSelected = item.id === chosen;
        b.children[0].className = "lamp " + (item.lamp ?? ""); b.children[0].hidden = item.id === "all"; text(b.children[1], item.name);
      });
      const now = targets(), all = test => every(now, test), onAir = all(b => b.stream !== "off"), any = now.some(b => b.stream === "onair");

      lit($("programs"), "many", now.length > 1);
      list($("programs"), now, () => element("div", "screen", element("img"), element("span", "tag")), (s, b) => {
        s.firstChild.dataset.id = "bridge:" + b.id; s.firstChild.alt = ""; show(s.firstChild); lit(s, "red", b.stream === "onair"); text(s.lastChild, b.name);
      });
      const one = now.length === 1 ? now[0] : null;
      const silent = one && state.sources.find(s => s.id === one.source && !s.hasPicture);
      lit($("figures"), "warn", silent);
      text($("figures"), silent ? "No picture from " + silent.name : !one ? "" : !one.isReachable && one.stream === "off" ? "Not reachable" : one.stream === "connecting" ? "Connecting…" : one.multiview ? shownOn(one) : one.stream === "onair" ? one.megabits.toFixed(1) + " Mb/s   " + Math.round(one.delay) + " ms" : "");

      list($("timers"), state.sources.filter(s => s.timer), () => { const b = element("button"); b.onclick = () => say("timers", b.dataset.id, b.dataset.act); return b; }, (b, s) => {
        b.dataset.id = s.id; b.dataset.act = s.timer === "running" ? "reset" : "start"; b.disabled = !welcome; text(b, (s.timer === "running" ? "Reset " : "Start ") + s.name);
      });

      list($("sources"), state.sources, () => {
        const b = element("button", "source", element("div", "screen", element("img")), element("div", "name", element("span", "number"), element("span")));
        b.onclick = () => say("bridges", chosen, "source", b.dataset.id); return b;
      }, (b, s) => {
        const free = switched(now), on = every(free, x => x.source === s.id);
        b.dataset.id = s.id; b.disabled = !welcome || !free.length; b.ariaPressed = on; b.title = s.name;
        const image = b.querySelector("img"); image.dataset.id = "source:" + s.id; image.alt = ""; show(image);
        text(b.querySelector(".number"), String(s.number)); text(b.querySelector(".name").lastChild, s.name);
        lit(b, "red", on && any); lit(b, "green", on && !any); lit(b, "live", !on && s.isOnAir);
      });

      lit($("cut"), "yellow", state.transition === "cut"); lit($("mix"), "yellow", state.transition === "mix");
      $("rate").querySelector("output").value = state.rate.toFixed(1);
      lit($("black"), "red", all(b => b.isBlack));
      const ask = onAir && Date.now() < asking;
      lit($("onair"), "red", onAir && !ask); lit($("onair"), "ask", ask); text($("onair"), ask ? "STOP?" : "ON AIR");
      for (const b of document.querySelectorAll("footer button")) b.disabled = !welcome;
      $("black").disabled = !welcome || !now.length;
      $("onair").disabled = !welcome || !now.some(b => b.isReachable || b.stream !== "off");
      $("cut").ariaPressed = state.transition === "cut"; $("mix").ariaPressed = state.transition === "mix"; $("black").ariaPressed = all(b => b.isBlack); $("onair").ariaPressed = onAir;
    }
    $("cut").onclick = () => say("transition", "cut");
    $("mix").onclick = () => say("transition", "mix");
    const step = by => say("transition", "rate", Math.max(.1, Math.min(10, Math.round((state.rate + by) * 10) / 10)));
    $("more").onclick = () => step(state.rate >= 1 ? .5 : .1);
    $("less").onclick = () => step(state.rate > 1 ? -.5 : -.1);
    $("black").onclick = () => say("bridges", chosen, "black", targets().every(b => b.isBlack) ? "off" : "on");
    // Going off air takes a second tap.
    $("onair").onclick = () => {
      if (targets().every(b => b.stream !== "off")) {
        if (Date.now() < asking) { asking = 0; say("bridges", chosen, "onair", "off"); } else { asking = Date.now() + 3000; setTimeout(draw, 3050); }
      } else say("bridges", chosen, "onair", "on");
      draw();
    };
    fit(); connect();
    </script>
    </body>
    </html>
    """#
}
