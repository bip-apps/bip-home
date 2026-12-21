// bip-home admin page. No framework, no external files; everything shown goes through textContent.
"use strict";

let ME = null;      // {auth, csrf, hasPassword, viaToken, box}
let FACTS = {};     // from `bip web facts`: {key: value} (and key+"_all": [values])
const main = document.getElementById("main");
const tabsEl = document.getElementById("tabs");

// ---------------------------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------------------------
function h(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === false || v === null || v === undefined) continue;
    if (k === "class") e.className = v;
    else if (k === "text") e.textContent = v;
    else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v === true ? "" : v);
  }
  for (const c of kids.flat()) {
    if (c === null || c === undefined || c === false) continue;
    e.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
  return e;
}
function icon(name, cls) {
  const ns = "http://www.w3.org/2000/svg";
  const s = document.createElementNS(ns, "svg");
  s.setAttribute("class", cls || "i");
  s.setAttribute("aria-hidden", "true");
  const u = document.createElementNS(ns, "use");
  u.setAttribute("href", "#i-" + name);
  s.append(u);
  return s;
}
function show(...nodes) { main.replaceChildren(...nodes); window.scrollTo(0, 0); }
function msg(kind, ...text) { return h("div", { class: "msg " + kind }, ...text); }
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }
function has(list, x) { return (" " + (list || "") + " ").includes(" " + x + " "); }
function ago(epoch) {
  const s = Date.now() / 1000 - Number(epoch);
  if (!epoch || epoch === "0" || isNaN(s)) return "never";
  if (s < 3600) return Math.max(1, Math.round(s / 60)) + " min ago";
  if (s < 48 * 3600) return Math.round(s / 3600) + " h ago";
  return Math.round(s / 86400) + " days ago";
}
function size(bytes) {
  const n = Number(bytes);
  if (n > 1e9) return (n / 1e9).toFixed(1) + " GB";
  if (n > 1e6) return (n / 1e6).toFixed(1) + " MB";
  return Math.max(1, Math.round(n / 1e3)) + " kB";
}
const APP_NAMES = { bipplay: "BipPlay", bippic: "BipPic" };
const MODE_NAMES = { lan: "Home Wi-Fi", tailscale: "Tailscale", domain: "Your own domain" };
const MODE_ICONS = { lan: "wifi", tailscale: "shield", domain: "globe" };

async function api(path, body) {
  const opt = { method: body ? "POST" : "GET", headers: {}, credentials: "same-origin", cache: "no-store" };
  if (body) {
    opt.headers["Content-Type"] = "application/json";
    if (ME && ME.csrf) opt.headers["X-CSRF"] = ME.csrf;
    opt.body = JSON.stringify(body);
  }
  const r = await fetch(path, opt);
  let d = {};
  try { d = await r.json(); } catch (e) { d = {}; }
  if (r.status === 401 && path !== "/api/login" && path !== "/api/claim" && path !== "/api/reveal" && path !== "/api/password") {
    location.replace("/");
    throw new Error("Please sign in again.");
  }
  if (!r.ok) { const e = new Error(d.error || "Error " + r.status); e.status = r.status; throw e; }
  return d;
}

// "::bip:: key=value" lines -> {key: [values]}; the log without them.
function splitEmits(text) {
  const emits = {};
  const lines = [];
  for (const line of text.split("\n")) {
    if (line.startsWith("::bip:: ") && line.includes("=")) {
      const i = line.indexOf("=");
      (emits[line.slice(8, i).trim()] ||= []).push(line.slice(i + 1));
    } else lines.push(line);
  }
  return { emits, log: lines.join("\n") };
}
function one(emits, k) { const v = emits[k]; return v && v.length ? v[v.length - 1] : ""; }

async function loadFacts() {
  const r = await api("/api/facts");
  FACTS = {};
  for (const [k, v] of Object.entries(r.emits || {})) { FACTS[k] = v[v.length - 1]; FACTS[k + "_all"] = v; }
  document.getElementById("ver").textContent = FACTS.version ? "version " + FACTS.version : "";
  return FACTS;
}

// ---------------------------------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------------------------------
function field(labelText, input, hint) {
  const id = "f" + Math.random().toString(36).slice(2);
  input.id = id;
  return h("div", {}, h("label", { for: id, text: labelText }), input, hint ? h("p", { class: "hint", text: hint }) : null);
}
function choices(name, items, value, onPick) {
  const wrap = h("div", { class: "choices", role: "radiogroup" });
  for (const it of items) {
    const input = h("input", { type: "radio", name, value: it.value, checked: it.value === value });
    const card = h("label", { class: "choice" + (it.value === value ? " on" : "") },
      input, icon(it.icon, "ic"),
      h("div", {}, h("b", {}, it.title, it.tag ? h("span", { class: "tag", text: it.tag }) : null),
        h("div", { class: "muted", text: it.text || "" }),
        it.bullets ? h("ul", {}, it.bullets.map((b) => h("li", { text: b }))) : null));
    input.addEventListener("change", () => {
      wrap.querySelectorAll(".choice").forEach((c) => c.classList.remove("on"));
      card.classList.add("on");
      onPick(it.value);
    });
    wrap.append(card);
  }
  return wrap;
}
function copyBox(text) {
  const input = h("input", { type: "text", value: text, readonly: true, "aria-label": "Link" });
  const btn = h("button", { type: "button", text: "Copy" });
  btn.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(text); btn.textContent = "Copied"; }
    catch (e) { input.select(); document.execCommand && document.execCommand("copy"); btn.textContent = "Copied"; }
    setTimeout(() => (btn.textContent = "Copy"), 2000);
  });
  return h("div", { class: "linkbox" }, input, btn);
}
function qrCard(title, link, ...lines) {
  return h("div", { class: "card accent" },
    h("h2", { text: title }),
    h("div", { class: "qr" },
      h("img", { src: "/qr?d=" + encodeURIComponent(link), alt: "QR code for " + title }),
      ...lines,
      copyBox(link)));
}
function busyLine(text) { return h("div", { class: "row" }, h("div", { class: "spinner" }), h("span", { text })); }

// Doctor / access-list style output -> readable checks.
function checksView(log) {
  const out = h("div");
  let box = null;
  const ensure = () => { if (!box) { box = h("div", { class: "card" }); out.append(box); } return box; };
  for (const raw of log.split("\n")) {
    const line = raw.replace(/\s+$/, "");
    if (!line.trim()) continue;
    let m;
    if ((m = line.match(/^==> (.*)$/))) { box = h("div", { class: "card" }, h("h3", { text: m[1] })); out.append(box); continue; }
    if ((m = line.match(/^\s*\[(ok|!|x)\] (.*)$/))) {
      const k = m[1] === "ok" ? "ok" : m[1] === "!" ? "warn" : "bad";
      ensure().append(h("div", { class: "check " + k }, icon(k), h("div", { text: m[2] })));
      continue;
    }
    if ((m = line.match(/^\s*What to do: (.*)$/))) {
      const last = ensure().lastElementChild;
      const fix = h("div", { class: "fix", text: "What to do: " + m[1] });
      if (last && last.classList.contains("check")) last.lastElementChild.append(fix); else ensure().append(fix);
      continue;
    }
    ensure().append(h("div", { class: "muted small mono", text: line.trim() }));
  }
  return out;
}

// ---------------------------------------------------------------------------------------------
// Jobs: start a `bip` command on the server and follow its output
// ---------------------------------------------------------------------------------------------
async function startJob(action, args, secrets) {
  const r = await api("/api/run", { action, args: args || {}, secrets: secrets || {} });
  if (r.ok) return r.job;
  if (r.error === "busy") {
    const e = new Error("Something else is running (" + r.action + "). Wait until it ends.");
    e.busyJob = r.job;
    throw e;
  }
  throw new Error(r.error || "Refused");
}

// Polls a job; calls onUpdate({log, emits, done, rc}) after each read. Resolves at the end.
async function followJob(id, onUpdate) {
  let text = "", offset = 0, fails = 0;
  for (;;) {
    let r;
    try { r = await api("/api/job?id=" + encodeURIComponent(id) + "&offset=" + offset); fails = 0; }
    catch (e) { if (++fails > 20) throw e; await sleep(3000); continue; }
    if (!r.ok) throw new Error(r.error || "The job is gone (the helper restarted?).");
    text += r.data || "";
    offset = r.offset;
    const st = splitEmits(text);
    const state = { log: st.log, emits: st.emits, done: r.done, rc: r.rc };
    onUpdate && onUpdate(state);
    if (r.done) return state;
    await sleep(r.data ? 600 : 1500);
  }
}

async function runQuick(action, args, secrets) { return followJob(await startJob(action, args, secrets)); }

function errorLines(log) {
  const errs = log.split("\n").filter((l) => /^Error:|^\s*\[x\]/.test(l)).map((l) => l.replace(/^Error:\s*/, "").replace(/^\s*\[x\]\s*/, ""));
  return errs.length ? errs.slice(-3).join(" ") : "";
}

