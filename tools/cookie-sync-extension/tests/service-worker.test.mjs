import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";

const manifestUrl = new URL("../manifest.json", import.meta.url);
const manifest = JSON.parse(fs.readFileSync(manifestUrl, "utf8"));
const perms = new Set(manifest.permissions ?? []);

const storageMap = new Map();
const fetchCalls = [];
const alarmCalls = [];
let badgeText = "";
let messageListener = null;

const incognitoYoutubeCookies = [
  {
    name: "SID",
    value: "s1",
    domain: ".youtube.com",
    path: "/",
    secure: true,
    httpOnly: true,
    expirationDate: 2_000_000_000,
  },
  {
    name: "HSID",
    value: "h1",
    domain: ".youtube.com",
    path: "/",
    secure: true,
    httpOnly: true,
    expirationDate: 2_000_000_000,
  },
];

// Expose only APIs justified by manifest.json permissions + action.
const chromeStub = {
  runtime: {
    onMessage: {
      addListener(fn) {
        messageListener = fn;
      },
    },
  },
};

if (perms.has("storage")) {
  chromeStub.storage = {
    local: {
      async get(keys) {
        const list = Array.isArray(keys) ? keys : [keys];
        const out = {};
        for (const k of list) {
          if (storageMap.has(k)) {
            out[k] = storageMap.get(k);
          }
        }
        return out;
      },
      async set(entries) {
        for (const [k, v] of Object.entries(entries)) {
          storageMap.set(k, v);
        }
      },
      async remove(keys) {
        for (const k of Array.isArray(keys) ? keys : [keys]) {
          storageMap.delete(k);
        }
      },
    },
  };
}

if (perms.has("tabs")) {
  chromeStub.tabs = {
    async query() {
      return [
        {
          id: 42,
          url: "https://www.youtube.com/watch?v=1",
          incognito: true,
        },
      ];
    },
  };
}

if (perms.has("cookies")) {
  chromeStub.cookies = {
    async getAllCookieStores() {
      return [
        { id: "0", tabIds: [1] },
        { id: "1", tabIds: [42] },
      ];
    },
    async getAll({ domain, storeId }) {
      if (storeId !== "1") {
        return [];
      }
      if (domain === "youtube.com") {
        return incognitoYoutubeCookies;
      }
      return [];
    },
  };
}

if (perms.has("alarms")) {
  chromeStub.alarms = {
    async create(name, alarmInfo) {
      alarmCalls.push({ name, alarmInfo });
    },
    onAlarm: {
      addListener() {},
    },
  };
}

if (manifest.action) {
  chromeStub.action = {
    async setBadgeBackgroundColor() {},
    async setBadgeText({ text }) {
      badgeText = text;
    },
  };
}

globalThis.chrome = chromeStub;
globalThis.fetch = async (url, init = {}) => {
  fetchCalls.push({ url, method: init.method ?? "GET", headers: init.headers, body: init.body });
  if (url.endsWith("/premium/admin/login")) {
    return new Response(
      JSON.stringify({
        status: "ok",
        token: "tok_test_123",
        expires_at: "2099-01-01T00:00:00Z",
        must_rotate: false,
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  }
  if (url.endsWith("/cookies") && (init.method ?? "GET") === "POST") {
    return new Response(
      JSON.stringify({
        status: "ok",
        platform: "youtube",
        cobalt_restarted: true,
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  }
  if (url.endsWith("/premium/admin/logout")) {
    return new Response(JSON.stringify({ status: "ok", revoked: true }), { status: 200 });
  }
  return new Response(JSON.stringify({ platforms: {} }), { status: 200 });
};

await import("../service-worker.js");

function sendMessage(payload) {
  assert.equal(typeof messageListener, "function", "Service worker must register runtime.onMessage");
  return new Promise((resolve) => {
    const keepAlive = messageListener(payload, {}, (response) => resolve(response));
    assert.equal(keepAlive, true, "onMessage listener must return true for async sendResponse");
  });
}

test("manifest declares alarms alongside cookies, storage, and tabs", () => {
  for (const required of ["alarms", "cookies", "storage", "tabs"]) {
    assert.ok(perms.has(required), `Missing manifest permission: ${required}`);
  }
});

test("service worker resolves Incognito cookie store and handles GET_STATE, LOGIN, SYNC_PLATFORM, LOGOUT", async () => {
  const initialState = await sendMessage({
    type: "GET_STATE",
    tabContext: { tabId: 42, tabUrl: "https://www.youtube.com/watch?v=1", isIncognito: true },
  });
  assert.equal(initialState.authenticated, false);
  assert.equal(initialState.isIncognito, true);
  assert.equal(initialState.activePlatform, "youtube");
  assert.equal(initialState.browser.youtube.ready, true);
  assert.equal(initialState.browser.youtube.count, 2);

  const loginRes = await sendMessage({ type: "LOGIN", adminKey: "test-admin-key-123456" });
  assert.equal(loginRes.ok, true);
  assert.equal(storageMap.get("adminToken"), "tok_test_123");

  const syncRes = await sendMessage({
    type: "SYNC_PLATFORM",
    platform: "youtube",
    tabContext: { tabId: 42, tabUrl: "https://www.youtube.com/watch?v=1", isIncognito: true },
  });
  assert.equal(syncRes.ok, true);
  assert.equal(syncRes.cookieCount, 2);
  assert.equal(badgeText, "OK");
  assert.ok(alarmCalls.some((a) => a.name === "clear-badge"));

  const postCookieCall = fetchCalls.find(
    (c) => c.url.endsWith("/cookies") && c.method === "POST",
  );
  assert.ok(postCookieCall);
  assert.equal(postCookieCall.headers["X-Admin-Token"], "tok_test_123");
  assert.deepEqual(JSON.parse(postCookieCall.body), {
    platform: "youtube",
    cookies: "SID=s1; HSID=h1",
  });

  const logoutRes = await sendMessage({ type: "LOGOUT" });
  assert.equal(logoutRes.ok, true);
  assert.equal(storageMap.has("adminToken"), false);
});
