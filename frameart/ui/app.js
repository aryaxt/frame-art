{
let COVERS = [], CATS = [];   // category names; the list comes from the online catalog, never from this file
const COLORS = { black: "#222221", neutral: "#898886", antique: "#e0dbd2", warm: "#e7e7df", polar: "#e8e6e7", sand: "#a49171", seafoam: "#5a6865", sage: "#aab08d", burgandy: "#62272e", navy: "#27354a", apricot: "#efbc60", byzantine: "#885689", lavender: "#b6abb1", redorange: "#db6742", skyblue: "#69c0d3", turquoise: "#2e968d" };
const STYLES = [["none", "No matte"], ["modernthin", "Modern thin"], ["modern", "Modern"], ["modernwide", "Modern wide"], ["flexible", "Flexible"], ["shadowbox", "Shadowbox"]];
const PAD = { none: 0, modernthin: 3, modern: 6, modernwide: 10, flexible: 6, shadowbox: 6 };
const $ = id => document.getElementById(id);
const esc = s => String(s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;" }[c]));

// The per-launch key arrives in the URL hash; keep it for reloads in this tab.
const hk = new URLSearchParams(location.hash.slice(1)).get("k");
if (hk) { sessionStorage.setItem("k", hk); history.replaceState(null, "", location.pathname); }
const KEY = sessionStorage.getItem("k") || "";

const store = (k, d) => { try { return JSON.parse(localStorage.getItem(k)) ?? d; } catch (e) { return d; } };
const put = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) {} };
let picks = new Set(store("picks", []));
let cfg = Object.assign({ style: "none", color: "warm", slide: "0", shuffle: true, per: {} }, store("cfg", {}));
let art = [], cat = -1, mine = false, ontv = false, view = [], cur = -1, st = { uploaded: [], job: {} }, onTv = new Set();

const savePicks = () => put("picks", [...picks]);
const saveCfg = () => put("cfg", cfg);
const matteOf = id => { const o = cfg.per[id] || {}; const s = o.s || cfg.style; return s === "none" ? "none" : `${s}_${o.c || cfg.color}`; };