// A full-screen view of a long job (setup, update, access...), with the guided steps it needs.
function jobView(id, title, opts) {
  opts = opts || {};
  const status = busyLine("Working... this page updates by itself. You can close it and come back.");
  const current = h("p", { class: "muted" });
  const guide = h("div");
  const result = h("div");
  const pre = h("pre", { class: "log" });
  const details = h("details", {}, h("summary", { text: "Show details (what the server is doing)" }), pre);
  const cancel = h("button", { type: "button", class: "link", text: "Stop this" });
  cancel.addEventListener("click", async () => {
    if (!confirm("Stop it now? You can run it again later.")) return;
    try { await api("/api/cancel", { job: id }); } catch (e) { alert(e.message); }
  });
  const wrap = h("div", {}, h("h1", { text: title }), h("div", { class: "card" }, status, current, opts.cancel === false ? null : cancel), guide, result, details);
  show(wrap);
  let tsShown = "", pkShown = "", cfShown = 0;
  return followJob(id, (st) => {
    pre.textContent = st.log;
    if (details.open) pre.scrollTop = pre.scrollHeight;
    const steps = st.log.split("\n").filter((l) => l.startsWith("==> "));
    if (steps.length) current.textContent = "Now: " + steps[steps.length - 1].slice(4);
    // Tailscale prints a sign-in link and waits for it.
    const ts = (st.log.match(/https:\/\/login\.tailscale\.com\/[A-Za-z0-9/._?=&%-]+/g) || []).pop() || "";
    const tsDone = /Tailscale name:/.test(st.log);
    if (ts && ts !== tsShown && !tsDone) {
      tsShown = ts;
      guide.replaceChildren(h("div", { class: "card accent" },
        h("h2", {}, icon("shield"), " Connect this server to Tailscale"),
        h("ol", { class: "steps" },
          h("li", { text: "Tap the button and sign in to Tailscale (no account yet? It's free: sign up with Google, Microsoft or Apple)." }),
          h("li", { text: "Approve this computer. Then come back here: the setup goes on by itself." })),
        h("div", { class: "actions" }, h("a", { class: "btn primary", href: ts, target: "_blank", rel: "noopener noreferrer", text: "Sign in to Tailscale" }))));
    } else if (tsDone && tsShown) { guide.replaceChildren(); tsShown = ""; }
    // Cloudflare public hostnames to add by hand (no API token given).
    const routes = st.emits.cf_route || [];
    if (routes.length && routes.length !== cfShown) {
      cfShown = routes.length;
      guide.append(h("div", { class: "card warn" },
        h("h2", {}, icon("globe"), " Add these in Cloudflare"),
        h("p", { text: "Zero Trust > Networks > Tunnels > your tunnel > Public Hostnames > Add, for each line (type HTTP):" }),
        h("table", {}, h("tr", {}, h("th", { text: "Hostname" }), h("th", { text: "Service" })),
          routes.map((r) => { const [a, b] = r.split(" "); return h("tr", {}, h("td", { text: a }), h("td", { class: "mono", text: b || "" })); }))));
    }
    const pk = one(st.emits, "passkey_link");
    if (pk && pk !== pkShown) { pkShown = pk; guide.append(passkeyCard(pk)); }
    if (st.done) {
      status.replaceChildren(st.rc === 0
        ? h("div", { class: "row" }, icon("ok"), h("b", { text: opts.okText || "Done." }))
        : h("div", { class: "row" }, icon("bad"), h("b", { text: (opts.failText || "It didn't work.") + " " + errorLines(st.log) })));
      status.parentElement.classList.add(st.rc === 0 ? "ok" : "bad");
      cancel.remove();
      current.textContent = st.rc === 0 ? "" : "The details below say what happened. 'Check everything' (Status) explains most problems.";
      if (st.rc !== 0) details.open = true;
      if (opts.onDone) opts.onDone(st, result);
    }
  });
}

function passkeyCard(link) {
  return h("div", { class: "card accent" },
    h("h2", {}, icon("key"), " Add your passkey (about 1 minute)"),
    h("ol", { class: "steps" },
      h("li", { text: "Tap the button (it works once, for 1 hour)." }),
      h("li", { text: "Pocket ID signs you in: choose Add Passkey and confirm with your fingerprint, face or PIN." }),
      h("li", { text: "That's it: in BipPic choose \"Sign in with passkey\"." })),
    h("div", { class: "actions" }, h("a", { class: "btn primary", href: link, target: "_blank", rel: "noopener noreferrer", text: "Add my passkey" })),
    h("p", { class: "hint", text: "The phone or computer you use must reach your server (Tailscale on, or your domain)." }));
}

// ---------------------------------------------------------------------------------------------
// Sign in / password
// ---------------------------------------------------------------------------------------------
function viewLogin() {
  tabsEl.hidden = true;
  const e = new URLSearchParams(location.search).get("e");
  const pw = h("input", { type: "password", autocomplete: "current-password", required: true });
  const out = h("div");
  const form = h("form", {}, field("Admin password", pw), h("div", { class: "actions" }, h("button", { class: "primary wide", type: "submit", text: "Sign in" })));
  form.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    out.replaceChildren(busyLine("Checking..."));
    try { await api("/api/login", { password: pw.value }); location.replace("/"); }
    catch (err) { out.replaceChildren(msg("bad", err.message)); pw.select(); }
  });
  show(h("h1", { text: "Your bip-home" }),
    e === "token" ? msg("bad", "That sign-in link was already used or is too old. On the server, type ", h("code", { text: "bip web" }), " for a new one.") : null,
    e === "wait" ? msg("bad", "Too many tries. Wait 15 minutes.") : null,
    ME.hasPassword ? h("div", { class: "card" }, form, out,
      h("p", { class: "hint" }, "Forgot it? On the server, type ", h("code", { text: "bip web --reset-password" }), "."))
      : codeCard());
}

// First sign-in by typing the setup code (a Bip box: docs/box.md), or the link printed by `bip web`.
function codeCard() {
  const code = h("input", { type: "text", autocomplete: "off", autocapitalize: "characters", spellcheck: "false", required: true });
  const out = h("div");
  const form = h("form", {}, field("Setup code", code, ME.box
    ? "The code you wrote in the bip-box.txt file, or the one the box wrote there (also shown on a screen plugged into the box). Capitals, spaces and dashes don't matter."
    : "The code from your server. Capitals, spaces and dashes don't matter."),
  h("div", { class: "actions" }, h("button", { class: "primary wide", type: "submit", text: "Continue" })), out);
  form.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    out.replaceChildren(busyLine("Checking..."));
    try { await api("/api/claim", { code: code.value }); location.replace("/"); }
    catch (err) { out.replaceChildren(msg("bad", err.message)); code.select(); }
  });
  return h("div", { class: "card" }, form,
    h("p", { class: "hint" }, "Or, on the server, type ", h("code", { text: "sudo bip web" }), " and open the link it prints (or scan its QR code with your phone)."));
}

function passwordForm(first, onDone) {
  const cur = h("input", { type: "password", autocomplete: "current-password" });
  const p1 = h("input", { type: "password", autocomplete: "new-password", minlength: "10", required: true });
  const p2 = h("input", { type: "password", autocomplete: "new-password", required: true });
  const out = h("div");
  const needCurrent = !first && ME.hasPassword && !ME.viaToken;
  const form = h("form", {},
    needCurrent ? field("Current password", cur) : null,
    field(first ? "Choose a password" : "New password", p1, "At least 10 characters. A few words you'll remember work well."),
    field("Type it again", p2),
    h("div", { class: "actions" }, h("button", { class: "primary wide", type: "submit", text: first ? "Save and continue" : "Change password" })), out);
  form.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    if (p1.value.length < 10) return out.replaceChildren(msg("bad", "At least 10 characters, please."));
    if (p1.value !== p2.value) return out.replaceChildren(msg("bad", "The two passwords are different."));
    out.replaceChildren(busyLine("Saving..."));
    try {
      await api("/api/password", { current: cur.value, new: p1.value });
      ME = await api("/api/me");
      out.replaceChildren(msg("ok", "Saved."));
      onDone && onDone();
    } catch (err) { out.replaceChildren(msg("bad", err.message)); }
  });
  return form;
}

function viewSetPassword() {
  tabsEl.hidden = true;
  show(h("h1", { text: "Welcome to bip-home" }),
    h("p", { text: "First, choose a password for this page. You'll use it to come back here (from any phone or computer at home)." }),
    h("div", { class: "card" }, passwordForm(true, boot)),
    h("p", { class: "hint" }, "Forgot it later? On the server: ", h("code", { text: "bip web --reset-password" }), "."));
}

// ---------------------------------------------------------------------------------------------
// First-run wizard: the same four questions as the terminal, then `bip setup`
// ---------------------------------------------------------------------------------------------
const TZ_LIST = ["UTC", "Europe/London", "Europe/Dublin", "Europe/Lisbon", "Europe/Paris", "Europe/Brussels", "Europe/Amsterdam",
  "Europe/Berlin", "Europe/Zurich", "Europe/Madrid", "Europe/Rome", "Europe/Vienna", "Europe/Stockholm", "Europe/Warsaw",
  "Europe/Athens", "Europe/Helsinki", "Europe/Istanbul", "Africa/Algiers", "Africa/Casablanca", "Africa/Tunis", "Africa/Cairo",
  "Africa/Lagos", "Africa/Johannesburg", "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles",
  "America/Toronto", "America/Montreal", "America/Mexico_City", "America/Sao_Paulo", "America/Buenos_Aires", "Asia/Dubai",
  "Asia/Kolkata", "Asia/Singapore", "Asia/Shanghai", "Asia/Tokyo", "Asia/Seoul", "Australia/Sydney", "Pacific/Auckland"];

