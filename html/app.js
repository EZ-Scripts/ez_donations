"use strict";
/* ez_donations: Purchases window. The server decides everything; this shows the list and the answers. */

const $ = EZ.$;
let busy = false;

// ---------------------------------------------------------------- Browser preview answers (not used in game)
const Mock = {
    items: [
        { id: 1, label: "Diamond · December 2026: 70 gold", daysLeft: 89 },
        { id: 2, label: "Gunslinger bundle", daysLeft: 61 },
        { id: 3, label: "Reborn token", daysLeft: 4 },
    ],
    list() {
        return { items: this.items, character: { name: "Arthur Morgan", charId: 1234 }, loggedIn: true, linked: true, tier: "Diamond", expiryDays: 90, website: "dawmecorp.com" };
    },
    handle(name, data) {
        if (name === "refresh") return this.list();
        if (name === "claim") {
            const it = this.items.find((i) => i.id === data.id);
            this.items = this.items.filter((i) => i.id !== data.id);
            return { ok: true, messages: [it ? it.label : "?"], list: this.list() };
        }
        if (name === "redeem") {
            if (data.code === "bad") return { ok: false, error: "That code isn't valid or has already been redeemed", list: this.list() };
            return { ok: true, messages: ["150 gold"], list: this.list() };
        }
        return {};
    },
};
const post = (name, data) => EZ.post(name, data, { mock: (n, d) => Mock.handle(n, d), error: "The server didn't answer, try again" });

// ---------------------------------------------------------------- Rendering

function expiryText(days) {
    if (days <= 0) return "Expires today";
    if (days === 1) return "Expires tomorrow";
    return `Expires in ${days} days`;
}

function renderList(data) {
    data = data || {};
    const items = data.items || [];
    const c = data.character;
    $("who").textContent = c ? c.name : "No character";
    $("who-id").textContent = c ? `· character ID ${c.charId}` : "";
    $("tier").textContent = data.tier ? data.tier : "";
    $("tier").classList.toggle("hidden", !data.tier);
    $("count").textContent = items.length ? `${items.length} to collect` : "";
    $("site").textContent = data.website ? "Buy at " + data.website : "";

    const notice = $("notice");
    if (!data.loggedIn && !data.linked) {
        notice.textContent = "You're not signed in to Cfx.re. Sign in from your RedM settings and rejoin to see your purchases here. A subscription is linked to you the first time you join signed in to the account that bought it.";
        notice.classList.remove("hidden");
    } else {
        notice.classList.add("hidden");
    }

    const list = $("list");
    if (!items.length) {
        list.innerHTML = `<div class="empty-list">Nothing waiting right now.</div>`;
        return;
    }
    list.innerHTML = items.map((it) => `
        <div class="item" data-id="${it.id}">
            <div class="item__text">
                <b title="${EZ.esc(it.label)}">${EZ.esc(it.label)}</b>
                <small class="${it.daysLeft <= 7 ? "soon" : ""}">${expiryText(it.daysLeft)}</small>
            </div>
            <button class="btn btn--small btn--primary" data-claim="${it.id}">Collect</button>
        </div>`).join("");
}

function setResult(res) {
    const box = $("result");
    if (!res) { box.className = "result hidden"; return; }
    if (res.ok) {
        const items = (res.messages || []).map((m) => `<li>${EZ.esc(m)}</li>`).join("");
        const failed = (res.errors || []).map((m) => `<li>${EZ.esc(m)}</li>`).join("");
        box.className = "result banner result--ok";
        box.innerHTML = `<b>Collected</b><ul>${items}</ul>` + (failed ? `<b>Still waiting</b><ul>${failed}</ul>` : "");
    } else {
        box.className = "result banner banner--bad";
        box.textContent = res.error || "Something went wrong";
    }
}

// ---------------------------------------------------------------- Actions

async function act(name, data, row) {
    if (busy) return null;
    busy = true;
    document.body.classList.add("busy");
    if (row) row.classList.add("busy");
    setResult(null);
    EZ.sound("button");
    const res = await post(name, data);
    busy = false;
    document.body.classList.remove("busy");
    if (row) row.classList.remove("busy");
    if (res && res.list) renderList(res.list);
    setResult(res);
    if (res && res.ok) EZ.sound("coins");
    return res;
}

async function claim(id, row) {
    await act("claim", { id }, row);
}

async function redeem() {
    const input = $("code");
    const code = input.value.trim();
    if (!code) {
        input.classList.add("input--bad");
        input.focus();
        return;
    }
    const res = await act("redeem", { code });
    if (res && res.ok) input.value = "";
    else if (res) { input.classList.add("input--bad"); input.select(); }
}

function show() {
    $("code").value = "";
    $("code").classList.remove("input--bad");
    setResult(null);
    $("list").innerHTML = `<div class="empty-list">Checking your purchases...</div>`;
    $("app").classList.remove("hidden");
    EZ.sound("menu_open");
}

function hide() {
    $("app").classList.add("hidden");
}

function close() {
    if ($("app").classList.contains("hidden")) return;
    hide();
    EZ.sound("menu_close");
    post("close");
}

$("list").addEventListener("click", (e) => {
    const btn = e.target.closest("[data-claim]");
    if (btn) claim(Number(btn.dataset.claim), btn.closest(".item"));
});
$("redeem-btn").addEventListener("click", redeem);
$("close-btn").addEventListener("click", close);
$("code").addEventListener("input", () => $("code").classList.remove("input--bad"));
$("code").addEventListener("keydown", (e) => { if (e.key === "Enter") redeem(); });
EZ.onEscape(close);

EZ.onMessage({ open: show, list: renderList, close: hide });

if (!EZ.IN_GAME) { show(); renderList(Mock.list()); }
