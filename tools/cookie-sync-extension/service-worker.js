import {
  API_BASE,
  PLATFORMS,
  buildCookiePayload,
  detectPlatformFromUrl,
  getPlatformById,
} from "./lib/cookie-format.js";

const STORAGE_KEYS = Object.freeze({
  token: "adminToken",
  expiresAt: "tokenExpiresAt",
  lastSync: "lastSyncReport",
});

const CLEAR_BADGE_ALARM = "clear-badge";

class WorkerApiError extends Error {
  constructor(message, status = 0) {
    super(message);
    this.name = "WorkerApiError";
    this.status = status;
  }
}

async function clearStoredAuth() {
  await chrome.storage.local.remove([STORAGE_KEYS.token, STORAGE_KEYS.expiresAt]);
}

async function getStoredAuth() {
  const stored = await chrome.storage.local.get([
    STORAGE_KEYS.token,
    STORAGE_KEYS.expiresAt,
    STORAGE_KEYS.lastSync,
  ]);

  const token = typeof stored[STORAGE_KEYS.token] === "string"
    ? stored[STORAGE_KEYS.token]
    : null;
  const tokenExpiresAt = typeof stored[STORAGE_KEYS.expiresAt] === "string"
    ? stored[STORAGE_KEYS.expiresAt]
    : null;
  const lastSyncReport = stored[STORAGE_KEYS.lastSync] ?? null;

  if (!token) {
    return { token: null, tokenExpiresAt: null, lastSyncReport };
  }

  if (tokenExpiresAt) {
    const parsedExpiry = Date.parse(tokenExpiresAt);
    if (!Number.isNaN(parsedExpiry) && parsedExpiry <= Date.now()) {
      await clearStoredAuth();
      return { token: null, tokenExpiresAt: null, lastSyncReport };
    }
  }

  return { token, tokenExpiresAt, lastSyncReport };
}

async function apiRequest(path, { method = "GET", body, token, timeoutMs = 15000 } = {}) {
  const headers = {
    Accept: "application/json",
  };
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
  }
  if (token) {
    headers["X-Admin-Token"] = token;
  }

  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

  let response;
  try {
    response = await fetch(`${API_BASE}${path}`, {
      method,
      headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
      cache: "no-store",
      signal: controller.signal,
    });
  } catch (error) {
    if (error && error.name === "AbortError") {
      throw new WorkerApiError(
        "Server EL-Saver terlalu lama merespons. Coba tekan Refresh.",
        0,
      );
    }
    throw new WorkerApiError(
      "Gagal terhubung ke server EL-Saver. Periksa koneksi internet Anda.",
      0,
    );
  } finally {
    clearTimeout(timeoutId);
  }

  let data = null;
  try {
    data = await response.json();
  } catch {
    data = null;
  }

  if (!response.ok) {
    const detail =
      data && typeof data.detail === "string" && data.detail.trim() !== ""
        ? data.detail.trim()
        : `Permintaan server gagal (HTTP ${response.status}).`;
    throw new WorkerApiError(detail, response.status);
  }

  return data ?? {};
}

async function getActiveContext(tabContext = null) {
  let activeTab = null;
  if (
    tabContext &&
    typeof tabContext === "object" &&
    ((typeof tabContext.tabId === "number" && !Number.isNaN(tabContext.tabId)) ||
      (typeof tabContext.tabUrl === "string" && tabContext.tabUrl !== ""))
  ) {
    activeTab = {
      id: typeof tabContext.tabId === "number" ? tabContext.tabId : undefined,
      url: typeof tabContext.tabUrl === "string" ? tabContext.tabUrl : "",
      incognito: Boolean(tabContext.isIncognito),
    };
  } else {
    try {
      const queried = await chrome.tabs.query({
        active: true,
        lastFocusedWindow: true,
      });
      activeTab = Array.isArray(queried) ? queried[0] ?? null : null;
    } catch {
      activeTab = null;
    }
  }

  let stores = [];
  try {
    const foundStores = await chrome.cookies.getAllCookieStores();
    stores = Array.isArray(foundStores) ? foundStores : [];
  } catch {
    stores = [];
  }

  let storeId = activeTab?.cookieStoreId ?? null;
  if (!storeId && activeTab?.id !== undefined) {
    const matchedStore = stores.find(
      (store) => Array.isArray(store.tabIds) && store.tabIds.includes(activeTab.id),
    );
    if (matchedStore) {
      storeId = matchedStore.id;
    }
  }

  const isIncognito = Boolean(activeTab?.incognito);
  if (!storeId && isIncognito) {
    const incogStore = stores.find((store) => store.id === "1");
    if (incogStore) {
      storeId = incogStore.id;
    }
  }

  if (!storeId && stores.length > 0) {
    storeId = stores[0].id;
  }

  return {
    storeId,
    isIncognito,
    activePlatform: detectPlatformFromUrl(activeTab?.url ?? ""),
  };
}