function viewWizard() {
  tabsEl.hidden = true;
  let tzGuess = "";
  try { tzGuess = Intl.DateTimeFormat().resolvedOptions().timeZone || ""; } catch (e) { tzGuess = ""; }
  const W = { step: 0, email: FACTS.email || "", tz: FACTS.tz || tzGuess || FACTS.tz_default || "UTC",
    apps: "both", access: "tailscale", domain: "", tunnel: "", api: "" };
  const mem = Number(FACTS.mem_gb || 0);
  const steps = [stepEmail, stepTz, stepApps, stepAccess, stepReview];

  function frame(title, intro, body, next, nextLabel) {
    const out = h("div");
    const dots = h("div", { class: "dots", "aria-hidden": "true" }, [0, 1, 2, 3, 4].map((i) => h("i", { class: i <= W.step ? "on" : "" })));
    const back = W.step > 0 ? h("button", { type: "button", text: "Back", onclick: () => { W.step--; render(); } }) : null;
    const form = h("form", {}, body, out, h("div", { class: "actions" }, back, h("button", { class: "primary", type: "submit", text: nextLabel || "Next" })));
    form.addEventListener("submit", (ev) => {
      ev.preventDefault();
      const problem = next();
      if (problem === true) return;   // handled (Install)
      if (problem) { out.replaceChildren(msg("bad", problem)); return; }
      W.step++; render();
    });
    show(h("p", { class: "muted small", text: W.step < 4 ? "Question " + (W.step + 1) + " of 4" : "Ready" }), dots,
      h("h1", { text: title }), intro ? h("p", { class: "muted", text: intro }) : null, form);
    const first = form.querySelector("input:not([type=radio])"); if (first) first.focus();
  }
  function stepEmail() {
    const e = h("input", { type: "email", autocomplete: "email", value: W.email, required: true, placeholder: "you@example.org" });
    frame("Your email", "It becomes your admin account (BipPic sign-in, passkeys). It stays on your server: it's never sent anywhere.",
      field("Email", e), () => { W.email = e.value.trim(); return /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(W.email) ? "" : "That doesn't look like an email."; });
  }
  function stepTz() {
    const list = h("datalist", { id: "tzs" }, TZ_LIST.map((z) => h("option", { value: z })));
    const t = h("input", { type: "text", list: "tzs", value: W.tz, autocomplete: "off", spellcheck: "false" });
    frame("Your time zone", "For kids' bedtime, the night-time downloads, and the dates of your photos. This phone's own is proposed.",
      h("div", {}, field("Time zone", t, "Examples: Europe/Paris, America/New_York, Africa/Algiers"), list),
      () => { W.tz = t.value.trim(); return /^(UTC|[A-Za-z]+(\/[A-Za-z0-9_+-]+){1,2})$/.test(W.tz) ? "" : "Use a name like Europe/Paris."; });
  }
  function stepApps() {
    const low = (need) => (mem && mem < need ? "This computer has " + mem + " GB of memory: " + need + " GB or more is advised." : "");
    frame("Which apps?", "You can't easily change this later, so pick what your family will use.",
      choices("apps", [
        { value: "bipplay", icon: "play", title: "BipPlay", text: "Videos for the family, with a safer kids mode.", bullets: ["Needs 4 GB of memory (8 GB better)", low(4)].filter(Boolean) },
        { value: "bippic", icon: "photo", title: "BipPic", text: "Your family photos at home (built on Immich), shared with the people you choose.", bullets: ["Needs 8 GB of memory and room for all your photos", low(6)].filter(Boolean) },
        { value: "both", icon: "both", title: "Both", tag: "most families", text: "Videos and photos on the same server.", bullets: ["8 GB of memory or more", low(6)].filter(Boolean) },
      ], W.apps, (v) => (W.apps = v)), () => "");
  }
  function stepAccess() {
    const extra = h("div");
    const domainFields = () => {
      if (W.access !== "domain") return extra.replaceChildren();
      const d = h("input", { type: "text", value: W.domain, placeholder: "photos.smithfamily.net", autocapitalize: "off", spellcheck: "false" });
      const t = h("input", { type: "password", value: W.tunnel, autocomplete: "off", placeholder: "eyJ..." });
      const a = h("input", { type: "password", value: W.api, autocomplete: "off" });
      d.addEventListener("input", () => (W.domain = d.value.trim()));
      t.addEventListener("input", () => (W.tunnel = t.value.trim()));
      a.addEventListener("input", () => (W.api = a.value.trim()));
      extra.replaceChildren(h("div", { class: "card" },
        field(W.apps === "bipplay" ? "Your BipPlay address" : "Your photo address", d, "A full name on your domain. Sign-in becomes auth.<your domain>, BipPlay play.<your domain>."),
        h("h3", { text: "Cloudflare Tunnel (free)" }),
        h("ol", { class: "steps" },
          h("li", { text: "Your domain must already use Cloudflare (dash.cloudflare.com > Add a domain)." }),
          h("li", {}, "Open ", h("a", { href: "https://one.dash.cloudflare.com", target: "_blank", rel: "noopener noreferrer", text: "one.dash.cloudflare.com" }), " > Networks > Tunnels > Create a tunnel (Cloudflared), name it \"home\"."),
          h("li", { text: "On \"Install connector\" pick Docker: copy the long text after --token (it starts with eyJ)." })),
        field("Tunnel token", t, "Kept in your server's secrets, never shown again."),
        field("Cloudflare API token (optional)", a, "Lets bip-home add the addresses for you. Permissions: Account / Cloudflare Tunnel / Edit and Zone / DNS / Edit. Not stored.")));
    };
    frame("How will your phones and TVs reach the server?", "You can add another way later, without reinstalling.",
      h("div", {}, choices("access", [
        { value: "lan", icon: "wifi", title: "Home Wi-Fi only", text: "Nothing to set up, no account anywhere.",
          bullets: ["Works only at home", "Needs recent apps (BipPlay 0.20.0+, BipPic 0.6.0+)", "BipPic: password sign-in, no passkeys or family invites"] },
        { value: "tailscale", icon: "shield", title: "Tailscale", tag: "recommended", text: "A private network between your own devices, at home and away. Free for families.",
          bullets: ["Works everywhere, nothing public", "Passkeys and family invites work", "Every phone/TV needs the Tailscale app, signed in to your account"] },
        { value: "domain", icon: "globe", title: "Your own domain", text: "Like photos.smithfamily.net, through a free Cloudflare Tunnel.",
          bullets: ["Works everywhere without an extra app; easiest to share", "You need a domain (about 10 EUR/year) on Cloudflare", "For BipPlay video, Tailscale is better (Cloudflare's free plan limits video)"] },
      ], W.access, (v) => { W.access = v; domainFields(); }), extra),
      () => {
        if (W.access !== "domain") return "";
        if (!/^([a-z0-9-]+\.){2,}[a-z]{2,}$/i.test(W.domain)) return "Use a full name with your domain, like photos.smithfamily.net";
        if (!/eyJ/.test(W.tunnel)) return "Paste the tunnel token (it starts with eyJ).";
        return "";
      });
    domainFields();
  }
  function stepReview() {
    const appsText = W.apps === "both" ? "BipPlay and BipPic" : APP_NAMES[W.apps];
    frame("Ready to install", "",
      h("div", {},
        h("div", { class: "card" }, h("table", {},
          h("tr", {}, h("th", { text: "Email" }), h("td", { text: W.email })),
          h("tr", {}, h("th", { text: "Time zone" }), h("td", { text: W.tz })),
          h("tr", {}, h("th", { text: "Apps" }), h("td", { text: appsText })),
          h("tr", {}, h("th", { text: "Access" }), h("td", { text: MODE_NAMES[W.access] + (W.access === "domain" ? " (" + W.domain + ")" : "") })))),
        h("p", { text: "The first install takes 5 to 20 minutes (it builds the apps on this computer). You can leave this page open, or close it and come back: it keeps going." }),
        W.access === "tailscale" ? msg("warn", "Halfway through, a \"Sign in to Tailscale\" button appears: tap it and sign in.") : null,
        W.apps !== "bipplay" && W.access !== "lan" ? msg("warn", "At the end, an \"Add my passkey\" button appears: it's how you'll sign in to BipPic.") : null),
      () => { install(); return true; }, "Install");
  }
  async function install() {
    try {
      const id = await startJob("setup", { email: W.email, tz: W.tz, apps: W.apps, access: W.access, domain: W.domain },
        W.access === "domain" ? { cf_tunnel_token: W.tunnel, cf_api_token: W.api } : {});
      W.tunnel = W.api = "";
      setupJob(id);
    } catch (e) {
      if (e.busyJob) return setupJob(e.busyJob);
      show(h("h1", { text: "Couldn't start" }), msg("bad", e.message), h("button", { class: "primary", text: "Back", onclick: () => { W.step = 4; render(); } }));
    }
  }
  function render() { steps[W.step](); }
  render();
}

function setupJob(id) {
  tabsEl.hidden = true;
  jobView(id, "Installing bip-home", {
    okText: "All set!", failText: "The installation stopped.",
    onDone: async (st, result) => {
      await loadFacts().catch(() => {});
      result.replaceChildren(...finalCards(st.emits),
        h("div", { class: "actions" }, h("a", { class: "btn primary", href: "#status", text: "Open my admin page", onclick: () => setTimeout(boot, 0) })),
        st.rc !== 0 ? h("div", { class: "actions" }, h("button", { text: "Try again", onclick: () => viewWizard() })) : null);
    },
  });
}