async function api(path, body) {
  const r = await fetch("/api/" + path, { method: body === undefined ? "GET" : "POST", headers: { "X-Key": KEY, "Content-Type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j.error || `HTTP ${r.status}`);
  return j;
}
function toast(m) { const t = $("toast"); t.textContent = m; t.classList.add("show"); clearTimeout(toast.h); toast.h = setTimeout(() => t.classList.remove("show"), 2600); }

// ---------- gallery ----------
// Type tiles: one per category in the catalog, so a new category shows up by itself. Its picture is the
// catalog's cover for it, or its first work.
const ICONS = { star: "<svg aria-hidden=\"true\" width=\"26\" height=\"26\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M12 3.5l2.6 5.4 5.9.8-4.3 4.1 1 5.9L12 16.9l-5.2 2.8 1-5.9L3.5 9.7l5.9-.8z\"/></svg>", tv: "<svg aria-hidden=\"true\" width=\"26\" height=\"26\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M3 5h18v12H3zM8 21h8M12 17v4\"/></svg>" };
const typeKey = () => mine ? "mine" : ontv ? "ontv" : cat < 0 ? "all" : String(cat);
const tile = (key, name, n, pic) => `<button class="tile" data-type="${key}">${pic}<span>${esc(name)} <small data-n="${key}">${n}</small></span></button>`;
const thumb = id => `<img src="${esc(`t/${id}.jpg`)}" alt="">`;
function tiles() {
  const types = CATS.map((name, i) => {
    const items = art.filter(a => a.c === i);
    return { name, i, n: items.length, cover: (items.find(a => a.id === COVERS[i]) || items[0])?.id };
  }).filter(t => t.n);
  const html = [
    tile("all", "All", art.length, `<span class="pic four">${types.slice(0, 4).map(t => thumb(t.cover)).join("")}</span>`),
    ...types.map(t => tile(t.i, t.name, t.n, `<span class="pic">${thumb(t.cover)}</span>`)),
    tile("mine", "Selected", "", '<span class="pic ico">' + ICONS.star + "</span>"),
    tile("ontv", "On my TV", "", '<span class="pic ico">' + ICONS.tv + "</span>"),
  ].join("");
  document.querySelectorAll(".tiles").forEach(el => el.innerHTML = html);
  paintTypes();
}
function paintTypes() {
  const key = typeKey();
  document.querySelectorAll(".tile").forEach(el => el.setAttribute("aria-pressed", el.dataset.type === key));
  $("typeNow").textContent = key === "all" ? "All" : key === "mine" ? "Selected" : key === "ontv" ? "On my TV" : CATS[cat];
  typeCounts();
}
function typeCounts() {
  document.querySelectorAll('[data-n="mine"]').forEach(el => el.textContent = picks.size || "");
  const n = art.filter(a => onTv.has(a.id)).length;
  document.querySelectorAll('[data-n="ontv"]').forEach(el => el.textContent = n || "");
}
function setType(key) {
  mine = key === "mine"; ontv = key === "ontv";
  cat = /^\d+$/.test(key) ? +key : -1;
  paintTypes(); render();
}
function openTypes(on) { $("typePanel").hidden = !on; $("typeBtn").setAttribute("aria-expanded", on); }
$("typeBtn").onclick = () => openTypes($("typePanel").hidden);
addEventListener("click", e => {
  const t = e.target.closest(".tile");
  if (t) {
    const fromPanel = !!t.closest("#typePanel");
    setType(t.dataset.type);
    if (fromPanel) {
      openTypes(false); $("typeBtn").focus({ preventScroll: true });
      // Start at the top of the new list, not halfway down it.
      const top = $("main").offsetTop - document.querySelector(".tools").offsetHeight;
      if (scrollY > top) scrollTo(0, top);
    }
  } else if (!e.target.closest(".tools")) openTypes(false);
});
addEventListener("keydown", e => { if (e.key === "Escape" && !$("typePanel").hidden) { openTypes(false); $("typeBtn").focus(); } });
const styleOpts = STYLES.map(([v, t]) => `<option value="${v}">${t}</option>`).join("");
$("dStyle").innerHTML = styleOpts;
$("lbStyle").innerHTML = styleOpts;
$("lbCol").innerHTML = Object.keys(COLORS).map(c => `<option>${c}</option>`).join("");
$("dCols").innerHTML = Object.entries(COLORS).map(([c, h]) => `<button class="sw" data-col="${c}" style="--c:${h}" title="${c}" aria-label="${c}"></button>`).join("");

function render() {
  const words = $("q").value.trim().toLowerCase().split(/\s+/).filter(Boolean);
  view = art.filter(a => (cat < 0 || a.c === cat) && (!mine || picks.has(a.id)) && (!ontv || onTv.has(a.id)) && words.every(w => a.k.includes(w)));
  const html = CATS.map((name, ci) => {
    const items = view.filter(a => a.c === ci);
    if (!items.length) return "";
    return `<section><h2>${cat < 0 ? `<span class="nm">${esc(name)}</span>` : ""}<small>${items.length} ${items.length === 1 ? "picture" : "pictures"}</small><button class="sa" data-sa="${ci}">select all</button><button class="sa" data-sn="${ci}">clear</button></h2><div class="grid">${items.map(card).join("")}</div></section>`;
  }).join("");
  $("main").innerHTML = html || '<p class="empty">Nothing matches. Try another search or filter.</p>';
  $("cnt").textContent = `${view.length} shown`;
  bar();
}
const card = a => `<div class="c${picks.has(a.id) ? " on" : ""}" data-id="${a.id}"><button class="im" data-open="${a.id}" aria-label="View ${esc(a.t)}"><img loading="lazy" decoding="async" src="t/${a.id}.jpg" alt="${esc(a.t)} by ${esc(a.a)}"></button><button class="tick" data-tick="${a.id}" aria-label="Select ${esc(a.t)}" aria-pressed="${picks.has(a.id)}" title="Select"></button><button class="qs" data-qs="${a.id}" aria-label="Show ${esc(a.t)} on TV">▶ Show on TV</button>${onTv.has(a.id) ? '<span class="badge">On TV</span>' : ""}<h3>${esc(a.t)}</h3><p>${esc(a.a)}</p></div>`;

function setPick(id, on) {
  on ? picks.add(id) : picks.delete(id); savePicks(); bar();
  const el = document.querySelector(`.c[data-id="${id}"]`);
  if (el) { el.classList.toggle("on", on); el.querySelector(".tick").setAttribute("aria-pressed", on); }
}
function bar() {
  typeCounts();
  const n = picks.size, fresh = [...picks].filter(id => !onTv.has(id)).length;
  $("nSel").textContent = `${n} selected`;
  $("nSel").hidden = !n; $("clearAll").hidden = !n; $("hint").hidden = !!n;
  $("addPicked").hidden = !n && !!st.tv;
  $("addPicked").textContent = !st.tv ? "Connect TV to add" : fresh ? `Add ${fresh} to TV` : (n ? "All selected are on TV" : "Select pictures to add");
  $("addPicked").disabled = !!st.tv && !fresh;
  // The bar appears only when there's something in it: a selection, or a send in progress.
  document.querySelector(".bar").classList.toggle("empty", !n && !st.job?.running);
}
async function showNow(id) {
  if (!st.tv) return openDlg();
  const a = art.find(x => x.id === id);
  try {
    toast(onTv.has(id) ? "Switching your TV…" : `Sending “${a.t}”. It appears on your TV in a few seconds.`);
    if (onTv.has(id)) { await api("show", { id }); toast("Now showing on your TV"); }
    else { await api("add", { items: [{ id, matte: matteOf(id), show: true }] }); poll(); }
  } catch (e) { toast(e.message); }
}
if (!store("tipSeen", false)) $("tip").hidden = false;
$("tipX").onclick = () => { $("tip").hidden = true; put("tipSeen", true); };

$("main").addEventListener("click", e => {
  const b = e.target.closest("button"); if (!b) return;
  if (b.dataset.qs) { showNow(b.dataset.qs); $("tip").hidden = true; put("tipSeen", true); return; }
  if (b.dataset.tick) setPick(b.dataset.tick, !picks.has(b.dataset.tick));
  else if (b.dataset.open) openLb(view.findIndex(a => a.id === b.dataset.open));
  else if (b.dataset.sa || b.dataset.sn) {
    const ci = +(b.dataset.sa ?? b.dataset.sn), on = !!b.dataset.sa;
    view.filter(a => a.c === ci).forEach(a => on ? picks.add(a.id) : picks.delete(a.id)); savePicks(); render();
  }
});
$("q").addEventListener("input", render);
$("clearAll").onclick = () => { picks.clear(); savePicks(); render(); };

// ---------- viewer ----------
function openLb(i) { if (i < 0) return; cur = i; showLb(); $("lb").classList.add("open"); }
function showLb() {
  const a = view[cur]; if (!a) return;
  $("lbImg").src = `t/${a.id}.jpg`; $("lbImg").alt = `${a.t} by ${a.a}`;
  $("lbT").textContent = a.t; $("lbA").textContent = `${a.a} · ${CATS[a.c]} · ${cur + 1} of ${view.length}`;
  const p = picks.has(a.id), t = onTv.has(a.id), [s, c] = (matteOf(a.id) + "_").split("_");
  $("lbPick").classList.toggle("on", p); $("lbPick").textContent = p ? "★ Selected" : "☆ Select";
  $("lbStyle").value = s; $("lbCol").value = c || cfg.color; $("lbCol").disabled = s === "none";
  $("lbAdd").hidden = t; $("lbShow").hidden = !t; $("lbRm").hidden = !t;
  $("lbAdd").disabled = !st.tv;
  paintMat();
}
function paintMat() {
  const a = view[cur]; const m = matteOf(a.id), el = $("lbMat");
  const [s, c] = m === "none" ? ["none", ""] : m.split("_");
  el.style.padding = PAD[s] + "vmin"; el.style.setProperty("--mc", c ? COLORS[c] : "transparent");
  el.classList.toggle("has", s !== "none"); el.classList.toggle("sb", s === "shadowbox");
}
const step = d => { cur = (cur + d + view.length) % view.length; showLb(); };
$("lbP").onclick = () => step(-1); $("lbN").onclick = () => step(1);
$("lbX").onclick = () => $("lb").classList.remove("open");
$("lbPick").onclick = () => { const a = view[cur]; setPick(a.id, !picks.has(a.id)); showLb(); };
async function setLbMatte() {
  const a = view[cur], s = $("lbStyle").value, c = $("lbCol").value;
  cfg.per[a.id] = { s, c }; saveCfg(); showLb();
  if (onTv.has(a.id)) { try { const r = await api("matte", { id: a.id, matte: matteOf(a.id) }); toast(r.result === "redrawn" ? "Matte changed on your TV" : "Matte saved. You'll see it when this picture is on screen."); } catch (e) { toast(e.message); } }
}
$("lbStyle").onchange = setLbMatte; $("lbCol").onchange = setLbMatte;
$("lbAdd").onclick = async () => {
  if (!st.tv) return openDlg();
  const a = view[cur];
  try { await api("add", { items: [{ id: a.id, matte: matteOf(a.id), show: true }] }); toast(`Sending “${a.t}”. It appears on your TV in a few seconds.`); poll(); } catch (e) { toast(e.message); }
};
$("lbShow").onclick = async () => { try { $("lbShow").disabled = true; toast("Switching your TV…"); await api("show", { id: view[cur].id }); toast("Now showing on your TV"); } catch (e) { toast(e.message); } finally { $("lbShow").disabled = false; } };
$("lbRm").onclick = async () => { try { await api("remove", { ids: [view[cur].id] }); toast("Removed from your TV"); await poll(); showLb(); } catch (e) { toast(e.message); } };
addEventListener("keydown", e => {
  if (!$("lb").classList.contains("open")) return;
  if (e.key === "Escape") $("lb").classList.remove("open");
  if (e.key === "ArrowLeft") step(-1);
  if (e.key === "ArrowRight") step(1);
});

// ---------- TV ----------
async function addToTv(ids) {
  if (!st.tv) return openDlg();
  const items = ids.filter(id => !onTv.has(id)).map(id => ({ id, matte: matteOf(id) }));
  if (!items.length) return toast("Already on your TV");
  try { await api("add", { items }); toast(`Sending ${items.length} to your TV…`); poll(); } catch (e) { toast(e.message); }
}
$("addPicked").onclick = () => st.tv ? addToTv([...picks]) : openDlg();
$("cancel").onclick = () => api("cancel", {}).then(() => toast("Stopping after the current picture"));

function paintSet() {
  $("dStyle").value = cfg.style; $("slide").value = cfg.slide; $("shuf").checked = cfg.shuffle;
  document.querySelectorAll("#dCols .sw").forEach(b => { b.classList.toggle("on", b.dataset.col === cfg.color); b.disabled = cfg.style === "none"; });
}
$("dStyle").onchange = e => { cfg.style = e.target.value; saveCfg(); paintSet(); };
$("dCols").addEventListener("click", e => { const b = e.target.closest(".sw"); if (!b || b.disabled) return; cfg.color = b.dataset.col; saveCfg(); paintSet(); });
$("slide").onchange = e => { cfg.slide = e.target.value; saveCfg(); };
$("shuf").onchange = e => { cfg.shuffle = e.target.checked; saveCfg(); };
$("applySlide").onclick = async () => { if (!st.tv) return openDlg(); try { await api("slideshow", { minutes: +cfg.slide, shuffle: cfg.shuffle }); toast(+cfg.slide ? "Slideshow set on your TV" : "Slideshow turned off"); } catch (e) { toast(e.message); } };
paintSet();

// ---------- your own photos ----------
let ownFit = "fill";
const ownThumb = cid => `/own/${encodeURIComponent(cid)}.jpg?k=${encodeURIComponent(KEY)}`;
async function paintOwn() {
  let list = [];
  try { list = await api("own"); } catch (e) {}
  $("oHave").hidden = !list.length;
  $("oGrid").innerHTML = list.map(o => `<div class="oc"><img src="${ownThumb(o.cid)}" alt="${esc(o.name)}"><div><button class="go" data-oshow="${esc(o.cid)}">Show</button><button data-orm="${esc(o.cid)}">Remove</button></div></div>`).join("");
}
function openOwn() { if (!st.tv) { toast("Connect your TV first"); return openDlg(); } $("own").classList.add("open"); paintOwn(); }
const closeOwn = () => $("own").classList.remove("open");
async function sendOwn(files) {
  files = [...files].filter(f => f.type.startsWith("image/") || /\.(heic|heif)$/i.test(f.name));
  if (!files.length) return toast("Those aren't photos");
  if (!st.tv) return openDlg();
  let ok = 0;
  for (const [i, f] of files.entries()) {
    $("oProg").hidden = false; $("oProg").textContent = `Sending ${i + 1} of ${files.length}: ${f.name}…`;
    const q = new URLSearchParams({ name: f.name.replace(/\.[^.]+$/, ""), fit: ownFit, matte: "none", show: i === 0 ? "1" : "0" });
    try {
      const r = await fetch("/api/own/upload?" + q, { method: "POST", headers: { "X-Key": KEY, "Content-Type": "application/octet-stream" }, body: f });
      const j = await r.json().catch(() => ({}));
      if (!r.ok) throw new Error(j.error || `HTTP ${r.status}`);
      ok++; paintOwn();
    } catch (e) { toast(`${f.name}: ${e.message}`); }
  }
  $("oProg").textContent = ok ? `Done. ${ok} photo${ok > 1 ? "s" : ""} added${ok ? ", and the first is on your TV now" : ""}.` : "Nothing was sent.";
}
$("ownBtn").onclick = openOwn; $("ownBtn2").onclick = openOwn;
$("oX").onclick = closeOwn;
$("own").addEventListener("click", async e => {
  if (e.target === $("own")) return closeOwn();
  const f = e.target.closest("[data-fit]");
  if (f) { ownFit = f.dataset.fit; document.querySelectorAll("#own [data-fit]").forEach(b => { b.classList.toggle("on", b === f); b.setAttribute("aria-checked", b === f); }); }
  const s = e.target.closest("[data-oshow]");
  if (s) { s.disabled = true; toast("Switching your TV…"); try { await api("own/show", { cid: s.dataset.oshow }); toast("Now showing on your TV"); } catch (err) { toast(err.message); } s.disabled = false; }
  const r = e.target.closest("[data-orm]");
  if (r) { r.disabled = true; try { await api("own/remove", { cid: r.dataset.orm }); paintOwn(); toast("Removed from your TV"); } catch (err) { toast(err.message); r.disabled = false; } }
});
$("oFile").onchange = e => { sendOwn(e.target.files); e.target.value = ""; };
const drop = $("oDrop");
["dragenter", "dragover"].forEach(t => drop.addEventListener(t, e => { e.preventDefault(); drop.classList.add("over"); }));
["dragleave", "drop"].forEach(t => drop.addEventListener(t, () => drop.classList.remove("over")));
drop.addEventListener("drop", e => { e.preventDefault(); sendOwn(e.dataTransfer.files); });
// Dropping photos anywhere on the window opens Your photos and sends them.
addEventListener("dragover", e => { if ([...(e.dataTransfer?.types || [])].includes("Files")) e.preventDefault(); });
addEventListener("drop", e => { if (e.target.closest && e.target.closest("#oDrop")) return; if (e.dataTransfer?.files?.length) { e.preventDefault(); openOwn(); sendOwn(e.dataTransfer.files); } });
addEventListener("keydown", e => { if (e.key === "Escape" && $("own").classList.contains("open")) closeOwn(); });

function openDlg() { $("dlg").classList.add("open"); paintDlg(); if (!st.scanning) api("scan", {}).then(poll); }
$("dClose").onclick = () => $("dlg").classList.remove("open");
$("dlg").addEventListener("click", e => { if (e.target === $("dlg")) $("dlg").classList.remove("open"); });
addEventListener("keydown", e => { if (e.key === "Escape" && $("dlg").classList.contains("open")) $("dlg").classList.remove("open"); });
$("dScan").onclick = () => api("scan", {}).then(poll);
$("tvbtn").onclick = () => st.tv ? (confirmForget()) : openDlg();
function confirmForget() { openDlg(); }
$("dIpGo").onclick = () => pair($("dIp").value.trim());
$("dlg").addEventListener("click", e => { const b = e.target.closest("[data-ip]"); if (b) pair(b.dataset.ip); if (e.target.id === "forget") api("forget", {}).then(poll); });
async function pair(ip) { if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(ip)) return toast("That doesn't look like an address, e.g. 192.168.1.50"); try { await api("pair", { ip }); poll(); } catch (e) { toast(e.message); } }
function paintDlg() {
  $("dT").textContent = st.tv ? "Your Frame TVs" : "Connect your Frame";
  let h = "";
  if (st.pairing === "waiting") h = '<div class="wait"><div class="spin"></div><b>Look at your TV</b><p class="note">Press <b>Allow</b> with the remote when it asks whether FrameArt may connect. You only do this once.</p></div>';
  else {
    if (st.pairing && st.pairing !== "ok") h += `<p class="note">${esc(st.pairing)}. Make sure the TV is on and on the same Wi‑Fi, then try again.</p>`;
    const list = [...(st.tvs || [])];
    if (st.tv && !list.some(t => t.ip === st.tv.ip)) list.unshift(st.tv);
    h += list.map(t => {
      const cur = st.tv && t.ip === st.tv.ip;
      const btn = cur ? '<span class="cur">✓ Connected</span>' : `<button data-ip="${esc(t.ip)}">${st.tv ? "Switch" : "Connect"}</button>`;
      return `<div class="tvitem${t.asleep ? " asleep" : ""}"><div><b>${esc(t.name)}</b><span>${t.asleep ? "Not answering: turn it on, then search again" : esc(t.model) + " · " + esc(t.ip)}</span></div>${btn}</div>`;
    }).join("");
    if (st.scanning) h += '<div class="wait"><div class="spin"></div><p class="note">Looking for Frame TVs on your Wi‑Fi…</p></div>';
    else if (!list.length) h += '<p class="note">No Frame found yet. Turn the TV on (Art Mode is fine), check this computer is on the same Wi‑Fi, then search again. Guest networks can hide TVs.</p>';
  }
  $("dBody").innerHTML = h;
}

let polling = false;
async function poll() {
  try {
    st = await api("state");
  } catch (e) {
    $("tvtext").textContent = "Frame Art isn't running. Open the app again."; return;
  }
  onTv = new Set(st.uploaded);
  // The app found a newer list online: show it without a restart.
  if (catV !== null && st.catalog !== catV) loadCatalog().then(render, () => {});
  const pill = $("tvpill");
  pill.classList.toggle("on", !!st.tv);
  $("tvtext").textContent = st.tv ? `Connected to ${st.tv.name}` : st.scanning ? "Looking for your Frame…" : st.tvs?.length ? `Found ${st.tvs.length === 1 ? st.tvs[0].name : st.tvs.length + " Frames"}` : "No TV connected";
  $("tvbtn").textContent = st.tv ? "Change" : "Connect";
  const j = st.job || {};
  $("prog").hidden = !j.running;
  if (j.running) { $("ptext").textContent = `Sending ${Math.min(j.done + 1, j.total)} of ${j.total}${j.current ? ": " + j.current : ""}`; $("pbar").style.width = (100 * j.done / Math.max(1, j.total)) + "%"; }
  if (poll.wasRunning && !j.running) { toast(j.stopped || (j.failed?.length ? `Done. ${j.failed.length} couldn't be sent.` : j.shown && j.total === 1 ? "Now showing on your TV" : `Done. ${j.total} added to your TV’s My Photos.`)); render(); }
  poll.wasRunning = j.running;
  if ($("dlg").classList.contains("open")) { if (st.pairing === "ok" && st.tv && poll.wasPairing) { $("dlg").classList.remove("open"); toast(`Connected to ${st.tv.name}`); } else paintDlg(); }
  poll.wasPairing = st.pairing === "waiting";
  if (j.running || poll.n++ % 4 === 0) document.querySelectorAll(".c").forEach(el => { const t = onTv.has(el.dataset.id), b = el.querySelector(".badge"); if (t && !b) el.querySelector(".tick").insertAdjacentHTML("afterend", '<span class="badge">On TV</span>'); if (!t && b) b.remove(); });
  bar();
  if ($("lb").classList.contains("open")) { const a = view[cur]; if (a) { $("lbAdd").hidden = onTv.has(a.id); $("lbShow").hidden = $("lbRm").hidden = !onTv.has(a.id); $("lbAdd").disabled = !st.tv; } }
}
poll.n = 0;
setInterval(poll, 1500);

let catV = null;
async function loadCatalog() {
  const d = await (await fetch("catalog.json")).json();
  const open = $("lb").classList.contains("open") ? view[cur]?.id : null;
  catV = d.version; CATS = d.categories; COVERS = d.covers || [];
  if (cat >= CATS.length) cat = -1;
  art = d.art.map(a => ({ ...a, k: (a.t + " " + a.a + " " + CATS[a.c]).toLowerCase() }));
  const ids = new Set(art.map(a => a.id));
  picks = new Set([...picks].filter(id => ids.has(id)));
  tiles();
  if (open) { render(); const i = view.findIndex(a => a.id === open); if (i < 0) $("lb").classList.remove("open"); else { cur = i; showLb(); } }
}
loadCatalog().then(async () => {
  $("hero").style.backgroundImage = 'url("hero.jpg")';
  $("heroCap").textContent = "The Hunters in the Snow — Pieter Bruegel the Elder";
  await poll();
  render();
  if (!st.tv) setTimeout(() => { if (!st.tv) openDlg(); }, 1200);
});
}