async function readPlatformCookies(platform, storeId) {
  const allCookies = [];
  for (const domain of platform.queryDomains) {
    const query = storeId ? { domain, storeId } : { domain };
    const found = await chrome.cookies.getAll(query);
    if (Array.isArray(found)) {
      allCookies.push(...found);
    }
  }
  return buildCookiePayload(platform.id, allCookies);
}

async function flashBadge(text, color) {
  try {
    await chrome.action?.setBadgeBackgroundColor?.({ color });
    await chrome.action?.setBadgeText?.({ text });
    await chrome.alarms?.create?.(CLEAR_BADGE_ALARM, { delayInMinutes: 0.5 });
  } catch {
    // Badge updates are non-critical UI hints.
  }
}

async function saveSyncReport(summary) {
  const report = {
    timestamp: new Date().toISOString(),
    summary,
  };
  await chrome.storage.local.set({ [STORAGE_KEYS.lastSync]: report });
  return report;
}

async function handleGetState(tabContext = null) {
  const [context, auth] = await Promise.all([
    getActiveContext(tabContext),
    getStoredAuth(),
  ]);

  const browser = {};
  for (const platform of PLATFORMS) {
    try {
      const payload = await readPlatformCookies(platform, context.storeId);
      browser[platform.id] = {
        ready: payload.ready,
        count: payload.count,
        reason: payload.reason,
      };
    } catch {
      browser[platform.id] = {
        ready: false,
        count: 0,
        reason: "Gagal membaca cookie browser",
      };
    }
  }

  let authenticated = Boolean(auth.token);
  let tokenExpiresAt = auth.tokenExpiresAt;
  let server = {};
  let serverError = null;
  let mustRotate = false;

  if (authenticated && auth.token) {
    try {
      const serverData = await apiRequest("/cookies", {
        method: "GET",
        token: auth.token,
      });
      server =
        serverData && typeof serverData.platforms === "object" && serverData.platforms !== null
          ? serverData.platforms
          : {};
    } catch (error) {
      if (error instanceof WorkerApiError && error.status === 401) {
        await clearStoredAuth();
        authenticated = false;
        tokenExpiresAt = null;
        serverError = error.message;
      } else if (error instanceof WorkerApiError && error.status === 403) {
        mustRotate = error.message.toLowerCase().includes("keamanan");
        serverError = error.message;
      } else {
        serverError =
          error instanceof Error ? error.message : "Gagal memuat status cookie server.";
      }
    }
  }

  return {
    authenticated,
    tokenExpiresAt,
    mustRotate,
    isIncognito: context.isIncognito,
    activePlatform: context.activePlatform,
    browser,
    server,
    serverError,
    lastSyncReport: auth.lastSyncReport,
  };
}

async function handleLogin(message) {
  const adminKey = typeof message.adminKey === "string" ? message.adminKey.trim() : "";
  if (!adminKey) {
    return {
      ok: false,
      mustRotate: false,
      message: "Masukkan admin key terlebih dahulu.",
    };
  }

  try {
    const res = await apiRequest("/premium/admin/login", {
      method: "POST",
      body: { admin_key: adminKey },
    });

    if (typeof res.token !== "string" || res.token === "") {
      return {
        ok: false,
        mustRotate: false,
        message: "Respons login server tidak menyertakan token sesi.",
      };
    }

    await chrome.storage.local.set({
      [STORAGE_KEYS.token]: res.token,
      [STORAGE_KEYS.expiresAt]: typeof res.expires_at === "string" ? res.expires_at : "",
    });

    const mustRotate = Boolean(res.must_rotate);
    return {
      ok: true,
      mustRotate,
      message: mustRotate
        ? "Login berhasil, namun admin key awal wajib diganti di menu Keamanan."
        : "Berhasil masuk ke sesi admin EL-Saver.",
    };
  } catch (error) {
    return {
      ok: false,
      mustRotate: false,
      message: error instanceof Error ? error.message : "Gagal login admin.",
    };
  }
}