function finalCards(emits) {
  const cards = [];
  const pair = one(emits, "pair_link");
  if (pair) cards.push(pairCard(emits));
  const pq = one(emits, "bippic_qr") || FACTS.bippic_qr;
  if (pq && has(FACTS.apps, "bippic")) cards.push(bippicCard(pq, one(emits, "bippic_url") || FACTS.bippic_url));
  return cards;
}
function pairCard(emits) {
  return qrCard("Connect a phone or TV to BipPlay", one(emits, "pair_link"),
    h("p", { class: "center", text: "Phone: scan this with the camera (or BipPlay > Settings > Home server > Scan QR code), then tap Join." }),
    h("p", { class: "center" }, "TV: BipPlay > Settings > Home server: address ", h("b", { text: one(emits, "pair_url") }), " and code"),
    h("div", { class: "code", text: one(emits, "pair_code") }),
    h("p", { class: "hint center", text: "Works once, for " + (one(emits, "pair_minutes") || "a few") + " minutes. Make a new one for each device." }));
}
function bippicCard(qr, url) {
  const lan = /^bippic:/.test(qr);
  return qrCard("BipPic", qr,
    h("ol", { class: "steps" },
      h("li", {}, "Install BipPic (", h("a", { href: "https://github.com/bip-apps/BipPic/releases", target: "_blank", rel: "noopener noreferrer", text: "download" }), ")."),
      lan ? h("li", { text: "Scan this QR code with the phone's camera (or in BipPic: Join with an invite) and tap Connect." })
        : h("li", {}, "Open it and type ", h("b", { text: url || "" }), " in Server address (or tap Join with an invite and scan this code)."),
      lan ? h("li", { text: "Sign in with your email and the BipPic password (on this page: Settings tab > Show my BipPic password)." })
        : h("li", { text: "Choose \"Sign in with passkey\"." })));
}

// ---------------------------------------------------------------------------------------------
// Admin page
// ---------------------------------------------------------------------------------------------
const TABS = [["status", "Status"], ["invite", "Invite", "Invite someone"], ["connect", "Devices", "Connect a device"], ["backups", "Backups"],
  ["updates", "Updates"], ["access", "Access"], ["settings", "Settings"]];

function renderTabs(cur) {
  const hadFocus = tabsEl.contains(document.activeElement);
  tabsEl.hidden = false;
  const links = TABS.map(([k, t, spoken]) => h("a", { href: "#" + k, class: k === cur ? "on" : "", "aria-current": k === cur ? "page" : null, "aria-label": spoken || t, text: t }));
  tabsEl.replaceChildren(...links);
  // Replacing the links must not drop a keyboard user's focus back to the document.
  if (hadFocus) links.find((link) => link.getAttribute("aria-current") === "page")?.focus({ preventScroll: true });
}

async function route() {
  const tab = (location.hash || "#status").slice(1);
  const known = TABS.some(([k]) => k === tab);
  const t = known ? tab : "status";
  renderTabs(t);
  try {
    ({ status: tabStatus, invite: tabInvite, connect: tabConnect, backups: tabBackups, updates: tabUpdates,
      access: tabAccess, settings: tabSettings })[t]();
  } catch (e) { show(msg("bad", e.message)); }
}

// This is the last recorded archive attempt, not proof that every photo has a copy.
function archiveSummary(facts, now = Date.now() / 1000) {
  const raw = String(facts.last_backup ?? "");
  const t = Number(raw);
  const status = String(facts.last_backup_status ?? "").trim();
  if (raw === "0") return { kind: "warn", title: "No archive yet", detail: "Create a server archive in Backups." };
  if (!/^\d+$/.test(raw) || !Number.isSafeInteger(t) || t <= 0 || t > now)
    return { kind: "warn", title: "Archive status unknown", detail: "The last-attempt time is missing or invalid." };
  if (status === "running") return { kind: "warn", title: "Archive result pending", detail: "Attempt started " + ago(t) + ". It may be in progress or interrupted." };
  if (status.startsWith("failed parts:"))
    return { kind: "bad", title: "Archive incomplete", detail: "Last attempt reported " + status + " · " + ago(t) + "." };
  if (status !== "ok")
    return { kind: "warn", title: "Archive result unknown", detail: "Last recorded attempt: " + ago(t) + "." };
  if (now - t >= 48 * 3600)
    return { kind: "warn", title: "Archive is overdue", detail: "Last recorded OK result: " + ago(t) + "." };
  return { kind: "neutral", title: "Archive reported OK", detail: "Last recorded attempt: " + ago(t) + ". Not a restore test." };
}

function healthSummary(st) {
  const log = String(st.log || "");
  if (st.rc !== 0 || /^\s*\[x\]/m.test(log))
    return { kind: "warn", text: "Some checks need attention. Review the results below." };
  if (/^\s*\[!\]/m.test(log))
    return { kind: "warn", text: "Checks completed with warnings. Review the results below." };
  if (!/^\s*\[ok\]/m.test(log))
    return { kind: "warn", text: "No health check results were reported." };
  return { kind: "ok", text: "No issues reported by these checks. This is not a backup or restore verification." };
}

function archiveCard(facts, withLink = true) {
  const state = archiveSummary(facts);
  return h("section", { class: "card archive-summary " + (state.kind === "neutral" ? "" : state.kind), "aria-label": "Server archive" },
    h("div", { class: "row" }, icon("box"), h("h2", { text: state.title })),
    h("p", { class: "muted", text: state.detail }),
    h("p", { class: "hint", text: "Settings and databases only. Photo originals need a separate copy." }),
    withLink ? h("a", { class: "btn", href: "#backups", text: "Manage backups" }) : null);
}

function tabStatus() {
  const summary = h("div");
  const checks = h("div", { "aria-live": "polite" });
  const svc = h("pre", { class: "log" });
  const again = h("button", { type: "button", class: "primary", text: "Check again", onclick: () => doCheck() });

  function renderSummary() {
    const apps = (FACTS.apps || "").split(" ").filter(Boolean);
    const access = (FACTS.access || "").split(" ").filter(Boolean).map((a) => MODE_NAMES[a] || a).join(", ") || "Not configured";
    const appCards = apps.map((a) => h("div", { class: "service-tile " + (a === "bippic" ? "pic" : a === "bipplay" ? "play" : "") },
      h("div", { class: "row" }, icon(a === "bippic" ? "photo" : a === "bipplay" ? "play" : "box"), h("b", { text: APP_NAMES[a] || a })),
      h("p", { class: "muted small", text: "Configured · see health checks for service status" })));
    const addr = (FACTS.address_all || []).map((l) => { const [app, mode, url] = l.split(" "); return h("tr", {}, h("td", { text: APP_NAMES[app] || app }), h("td", { text: MODE_NAMES[mode] || mode }), h("td", { class: "mono", text: url })); });
    summary.replaceChildren(
      h("h2", { text: "Your apps" }),
      appCards.length ? h("div", { class: "service-grid" }, appCards) : msg("warn", "No apps are configured."),
      h("div", { class: "actions" },
        h("a", { class: "btn", href: "#connect", text: "Connect a device" }),
        h("a", { class: "btn", href: "#invite", text: "Invite someone" })),
      h("h2", { text: "Server overview" }),
      h("div", { class: "grid" },
        h("div", { class: "stat" }, h("span", { text: "Access" }), h("b", { text: access })),
        h("div", { class: "stat" }, h("span", { text: "Free disk" }), h("b", { text: (FACTS.disk_gb || "?") + " GB" })),
        h("div", { class: "stat" }, h("span", { text: "Memory" }), h("b", { text: (FACTS.mem_gb || "?") + " GB" })),
        h("div", { class: "stat" }, h("span", { text: "bip-home" }), h("b", { text: FACTS.version || "?" }))),
      archiveCard(FACTS),
      ...(addr.length ? [h("details", { class: "card" }, h("summary", { text: "Server addresses" }), h("table", {}, addr))] : []));
  }
  async function doCheck() {
    if (again.disabled) return;
    again.disabled = true;
    checks.replaceChildren(h("div", { class: "card" }, busyLine("Checking everything (bip doctor)...")));
    let factsError = null;
    try { await loadFacts(); renderSummary(); }
    catch (e) { factsError = msg("warn", "Couldn't refresh server overview. Values above are from the previous snapshot."); }
    try {
      const st = await runQuick("doctor");
      const result = healthSummary(st);
      checks.replaceChildren(...[factsError, msg(result.kind, result.text), checksView(st.log)].filter(Boolean));
    } catch (e) { checks.replaceChildren(...[factsError, msg("bad", e.message)].filter(Boolean)); }
    finally { again.disabled = false; }
  }
  renderSummary();
  show(h("h1", { text: "Your home server" }),
    h("p", { class: "muted", text: "Manage your family's apps, devices and backups." }),
    summary, h("h2", { text: "Health checks" }), checks, h("div", { class: "actions" }, again),
    h("details", { ontoggle: async (ev) => { if (ev.target.open && !svc.textContent) { svc.textContent = "..."; try { svc.textContent = (await runQuick("status")).log; } catch (e) { svc.textContent = e.message; } } } },
      h("summary", { text: "Running services (bip status)" }), svc));
  doCheck();
}