async function handleLogout() {
  const { token } = await getStoredAuth();
  if (token) {
    try {
      await apiRequest("/premium/admin/logout", {
        method: "POST",
        token,
      });
    } catch {
      // Clear local session regardless of remote logout reachability.
    }
  }
  await clearStoredAuth();
  try {
    await chrome.action.setBadgeText({ text: "" });
  } catch {
    // Non-critical.
  }
  return {
    ok: true,
    message: "Sesi admin telah keluar.",
  };
}

async function handleSyncPlatform(message) {
  const platform = getPlatformById(message.platform);
  if (!platform) {
    return { ok: false, message: "Platform tidak dikenali." };
  }

  const auth = await getStoredAuth();
  if (!auth.token) {
    return {
      ok: false,
      authExpired: true,
      message: "Sesi admin tidak aktif. Silakan masuk kembali.",
    };
  }

  const context = await getActiveContext(message.tabContext ?? null);
  const payload = await readPlatformCookies(platform, context.storeId);
  if (!payload.ready) {
    return {
      ok: false,
      message: payload.reason ?? `Cookie ${platform.label} belum siap disinkronkan.`,
    };
  }

  try {
    const res = await apiRequest("/cookies", {
      method: "POST",
      token: auth.token,
      timeoutMs: 25000,
      body: {
        platform: platform.id,
        cookies: payload.cookieHeader,
      },
    });
    const cobaltRestarted = Boolean(res.cobalt_restarted);
    await saveSyncReport(`${platform.label}: ${payload.count} cookie tersimpan`);
    await flashBadge("OK", "#166534");
    return {
      ok: true,
      platform: platform.id,
      cookieCount: payload.count,
      cobaltRestarted,
      message: `${platform.label} berhasil disinkronkan (${payload.count} cookie).`,
    };
  } catch (error) {
    await flashBadge("ERR", "#991B1B");
    if (error instanceof WorkerApiError && error.status === 401) {
      await clearStoredAuth();
      return {
        ok: false,
        authExpired: true,
        message: error.message,
      };
    }
    return {
      ok: false,
      mustRotate: error instanceof WorkerApiError && error.status === 403,
      message: error instanceof Error ? error.message : "Gagal menyinkronkan cookie.",
    };
  }
}

async function handleSyncAllReady(message = {}) {
  const auth = await getStoredAuth();
  if (!auth.token) {
    return {
      ok: false,
      authExpired: true,
      synced: [],
      failed: [],
      message: "Sesi admin tidak aktif. Silakan masuk kembali.",
    };
  }

  const context = await getActiveContext(message.tabContext ?? null);
  const readyTargets = [];
  for (const platform of PLATFORMS) {
    const payload = await readPlatformCookies(platform, context.storeId);
    if (payload.ready) {
      readyTargets.push({ platform, payload });
    }
  }

  if (readyTargets.length === 0) {
    return {
      ok: false,
      synced: [],
      failed: [],
      message: "Belum ada platform dengan sesi login siap sync di jendela browser ini.",
    };
  }

  const synced = [];
  const failed = [];

  for (const { platform, payload } of readyTargets) {
    try {
      await apiRequest("/cookies", {
        method: "POST",
        token: auth.token,
        timeoutMs: 25000,
        body: {
          platform: platform.id,
          cookies: payload.cookieHeader,
        },
      });
      synced.push({
        platform: platform.id,
        label: platform.label,
        cookieCount: payload.count,
      });
    } catch (error) {
      if (error instanceof WorkerApiError && error.status === 401) {
        await clearStoredAuth();
        await flashBadge("ERR", "#991B1B");
        return {
          ok: false,
          authExpired: true,
          synced,
          failed: [
            ...failed,
            {
              platform: platform.id,
              label: platform.label,
              error: error.message,
            },
          ],
          message: error.message,
        };
      }
      failed.push({
        platform: platform.id,
        label: platform.label,
        error: error instanceof Error ? error.message : "Gagal menyinkronkan",
      });
    }
  }

  if (failed.length === 0) {
    const summaryList = synced.map((item) => item.label).join(", ");
    await saveSyncReport(`${synced.length} platform tersimpan (${summaryList})`);
    await flashBadge("OK", "#166534");
    return {
      ok: true,
      synced,
      failed,
      message: `${synced.length} platform berhasil disinkronkan ke server.`,
    };
  }

  await flashBadge("ERR", "#991B1B");
  if (synced.length > 0) {
    await saveSyncReport(
      `${synced.length} berhasil, ${failed.length} gagal`,
    );
  }
  const firstFailure = failed[0];
  return {
    ok: false,
    synced,
    failed,
    message:
      synced.length > 0
        ? `${synced.length} platform tersimpan, ${failed.length} gagal (${firstFailure.label}: ${firstFailure.error}).`
        : `${firstFailure.label} gagal disinkronkan: ${firstFailure.error}`,
  };
}