function tabInvite() {
  const apps = (FACTS.apps || "").split(" ").filter(Boolean);
  // "circle": one QR code for photos and videos (both apps, BipPic's family features on).
  const circleOk = FACTS.circle === "1";
  const S = { app: circleOk ? "circle" : (apps[0] || "bipplay"), kind: "adult", name: "", age: "", mode: "", pin: "" };
  const modeBox = h("div");
  const appBox = h("div");
  const kidBox = h("div");
  const out = h("div");
  const name = h("input", { type: "text", maxlength: "40", autocomplete: "off", required: true });
  const age = h("input", { type: "number", min: "3", max: "17", inputmode: "numeric" });
  const pin = h("input", { type: "password", inputmode: "numeric", autocomplete: "off", maxlength: "12" });
  const modes = (FACTS.access || "").split(" ").filter(Boolean);
  const modeSel = h("select", {}, h("option", { value: "", text: "The best one I have" }), modes.map((m) => h("option", { value: m, text: MODE_NAMES[m] })));
  const renderKid = () => {
    kidBox.replaceChildren(
      S.kind === "kid" && S.app !== "bippic" ? field("Age (optional)", age, "3 to 17: turns on \"BipPlay picks\" for that age.") : null,
      S.app === "bipplay" ? field("BipPlay parent PIN (only if you set one)", pin) : null);
    // A circle invite uses the addresses the two servers are set up with.
    modeBox.replaceChildren(modes.length > 1 && S.app !== "circle" ? field("How their phone reaches the server", modeSel) : null);
  };
  if (apps.length > 1) appBox.append(choices("iapp", [
    circleOk ? { value: "circle", icon: "both", title: "Photos and videos", tag: "one QR code", text: "Their BipPic account and their BipPlay profile, with one invite." } : null,
    { value: "bipplay", icon: "play", title: "BipPlay", text: "Their own profile (kids rules for a kid)." },
    { value: "bippic", icon: "photo", title: "BipPic", text: "Their own account: their photos, and what the family shares with them." },
  ].filter(Boolean), S.app, (v) => { S.app = v; renderKid(); }));
  const form = h("form", {}, appBox,
    choices("kind", [
      { value: "adult", icon: "user", title: "An adult" },
      { value: "kid", icon: "kid", title: "A kid" },
    ], S.kind, (v) => { S.kind = v; renderKid(); }),
    field("First name", name), kidBox, modeBox,
    h("div", { class: "actions" }, h("button", { class: "primary", type: "submit", text: "Make the invite" })));
  form.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    if (S.app !== "bipplay" && !FACTS.passkey_mode) return out.replaceChildren(msg("bad", "BipPic family invites need Tailscale or your own domain (see Access)."));
    out.replaceChildren(h("div", { class: "card" }, busyLine("Making the invite...")));
    try {
      const st = await runQuick("invite", { app: S.app, kind: S.kind, name: name.value.trim(), age: S.kind === "kid" && S.app !== "bippic" ? age.value : "",
        mode: S.app === "circle" ? "" : modeSel.value },
        pin.value ? { pin: pin.value } : {});
      pin.value = "";
      if (st.rc !== 0) return out.replaceChildren(msg("bad", errorLines(st.log) || "It didn't work."));
      const e = st.emits;
      const isCircle = one(e, "invite_app") === "circle";
      const isPic = isCircle || one(e, "invite_app") === "bippic";
      out.replaceChildren(qrCard((isCircle ? "Photos and videos invite for " : "Invite for ") + one(e, "invite_name"), one(e, "invite_qr"),
        one(e, "invite_problem") ? msg("warn", one(e, "invite_problem")) : null,
        h("p", { class: "center" }, "Code ", h("b", { text: one(e, "invite_code") }), " · works once, expires in " + (one(e, "invite_valid") || "a few days")
          + (isCircle ? " (videos: 7 days)" : "")),
        h("ol", { class: "steps" },
          isPic ? h("li", { text: isCircle ? "On the new phone, scan this with the camera: the page offers BipPic (photos) and BipPlay (videos)."
            : "On the new phone, scan this with the camera: the page offers BipPic." })
            : h("li", { text: "On the new phone, install BipPlay (github.com/bip-apps/BipPlay/releases)." }),
          h("li", { text: isPic ? "In BipPic: tap Join with an invite, and scan this code." : "In BipPlay: Settings > Home server > Join a circle > Scan QR code, and scan this code." }),
          isPic ? h("li", { text: "They create their account and passkey; if asked, approve them in BipPic > Family." }) : null,
          isCircle ? h("li", { text: "Then BipPic offers \"Also join videos in BipPlay\" (or step 2 on the page)." }) : null,
          h("li", { text: one(e, "invite_reach") })),
        one(e, "invite_link") && one(e, "invite_link") !== one(e, "invite_qr") ? h("p", { class: "hint", text: "App link: " + one(e, "invite_link") }) : null));
      out.scrollIntoView({ behavior: "smooth" });
    } catch (err) { out.replaceChildren(msg("bad", err.message)); }
  });
  show(h("h1", { text: "Invite someone" }),
    h("p", { class: "muted", text: "A one-time QR code for a new person in your circle: they get their own profile or account. (Your own phone or TV? Use Connect a device.)" }),
    h("div", { class: "card" }, form), out);
  renderKid();
}

function tabConnect() {
  const out = h("div");
  const modes = (FACTS.access || "").split(" ").filter(Boolean);
  const modeSel = h("select", {}, h("option", { value: "", text: "The best one I have" }), modes.map((m) => h("option", { value: m, text: MODE_NAMES[m] })));
  const parts = [h("h1", { text: "Connect a device" }),
    h("p", { class: "muted", text: "Your own phones and TVs, with full access (the household's key). For another person, use Invite someone." })];
  if (has(FACTS.apps, "bipplay")) {
    const btn = h("button", { class: "primary wide", type: "button", text: "Make a BipPlay code" });
    btn.addEventListener("click", async () => {
      out.replaceChildren(h("div", { class: "card" }, busyLine("Making a code...")));
      try {
        const st = await runQuick("pair", { mode: modeSel.value });
        if (st.rc !== 0 || !one(st.emits, "pair_link")) return out.replaceChildren(msg("bad", errorLines(st.log) || "It didn't work."));
        out.replaceChildren(pairCard(st.emits));
      } catch (e) { out.replaceChildren(msg("bad", e.message)); }
    });
    parts.push(h("div", { class: "card" }, h("h2", {}, icon("play"), " BipPlay"), modes.length > 1 ? field("Through", modeSel) : null, h("div", { class: "actions" }, btn)));
  }
  parts.push(out);
  if (has(FACTS.apps, "bippic") && FACTS.bippic_qr) parts.push(bippicCard(FACTS.bippic_qr, FACTS.bippic_url));
  if (has(FACTS.apps, "bippic") && FACTS.passkey_mode) {
    const pk = h("div");
    const b = h("button", { type: "button", text: "New passkey link (BipPic sign-in)" });
    b.addEventListener("click", async () => {
      pk.replaceChildren(busyLine("Asking Pocket ID..."));
      try {
        const st = await runQuick("passkey");
        const l = one(st.emits, "passkey_link");
        pk.replaceChildren(l ? passkeyCard(l) : msg("bad", errorLines(st.log) || "No link."));
      } catch (e) { pk.replaceChildren(msg("bad", e.message)); }
    });
    parts.push(h("div", { class: "card" }, h("h2", {}, icon("key"), " Your passkey"), h("p", { class: "muted", text: "New phone or lost passkey? Add one with a new link." }), h("div", { class: "actions" }, b), pk));
  }
  show(...parts);
}

function longJob(action, args, secrets, title, opts) {
  startJob(action, args, secrets)
    .then((id) => jobView(id, title, Object.assign({ onDone: async (st, result) => {
      await loadFacts().catch(() => {});
      result.append(h("div", { class: "actions" }, h("a", { class: "btn primary", href: "#" + (opts && opts.back || "status"), text: "Back", onclick: () => setTimeout(route, 0) })));
    } }, opts || {})))
    .catch((e) => {
      if (e.busyJob) return jobView(e.busyJob, "Still busy...", {});
      show(msg("bad", e.message));
    });
}

async function tabBackups() {
  const list = h("div", { class: "card" }, busyLine("Reading the backups..."));
  const archive = h("div", { "aria-live": "polite" }, busyLine("Refreshing archive status..."));
  const refreshArchive = h("button", { type: "button", text: "Refresh archive status" });
  async function readArchive() {
    refreshArchive.disabled = true;
    archive.replaceChildren(busyLine("Refreshing archive status..."));
    try {
      // Read the current snapshot without changing a different tab's global form data.
      const r = await api("/api/facts");
      const facts = Object.fromEntries(Object.entries(r.emits || {}).map(([k, v]) => [k, v[v.length - 1]]));
      archive.replaceChildren(archiveCard(facts, false), h("p", { class: "hint", text: "Refreshed at " + new Date().toLocaleTimeString() }));
    } catch (e) {
      archive.replaceChildren(msg("warn", "Could not refresh archive status. The current result is unknown."));
    } finally { refreshArchive.disabled = false; }
  }
  refreshArchive.addEventListener("click", readArchive);
  const dir = h("input", { type: "text", value: FACTS.backup_dir || "", spellcheck: "false" });
  const dirForm = h("form", {}, field("Folder", dir, "Best: another disk, like /mnt/backup-disk/bip. Allowed under /mnt, /media, /srv, /home, /data, /backup or the bip-home folder."),
    h("div", { class: "actions" }, h("button", { type: "submit", text: "Use this folder" })));
  dirForm.addEventListener("submit", (ev) => { ev.preventDefault(); longJob("backup_dir", { dir: dir.value.trim() }, {}, "Backup folder", { back: "backups" }); });
  show(h("h1", { text: "Backups" }),
    archive, h("div", { class: "actions" }, refreshArchive),
    h("p", { class: "muted", text: "Every night at 3:30: settings, secrets, and the databases (not the photos themselves: copy the photos folder to another disk too, or back up at a friend's, below)." }),
    h("div", { class: "actions" }, h("button", { class: "primary", type: "button", text: "Back up now", onclick: () => longJob("backup", {}, {}, "Backup", { back: "backups", okText: "Archive job completed. Review the recorded status in Backups." }) })),
    h("h2", { text: "Saved backups" }), list,
    h("h2", { text: "Where backups go" }), h("div", { class: "card" }, dirForm),
    h("p", { class: "hint", text: "Restoring is done on the server, by hand: see docs/restore.md in bip-home." }),
    buddySection());
  readArchive();
  try {
    const r = await api("/api/backups");
    const rows = (r.emits.backup || []).map((l) => { const [t, s, ...n] = l.split(" "); return h("tr", {}, h("td", { class: "mono", text: n.join(" ") }), h("td", { text: size(s) }), h("td", { text: ago(t) })); });
    list.replaceChildren(rows.length ? h("table", {}, h("tr", {}, h("th", { text: "File" }), h("th", { text: "Size" }), h("th", { text: "Made" })), rows) : h("p", { class: "muted", text: "No backup yet." }));
  } catch (e) { list.replaceChildren(msg("bad", e.message)); }
}

// ---------------------------------------------------------------------------------------------
// Back up at a friend's (docs/buddy.md): an encrypted copy of the photos and backups on a friend's
// Bip box, and theirs on this one. The friend's box only ever holds data it can't read.
// ---------------------------------------------------------------------------------------------
// A status report is evidence of an attempt, not a restore test or a guarantee of all photo originals.
function buddyCopySummary(lastOk, lastTry, lastError, lastCheck, checkOk, now = Date.now() / 1000) {
  const timestamp = (raw) => /^\d+$/.test(String(raw ?? "")) && Number.isSafeInteger(Number(raw)) &&
    Number(raw) > 0 && Number(raw) <= now ? Number(raw) : null;
  const copy = timestamp(lastOk), attempt = timestamp(lastTry), check = timestamp(lastCheck);
  const copyText = copy ? ago(copy) : String(lastOk) === "0" ? "No completed copy" : "Unknown";
  let checkText = "Not checked yet";
  if (String(lastCheck) !== "0" && !check) checkText = "Check status unknown";
  else if (check && checkOk === "0") checkText = "Problem reported · " + ago(check);
  else if (check && checkOk === "1") checkText = "OK reported · " + ago(check);
  else if (check) checkText = "Check result unknown";
  const failed = Boolean(lastError) || (checkOk === "0" && check !== null);
  const pending = !copy || !check || checkOk !== "1" || Boolean(attempt && copy && attempt > copy) ||
    Boolean(copy && check && check < copy) || Boolean(copy && now - copy >= 2 * 86400) ||
    Boolean(check && now - check >= 15 * 86400);
  return { kind: failed ? "bad" : pending ? "warn" : "neutral", copyText, checkText,
    attemptText: attempt ? ago(attempt) : "Not recorded",
    note: lastError ? "Latest copy attempt reported a problem." :
      copy && check && check < copy ? "A newer copy has not been checked yet." :
      "A reported check is not a full restore test." };
}

function gbText(bytes) { return (Number(bytes) / 1e9).toFixed(Number(bytes) >= 1e10 ? 0 : 1) + " GB"; }

// The printable recovery kit: only after this page's password is typed again; downloaded, never kept.
function kitForm(id) {
  const pw = h("input", { type: "password", autocomplete: "current-password" });
  const out = h("div");
  const f = h("form", {}, h("p", { class: "muted", text: "A page with the passwords of your copy and the steps to restore it. Print it and keep it with your important papers: without it, nobody can open your copy if this box is lost." }),
    field("This page's password", pw), h("div", { class: "actions" }, h("button", { type: "submit", text: "Download my recovery kit" })), out);
  f.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    out.replaceChildren(busyLine("Checking..."));
    try {
      const r = await api("/api/reveal", { what: "buddy_kit", id, password: pw.value });
      pw.value = "";
      const url = URL.createObjectURL(new Blob([r.html], { type: "text/html" }));
      const a = h("a", { class: "btn primary", href: url, download: r.name, text: "Save the file" });
      out.replaceChildren(msg("ok", "Open the saved file and print it. Then delete the file (it holds your passwords)."), h("div", { class: "actions" }, a));
      a.click();
      setTimeout(() => { URL.revokeObjectURL(url); out.replaceChildren(); }, 60000);
    } catch (e) { out.replaceChildren(msg("bad", e.message)); }
  });
  return f;
}

function buddySection() {
  const wrap = h("div");
  const mine = h("div", {}, h("div", { class: "card" }, busyLine("Reading...")));
  const theirs = h("div");
  // Join: paste the code your friend's box made (the phone's camera reads its QR code as text).
  const code = h("textarea", { rows: "4", autocomplete: "off", autocapitalize: "off", spellcheck: "false", placeholder: "bipbuddy1...." });
  const jname = h("input", { type: "text", maxlength: "40", autocomplete: "off", placeholder: "Alex" });
  const join = h("form", {},
    h("ol", { class: "steps" },
      h("li", { text: "Your friend (with a Bip box too) makes a code on their admin page: Backups > Keep a copy for a friend." }),
      h("li", { text: "With Tailscale, they also share their box with you in Tailscale, and you accept it (docs/buddy.md)." }),
      h("li", { text: "Paste their code here (scan their QR code with your phone's camera, copy the text). Then print your recovery kit." })),
    field("The code", code, "It starts with bipbuddy1. It is a key to space on their box: keep it private."),
    field("Your friend's name (optional)", jname, "As this page will show it: \"At Alex's\"."),
    h("div", { class: "actions" }, h("button", { class: "primary", type: "submit", text: "Back up at this friend's" })));
  join.addEventListener("submit", (ev) => {
    ev.preventDefault();
    const c = code.value.trim();
    code.value = "";
    longJob("buddy_join", { name: jname.value.trim() }, { code: c }, "Back up at a friend's",
      { back: "backups", okText: "Done. Now download and print your recovery kit (Backups)." });
  });
  // Invite: keep a copy for a friend.
  const modes = (FACTS.access || "").split(" ").filter(Boolean);
  const S = { mode: modes.includes("tailscale") ? "tailscale" : modes.includes("domain") ? "domain" : "lan" };
  const iname = h("input", { type: "text", maxlength: "40", autocomplete: "off", required: true });
  const me = h("input", { type: "text", maxlength: "40", autocomplete: "off", required: true, value: (FACTS.email || "").split("@")[0] });
  const quota = h("input", { type: "number", min: "1", max: "100000", value: "200", inputmode: "numeric" });
  const iout = h("div");
  const invite = h("form", {},
    field("Your friend's name", iname),
    field("Your name, as they will see it", me),
    field("Space you give them, in GB", quota, "Agree on it together. Their photos + a few versions; it fills up slowly. Free disk here: " + (FACTS.disk_gb || "?") + " GB."),
    h("label", { text: "How their box reaches yours" }),
    choices("bmode", [
      modes.includes("tailscale") ? { value: "tailscale", icon: "shield", title: "Tailscale", tag: "recommended", text: "You share this box with them in Tailscale (they only reach the copy's door; the apps still need their own sign-in)." } : null,
      modes.includes("domain") ? { value: "domain", icon: "globe", title: "Your own domain", text: "backup.<your domain>, through your Cloudflare Tunnel; only their login opens their folder." } : null,
      { value: "lan", icon: "wifi", title: "Home network", text: "Both boxes in the same house (for a test, or two households under one roof)." },
    ].filter(Boolean), S.mode, (v) => { S.mode = v; }),
    h("div", { class: "actions" }, h("button", { class: "primary", type: "submit", text: "Make a code for them" })), iout);
  invite.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    iout.replaceChildren(h("div", { class: "card" }, busyLine("Preparing their space (the first time it downloads a small program)...")));
    try {
      const st = await runQuick("buddy_invite", { name: iname.value.trim(), from: me.value.trim(), quota: quota.value, mode: S.mode });
      if (st.rc !== 0) return iout.replaceChildren(msg("bad", errorLines(st.log) || "It didn't work."));
      const c = one(st.emits, "buddy_code");
      iout.replaceChildren(qrCard("Code for " + one(st.emits, "buddy_for"), c,
        h("ol", { class: "steps" },
          one(st.emits, "buddy_mode") === "tailscale" ? h("li", { text: "In Tailscale (login.tailscale.com > Machines > this box > ... > Share), share this box with them; they accept with their own Tailscale account." }) : null,
          h("li", { text: "Send them this code privately (it works once, for 7 days)." }),
          h("li", { text: "On their admin page: Backups > Back up at a friend's > paste the code. (Or on their box: sudo bip buddy join <code>)" })),
        msg("ok", "You will only hold encrypted data: you can't open their photos, and nothing can be deleted through the network.")));
      loadBuddies();
    } catch (e) { iout.replaceChildren(msg("bad", e.message)); }
  });

  async function loadBuddies() {
    try {
      const r = await api("/api/buddy");
      const warns = {};
      for (const l of r.emits.buddy_warn || []) { const i = l.indexOf("|"); (warns[l.slice(0, i)] ||= []).push(l.slice(i + 1)); }
      const cards = (r.emits.buddy_to || []).map((l) => {
        const [id, label, mode, lastOk, lastTry, lastError, sizeB, quotaGb, lastCheck, checkOk] = l.split("|");
        const w = warns[id] || [];
        const state = buddyCopySummary(lastOk, lastTry, lastError, lastCheck, checkOk);
        const pct = Number(quotaGb) ? Math.round(Number(sizeB) / (Number(quotaGb) * 1e7)) : 0;
        return h("div", { class: "card " + (state.kind === "bad" ? "bad" : w.length || state.kind === "warn" ? "warn" : "") },
          h("div", { class: "row" }, icon(MODE_ICONS[mode] || "shield"), h("b", { text: "At " + label + "'s" }), h("span", { class: "muted small", text: "encrypted" })),
          h("div", { class: "grid" },
            h("div", { class: "stat" }, h("span", { text: "Last completed copy" }), h("b", { text: state.copyText })),
            h("div", { class: "stat" }, h("span", { text: "Latest attempt" }), h("b", { text: state.attemptText })),
            h("div", { class: "stat" }, h("span", { text: "Space used" }), h("b", { text: gbText(sizeB) + " of " + quotaGb + " GB (" + pct + "%)" })),
            h("div", { class: "stat" }, h("span", { text: "Last integrity check" }), h("b", { text: state.checkText }))),
          h("p", { class: "hint", text: state.note }),
          w.map((t) => h("div", { class: "check warn" }, icon("warn"), h("div", { text: t }))),
          h("details", {}, h("summary", { text: "Recovery kit" }), kitForm(id)));
      });
      // The existing jobs operate on every configured destination, not an individual card.
      mine.replaceChildren(...(cards.length ? [h("div", { class: "actions" },
        h("button", { type: "button", text: "Copy to all friends now", onclick: () => longJob("buddy_backup", {}, {}, "Copy to all friends", { back: "backups", okText: "Copy job completed. Review each destination's status." }) }),
        h("button", { type: "button", text: "Check all friend copies", onclick: () => longJob("buddy_check", {}, {}, "Check all friend copies", { back: "backups", okText: "Check job completed. Review each destination's result." }) }))] : []), ...cards, h("details", { open: !cards.length }, h("summary", { text: cards.length ? "Back up at another friend's" : "Set it up" }), h("div", { class: "card" }, join)));
      const hosted = (r.emits.buddy_host || []).map((l) => {
        const [user, label, , used, quotaGb, last, paired, cleanupUntil] = l.split("|");
        const open = Number(cleanupUntil) > Date.now() / 1000;
        const b = h("button", { type: "button", text: "Allow a clean-up (48 h)" });
        b.addEventListener("click", () => {
          if (!confirm("Let " + label + "'s box remove old versions of its copy for 48 hours? Only do it when " + label + " asked you. Afterwards it is add-only again by itself.")) return;
          longJob("buddy_allow_cleanup", { user, hours: "48" }, {}, "Clean-up for " + label, { back: "backups" });
        });
        return h("div", { class: "card" },
          h("div", { class: "row" }, icon("heart"), h("b", { text: label }), h("span", { class: "muted small", text: paired === "1" ? (open ? "clean-up allowed" : "add-only") : "waiting for them to join" })),
          h("p", { class: "muted", text: gbText(used) + " of " + quotaGb + " GB used · last copy " + ago(last) + " · encrypted: you can't open it" }),
          paired === "1" && !open ? h("div", { class: "actions" }, b) : null);
      });
      theirs.replaceChildren(...hosted);
    } catch (e) { mine.replaceChildren(msg("bad", e.message)); }
  }
  loadBuddies();
  wrap.append(
    h("h2", { text: "Back up at a friend's" }),
    h("p", { class: "muted", text: "A friend's Bip box can hold an encrypted copy of your photos and server archives. Check the last copy and verification results below. No subscription. They can't open your copy." }),
    mine,
    h("h2", { text: "Keep a copy for a friend" }), theirs,
    h("details", {}, h("summary", { text: "Make a code for a friend" }), h("div", { class: "card" }, invite)));
  return wrap;
}