async function handleDeletePlatform(message) {
  const platform = getPlatformById(message.platform);
  if (!platform) {
    return { ok: false, message: "Platform tidak dikenali." };
  }

  const auth = await getStoredAuth();
  if (!auth.token) {
    return {
      ok: false,
      authExpired: true,
      message: "Sesi admin tidak aktif. Silakan masuk kembali.",
    };
  }

  try {
    await apiRequest(`/cookies/${encodeURIComponent(platform.id)}`, {
      method: "DELETE",
      token: auth.token,
    });
    return {
      ok: true,
      message: `Cookie server untuk ${platform.label} telah dihapus.`,
    };
  } catch (error) {
    if (error instanceof WorkerApiError && error.status === 401) {
      await clearStoredAuth();
      return {
        ok: false,
        authExpired: true,
        message: error.message,
      };
    }
    return {
      ok: false,
      message: error instanceof Error ? error.message : "Gagal menghapus cookie server.",
    };
  }
}

async function handleRestartCobalt() {
  const auth = await getStoredAuth();
  if (!auth.token) {
    return {
      ok: false,
      authExpired: true,
      message: "Sesi admin tidak aktif. Silakan masuk kembali.",
    };
  }

  try {
    const res = await apiRequest("/restart-cobalt", {
      method: "POST",
      token: auth.token,
      timeoutMs: 25000,
    });
    const restarted = Boolean(res.restarted);
    return {
      ok: true,
      restarted,
      message: restarted
        ? "Worker Cobalt berhasil di-restart."
        : "Permintaan restart diproses (Cobalt tidak aktif di environment ini).",
    };
  } catch (error) {
    if (error instanceof WorkerApiError && error.status === 401) {
      await clearStoredAuth();
      return {
        ok: false,
        authExpired: true,
        message: error.message,
      };
    }
    return {
      ok: false,
      message: error instanceof Error ? error.message : "Gagal me-restart Cobalt.",
    };
  }
}

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  (async () => {
    try {
      const type = message && typeof message.type === "string" ? message.type : "";
      switch (type) {
        case "GET_STATE":
          sendResponse(await handleGetState(message?.tabContext ?? null));
          break;
        case "LOGIN":
          sendResponse(await handleLogin(message));
          break;
        case "LOGOUT":
          sendResponse(await handleLogout());
          break;
        case "SYNC_PLATFORM":
          sendResponse(await handleSyncPlatform(message));
          break;
        case "SYNC_ALL_READY":
          sendResponse(await handleSyncAllReady(message));
          break;
        case "DELETE_PLATFORM":
          sendResponse(await handleDeletePlatform(message));
          break;
        case "RESTART_COBALT":
          sendResponse(await handleRestartCobalt());
          break;
        default:
          sendResponse({ ok: false, message: "Aksi tidak dikenali." });
      }
    } catch (error) {
      sendResponse({
        ok: false,
        message: error instanceof Error ? error.message : "Terjadi kesalahan internal.",
      });
    }
  })();

  return true;
});

chrome.alarms?.onAlarm?.addListener(async (alarm) => {
  if (alarm?.name === CLEAR_BADGE_ALARM) {
    try {
      await chrome.action?.setBadgeText?.({ text: "" });
    } catch {
      // Non-critical.
    }
  }
});