// Local cache inventory is not a list of installed devices and does not authenticate APKs.
const APP_CACHE_PRODUCTS = [
  ["bippic-phone", "BipPic · phone", "bippic"],
  ["bippic-tv", "BipPic · TV", "bippic"],
  ["bipplay-phone", "BipPlay · phone", "bipplay"],
  ["bipplay-tv", "BipPlay · TV", "bipplay"],
];
function appCacheSummary(apps, rows) {
  const allowed = new Set(APP_CACHE_PRODUCTS.map(([key]) => key));
  const map = new Map();
  for (const raw of rows || []) {
    try {
      const item = JSON.parse(raw);
      if (!item || !allowed.has(item.key)) continue;
      // Two reports for one destination are ambiguous.
      map.set(item.key, map.has(item.key) ? { state: "unknown" } : item);
    } catch (_) { /* Missing or malformed evidence stays unknown. */ }
  }
  const labels = {
    missing: ["warn", "No cached update", "Neither APK nor version metadata was found."],
    apk_only: ["warn", "APK without version metadata", "The app may not be offered an update until metadata is supplied."],
    metadata_only: ["warn", "Metadata without APK", "No installable file was found."],
    invalid: ["warn", "Cache needs attention", "A file or its version metadata could not be read or validated."],
    unknown: ["warn", "Cache status unknown", "The server did not report usable cache evidence."],
    not_reported: ["neutral", "Not reported", "No BipPic TV cache inventory is implemented here."],
  };
  return APP_CACHE_PRODUCTS.filter(([, , app]) => has(apps, app)).map(([key, label]) => {
    const item = map.get(key);
    if (key === "bippic-tv") return { key, label, kind: "neutral", title: labels.not_reported[1], detail: labels.not_reported[2] };
    if (item?.state === "cached" && typeof item.version === "string" && /^[A-Za-z0-9][A-Za-z0-9._+\-]{0,79}$/.test(item.version) &&
        Number.isSafeInteger(item.build) && item.build > 0 && Number.isSafeInteger(item.sizeBytes) && item.sizeBytes > 0) {
      return { key, label, kind: "neutral", title: "APK and metadata present", detail: item.version + " · build " + item.build + " · " + size(item.sizeBytes) };
    }
    const [kind, title, detail] = Object.hasOwn(labels, item?.state) && item.state !== "not_reported" ? labels[item.state] : labels.unknown;
    return { key, label, kind, title, detail };
  });
}

function tabUpdates() {
  const out = h("div");
  const cache = h("div", { "aria-live": "polite" });
  const refreshCache = h("button", { type: "button", text: "Refresh app cache status" });
  async function readCache() {
    refreshCache.disabled = true;
    cache.replaceChildren(busyLine("Reading local app caches..."));
    try {
      const r = await api("/api/facts");
      const apps = one(r.emits || {}, "apps");
      const rows = appCacheSummary(apps, r.emits?.app_cache || []);
      cache.replaceChildren(...(rows.length ? rows.map((row) => h("section", { class: "card " + (row.kind === "warn" ? "warn" : "") },
        h("div", { class: "row" }, icon(row.key.startsWith("bippic") ? "photo" : "play"), h("b", { text: row.label })),
        h("p", { text: row.title }), h("p", { class: "hint", text: row.detail }))) : [msg("warn", "No configured app cache was reported.")]));
    } catch (_) {
      cache.replaceChildren(msg("warn", "Could not read app caches. Their status is unknown."));
    } finally { refreshCache.disabled = false; }
  }
  refreshCache.addEventListener("click", readCache);
  const check = h("button", { type: "button", text: "Check server updates" });
  check.addEventListener("click", async () => {
    out.replaceChildren(h("div", { class: "card" }, busyLine("Asking GitHub...")));
    try {
      const st = await runQuick("update_check");
      if (st.rc !== 0) { out.replaceChildren(msg("warn", "The server update check did not finish successfully. Review the server logs.")); return; }
      const lines = st.log.split("\n").filter((l) => /^\s{2}\S.*:\s/.test(l) && !/Dry run|Plan:/.test(l));
      out.replaceChildren(h("div", { class: "card" }, h("table", {}, lines.map((l) => {
        const i = l.indexOf(":"); const v = l.slice(i + 1).trim();
        return h("tr", {}, h("th", { text: l.slice(0, i).trim() }), h("td", { text: v.startsWith("same") ? "up to date" + v.slice(4) : v.startsWith("new") ? "update available" : v }));
      }))));
    } catch (e) { out.replaceChildren(msg("bad", e.message)); }
  });
  const go = h("button", { class: "primary", type: "button", text: "Update server now" });
  go.addEventListener("click", () => {
    if (!confirm("Update the server now? A completed archive is required before changing server software. Health checks and rollback will be attempted if needed, but recovery can require a restore. The apps may be unavailable for a few minutes.")) return;
    longJob("update", {}, {}, "Updating server", { back: "updates", okText: "Server update job completed. Review its results.", failText: "Server update needs attention. Review the results." });
  });
  // Automatic updates (on by default): Sundays at 4:00, after the backup, with the same safety steps.
  const autoOn = (FACTS.auto_update || "weekly") === "weekly";
  const st = FACTS.last_update_status || "";
  const lastLine = FACTS.last_update && FACTS.last_update !== "0"
    ? "Last update: " + ago(FACTS.last_update) + (st === "ok" ? ", everything healthy." : st ? " (" + st + ")." : ".")
    : "No update has run yet.";
  const toggle = h("button", { type: "button", text: autoOn ? "Turn automatic updates off" : "Turn automatic updates on" });
  toggle.addEventListener("click", async () => {
    toggle.disabled = true;
    try {
      const result = await runQuick("auto_updates", { on: autoOn ? "off" : "on" });
      if (result.rc !== 0) throw new Error("Could not change the automatic update schedule.");
      await loadFacts().catch(() => {});
      tabUpdates();
    } catch (e) { toggle.disabled = false; out.replaceChildren(msg("bad", e.message)); }
  });
  const autoCard = h("div", { class: "card" },
    h("p", {}, h("b", { text: autoOn ? "Automatic updates: on" : "Automatic updates: off" })),
    h("p", { class: "hint", text: autoOn
      ? "The server checks for updates Sunday at 4:00. A failed archive stops further component updates; rollback is attempted where supported."
      : "Automatic server updates are off. You can update the server manually below." }),
    h("p", { class: "hint", text: lastLine }),
    h("div", { class: "actions" }, toggle));
  show(h("h1", { text: "Updates" }),
    h("h2", { text: "Phone and TV app cache" }),
    h("p", { class: "muted", text: "These are files cached on this server, not installed device versions, verified signatures, or an available newer release." }),
    cache, h("div", { class: "actions" }, refreshCache),
    h("h2", { text: "Server software" }), autoCard,
    h("div", { class: "card" }, h("ol", { class: "steps" },
      h("li", { text: "A completed server archive first (settings and databases, not photo originals)." }),
      h("li", { text: "bip-home itself, then Immich (same major version only), BipPic, BipPlay." }),
      h("li", { text: "Health checks and rollback where supported. A restore may still be necessary." })),
      h("p", { class: "hint", text: "This page may sign you out while it updates itself: sign in again, the progress is still there." })),
    h("div", { class: "actions" }, check, go), out);
  readCache();
}

function tabAccess() {
  const on = (FACTS.access || "").split(" ").filter(Boolean);
  const list = h("div", { class: "card" }, busyLine("Reading..."));
  const cards = [];
  for (const m of on) {
    const b = h("button", { class: "danger", type: "button", text: "Remove" });
    b.addEventListener("click", () => {
      if (on.length === 1 && !confirm("This is your only access: phones and TVs won't reach the server until you add another. Continue?")) return;
      if (!confirm("Remove " + MODE_NAMES[m] + "? Phones and TVs that use it will stop working until they are connected another way.")) return;
      longJob("access_remove", { mode: m }, {}, "Removing " + MODE_NAMES[m], { back: "access" });
    });
    cards.push(h("div", { class: "card" }, h("div", { class: "row" }, icon(MODE_ICONS[m]), h("b", { text: MODE_NAMES[m] }), h("span", { class: "muted small", text: "on" })), h("div", { class: "actions" }, b)));
  }
  const add = [];
  if (!on.includes("tailscale")) {
    add.push(h("div", { class: "card" }, h("div", { class: "row" }, icon("shield"), h("b", { text: "Tailscale" }), h("span", { class: "muted small", text: "recommended" })),
      h("p", { class: "muted", text: "At home and away, private; passkeys and family invites work. A \"Sign in to Tailscale\" button will appear." }),
      h("div", { class: "actions" }, h("button", { class: "primary", type: "button", text: "Add Tailscale", onclick: () => longJob("access_add", { mode: "tailscale" }, {}, "Adding Tailscale", { back: "access" }) }))));
  }
  if (!on.includes("lan")) {
    add.push(h("div", { class: "card" }, h("div", { class: "row" }, icon("wifi"), h("b", { text: "Home Wi-Fi" })),
      h("p", { class: "muted", text: "At home only, nothing to set up (needs BipPlay 0.20.0+ / BipPic 0.6.0+)." }),
      h("div", { class: "actions" }, h("button", { class: "primary", type: "button", text: "Add Home Wi-Fi", onclick: () => longJob("access_add", { mode: "lan" }, {}, "Adding Home Wi-Fi", { back: "access" }) }))));
  }
  if (!on.includes("domain")) {
    const d = h("input", { type: "text", placeholder: "photos.smithfamily.net", autocapitalize: "off", spellcheck: "false" });
    const t = h("input", { type: "password", autocomplete: "off", placeholder: "eyJ..." });
    const a = h("input", { type: "password", autocomplete: "off" });
    const f = h("form", {}, field("Address", d, "Sign-in becomes auth.<your domain>, BipPlay play.<your domain>."),
      field("Cloudflare tunnel token", t, "one.dash.cloudflare.com > Networks > Tunnels > Create (Cloudflared) > Docker: the text after --token."),
      field("Cloudflare API token (optional)", a, "Lets bip-home add the addresses for you (not stored)."),
      h("div", { class: "actions" }, h("button", { class: "primary", type: "submit", text: "Add my domain" })));
    f.addEventListener("submit", (ev) => {
      ev.preventDefault();
      if (FACTS.passkey_mode === "tailscale" && has(FACTS.apps, "bippic") && !confirm("BipPic's sign-in moves to your domain: everyone adds their passkey again. Continue?")) return;
      longJob("access_add", { mode: "domain", domain: d.value.trim() }, { cf_tunnel_token: t.value.trim(), cf_api_token: a.value.trim() }, "Adding your domain", { back: "access" });
    });
    add.push(h("div", { class: "card" }, h("div", { class: "row" }, icon("globe"), h("b", { text: "Your own domain" })), h("details", {}, h("summary", { text: "Set it up" }), f)));
  }
  show(h("h1", { text: "Access" }), h("p", { class: "muted", text: "How your phones and TVs reach the server. This page itself always stays on your home network." }),
    list, cards, add.length ? h("h2", { text: "Add a way" }) : null, add);
  runQuick("access_list").then((st) => list.replaceWith(checksViewAccess(st.log))).catch((e) => list.replaceChildren(msg("bad", e.message)));
}
function checksViewAccess(log) {
  const lines = log.split("\n").filter((l) => l.trim() && !l.startsWith("==>"));
  return h("div", { class: "card" }, h("h3", { text: "Addresses" }), lines.map((l) => h("div", { class: l.startsWith("    ") ? "mono small" : "", text: l.trim() })));
}

function tabSettings() {
  const parts = [h("h1", { text: "Settings" }), h("h2", { text: "Admin password (this page)" }), h("div", { class: "card" }, passwordForm(false))];
  if (has(FACTS.apps, "bippic")) {
    const pw = h("input", { type: "password", autocomplete: "current-password" });
    const out = h("div");
    const f = h("form", {}, h("p", { class: "muted", text: "The BipPic / Immich admin sign-in (email + password). Type this page's password again to see it." }),
      field("This page's password", pw), h("div", { class: "actions" }, h("button", { type: "submit", text: "Show my BipPic password" })), out);
    f.addEventListener("submit", async (ev) => {
      ev.preventDefault();
      out.replaceChildren(busyLine("Checking..."));
      try {
        const r = await api("/api/reveal", { password: pw.value });
        pw.value = "";
        const box = h("div", {}, h("p", { text: "Email: " + r.email }), h("div", { class: "secret", text: r.password }),
          h("p", { class: "hint", text: "Hidden again in 60 seconds. Change it in Immich (avatar > Account Settings > Password), then on the server: bip secret set IMMICH_ADMIN_PASSWORD" }));
        out.replaceChildren(box);
        setTimeout(() => box.remove(), 60000);
      } catch (e) { out.replaceChildren(msg("bad", e.message)); }
    });
    parts.push(h("h2", { text: "BipPic admin" }), h("div", { class: "card" }, f));
  }
  parts.push(h("h2", { text: "This page" }), h("div", { class: "card" },
    h("p", { class: "muted" }, "It listens only on your home network. A new sign-in link: on the server, ", h("code", { text: "bip web" }), ". Turn it off: ", h("code", { text: "bip web off" }), "."),
    h("div", { class: "actions" }, h("button", { type: "button", text: "Sign out", onclick: async () => { try { await api("/api/logout", {}); } catch (e) { /* signed out anyway */ } location.replace("/"); } }))));
  show(...parts);
}

// ---------------------------------------------------------------------------------------------
// Start
// ---------------------------------------------------------------------------------------------
async function boot() {
  try {
    ME = await api("/api/me");
    if (!ME.auth) return viewLogin();
    if (!ME.hasPassword) return viewSetPassword();
    if (location.search) history.replaceState(null, "", "/" + location.hash);
    await loadFacts();
    // A change still running (e.g. the install, after closing the page)? Show it.
    const jobs = await api("/api/jobs").catch(() => ({ jobs: [] }));
    const running = (jobs.jobs || []).find((j) => !j.done && !j.readOnly);
    if (FACTS.done !== "1") {
      if (running && running.action === "setup") return setupJob(running.id);
      return viewWizard();
    }
    if (running) { renderTabs(""); return jobView(running.id, "Still working: " + running.action.replace("_", " "), { onDone: () => loadFacts().catch(() => {}) }); }
    route();
  } catch (e) {
    show(h("h1", { text: "bip-home" }), msg("bad", e.message), h("button", { class: "primary", text: "Try again", onclick: boot }));
  }
}
window.addEventListener("hashchange", () => { if (ME && ME.auth && FACTS.done === "1") route(); });
boot();
