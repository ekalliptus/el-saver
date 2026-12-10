import { ADMIN_SECURITY_URL, PLATFORMS } from "../lib/cookie-format.js";

const THEME_KEY = "popupTheme";

const SVG_NS = "http://www.w3.org/2000/svg";

// Verbatim path data from C:\dev\el-saver\assets\images\{youtube,instagram,facebook,twitter,bilibili,tiktok}.svg
const PLATFORM_SVG_PATHS = Object.freeze({
  youtube:
    "M23.498 6.186a3.016 3.016 0 0 0-2.122-2.136C19.505 3.546 12 3.546 12 3.546s-7.505 0-9.377.504A3.017 3.017 0 0 0 .502 6.186C0 8.07 0 12 0 12s0 3.93.502 5.814a3.016 3.016 0 0 0 2.122 2.136c1.871.504 9.376.504 9.376.504s7.505 0 9.377-.504a3.015 3.015 0 0 0 2.122-2.136C24 15.93 24 12 24 12s0-3.93-.502-5.814ZM9.545 15.568V8.432L15.818 12l-6.273 3.568Z",
  instagram:
    "M7.03 0C3.15 0 0 3.15 0 7.03v9.94C0 20.85 3.15 24 7.03 24h9.94C20.85 24 24 20.85 24 16.97V7.03C24 3.15 20.85 0 16.97 0H7.03Zm9.94 2.16h.01c2.68 0 4.86 2.18 4.86 4.87v9.94c0 2.69-2.18 4.87-4.87 4.87H7.03a4.87 4.87 0 0 1-4.87-4.87V7.03c0-2.69 2.18-4.87 4.87-4.87h9.94ZM18.14 5a1.44 1.44 0 1 0 0 2.88 1.44 1.44 0 0 0 0-2.88ZM12 5.76a6.24 6.24 0 1 0 0 12.48 6.24 6.24 0 0 0 0-12.48Zm0 2.16a4.08 4.08 0 1 1 0 8.16 4.08 4.08 0 0 1 0-8.16Z",
  facebook:
    "M9.101 23.691v-7.98H6.627v-3.667h2.474v-1.58c0-4.085 1.848-5.978 5.858-5.978.76 0 2.072.15 2.608.299v3.325c-.283-.033-.775-.05-1.384-.05-1.963 0-2.724.744-2.724 2.678v1.306h3.918l-.673 3.667h-3.245v7.98C18.396 22.884 22 18.217 22 12.784c0-5.943-4.477-10.762-10-10.762S2 6.84 2 12.784c0 4.928 3.02 9.216 7.101 10.907Z",
  twitter:
    "M13.808 10.469 20.88 2h-1.676l-6.142 7.353L8.158 2H2.5l7.418 11.12L2.5 22h1.676l6.486-7.765L15.842 22H21.5l-7.693-11.531Zm-2.296 2.748-.752-1.107L4.78 3.3h2.575l4.826 7.11.751 1.107 6.273 9.242h-2.574l-5.118-7.541Z",
  bilibili:
    "M17.813 4.653h.854c1.51.054 2.769.578 3.773 1.574 1.004.995 1.524 2.249 1.56 3.76v7.36c-.036 1.51-.556 2.769-1.56 3.773s-2.262 1.524-3.773 1.56H5.333c-1.51-.036-2.769-.556-3.773-1.56S.036 18.858 0 17.347v-7.36c.036-1.511.556-2.765 1.56-3.76 1.004-.996 2.262-1.52 3.773-1.574h.774l-1.174-1.12a1.234 1.234 0 0 1-.373-.906c0-.356.124-.658.373-.907l.027-.027c.267-.249.573-.373.92-.373.347 0 .653.124.92.373L9.653 4.44c.071.071.134.142.187.213h4.267a.836.836 0 0 1 .16-.213l2.853-2.747c.267-.249.573-.373.92-.373.347 0 .662.151.929.4.267.249.391.551.391.907 0 .355-.124.657-.373.906L17.813 4.653ZM5.333 7.24c-.746.018-1.373.276-1.88.773-.506.498-.769 1.13-.786 1.894v7.52c.017.764.28 1.395.786 1.893.507.498 1.134.756 1.88.773h13.334c.746-.017 1.373-.275 1.88-.773.506-.498.769-1.129.786-1.893v-7.52c-.017-.765-.28-1.396-.786-1.894-.507-.497-1.134-.755-1.88-.773H5.333ZM8 11.107c.373 0 .684.124.933.373.25.249.383.569.4.96v1.173c-.017.391-.15.711-.4.96-.249.25-.56.374-.933.374s-.684-.125-.933-.374c-.25-.249-.383-.569-.4-.96V12.44c.017-.391.15-.711.4-.96.249-.249.56-.373.933-.373Zm8 0c.373 0 .684.124.933.373.25.249.383.569.4.96v1.173c-.017.391-.15.711-.4.96-.249.25-.56.374-.933.374s-.684-.125-.933-.374c-.25-.249-.383-.569-.4-.96V12.44c.017-.391.15-.711.4-.96.249-.249.56-.373.933-.373Z",
  tiktok:
    "M19.321 5.562a5.124 5.124 0 0 1-.443-.258 6.228 6.228 0 0 1-1.137-.966c-1.119-1.222-1.564-2.458-1.721-3.338h.009C15.893.386 15.95 0 15.95 0h-4.209v16.256c0 .222 0 .44-.01.655 0 .028-.003.054-.004.082 0 .014-.002.028-.002.042v.02a3.558 3.558 0 0 1-1.773 2.892 3.478 3.478 0 0 1-1.88.547 3.536 3.536 0 0 1-3.536-3.536 3.536 3.536 0 0 1 3.536-3.536c.37 0 .727.059 1.063.168v-4.29a7.676 7.676 0 0 0-1.063-.078c-4.252 0-7.7 3.45-7.7 7.7 0 2.59 1.279 4.878 3.24 6.266A7.643 7.643 0 0 0 8.072 24c4.252 0 7.7-3.449 7.7-7.7V8.048a10.167 10.167 0 0 0 5.946 1.909V5.764s-1.107.057-2.397-.202Z",
});

const ui = {
  profileLabel: document.getElementById("profile-label"),
  themeToggle: document.getElementById("theme-toggle"),
  logoutBtn: document.getElementById("logout-btn"),
  statusBanner: document.getElementById("status-banner"),
  statusText: document.getElementById("status-text"),
  statusLink: document.getElementById("status-link"),
  dismissBannerBtn: document.getElementById("dismiss-banner-btn"),
  loadingView: document.getElementById("loading-view"),
  loginView: document.getElementById("login-view"),
  loginForm: document.getElementById("login-form"),
  adminKeyInput: document.getElementById("admin-key"),
  toggleKeyBtn: document.getElementById("toggle-key-btn"),
  loginSubmitBtn: document.getElementById("login-submit-btn"),
  dashboardView: document.getElementById("dashboard-view"),
  syncAllBtn: document.getElementById("sync-all-btn"),
  readyHint: document.getElementById("ready-hint"),
  refreshBtn: document.getElementById("refresh-btn"),
  restartCobaltBtn: document.getElementById("restart-cobalt-btn"),
  primaryList: document.getElementById("primary-list"),
  secondaryList: document.getElementById("secondary-list"),
  lastSyncText: document.getElementById("last-sync-text"),
};

let currentState = null;
let currentBusy = false;

const WORKER_TAB_CONTEXT_TYPES = new Set([
  "GET_STATE",
  "SYNC_PLATFORM",
  "SYNC_ALL_READY",
]);

async function getPopupTabContext() {
  try {
    const tabs = await chrome.tabs?.query?.({
      active: true,
      currentWindow: true,
    });
    const activeTab = Array.isArray(tabs) ? tabs[0] ?? null : null;
    if (!activeTab) {
      return null;
    }
    return {
      tabId: typeof activeTab.id === "number" ? activeTab.id : null,
      tabUrl: typeof activeTab.url === "string" ? activeTab.url : "",
      isIncognito: Boolean(activeTab.incognito),
    };
  } catch {
    return null;
  }
}

async function sendWorkerMessage(payload) {
  let message = payload;
  if (payload && WORKER_TAB_CONTEXT_TYPES.has(payload.type) && !payload.tabContext) {
    const tabContext = await getPopupTabContext();
    if (tabContext) {
      message = { ...payload, tabContext };
    }
  }

  const response = await chrome.runtime.sendMessage(message);
  if (!response || typeof response !== "object") {
    throw new Error(
      "Service worker ekstensi tidak merespons. Klik Reload pada ekstensi di chrome://extensions.",
    );
  }
  return response;
}

function applyTheme(theme) {
  const isDark = theme === "dark";
  document.documentElement.dataset.theme = isDark ? "dark" : "light";
  ui.themeToggle.textContent = isDark ? "Terang" : "Gelap";
  ui.themeToggle.setAttribute("aria-pressed", String(isDark));
}

async function initTheme() {
  try {
    const stored = await chrome.storage.local.get(THEME_KEY);
    const saved = stored[THEME_KEY];
    if (saved === "dark" || saved === "light") {
      applyTheme(saved);
      return;
    }
  } catch {
    // Fall back to system preference below.
  }
  const prefersDark = window.matchMedia("(prefers-color-scheme: dark)").matches;
  applyTheme(prefersDark ? "dark" : "light");
}

function showBanner(text, kind = "info", { showSecurityLink = false } = {}) {
  ui.statusText.textContent = text;
  ui.statusBanner.className = "banner";
  if (kind === "ok") {
    ui.statusBanner.classList.add("banner--ok");
    ui.statusBanner.setAttribute("role", "status");
  } else if (kind === "warn") {
    ui.statusBanner.classList.add("banner--warn");
    ui.statusBanner.setAttribute("role", "status");
  } else if (kind === "error") {
    ui.statusBanner.classList.add("banner--error");
    ui.statusBanner.setAttribute("role", "alert");
  } else {
    ui.statusBanner.setAttribute("role", "status");
  }
  ui.statusLink.href = ADMIN_SECURITY_URL;
  ui.statusLink.hidden = !showSecurityLink;
  ui.statusBanner.hidden = false;
}

function hideBanner() {
  ui.statusBanner.hidden = true;
  ui.statusText.textContent = "";
  ui.statusLink.hidden = true;
}

function createPlatformSvg(platformId) {
  const pathData = PLATFORM_SVG_PATHS[platformId];
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("fill", "currentColor");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("class", "platform-icon");
  const path = document.createElementNS(SVG_NS, "path");
  path.setAttribute("d", pathData ?? "");
  svg.appendChild(path);
  return svg;
}

function createPlatformCard(platform, browserStatus, serverStatus, isActiveTab) {
  const card = document.createElement("article");
  card.className = "platform-card";
  card.dataset.platform = platform.id;
  if (isActiveTab) {
    card.classList.add("platform-card--active-tab");
  }

  const head = document.createElement("div");
  head.className = "platform-head";

  const identity = document.createElement("div");
  identity.className = "platform-id";
  identity.appendChild(createPlatformSvg(platform.id));

  const titleWrap = document.createElement("div");
  const nameRow = document.createElement("div");
  nameRow.className = "platform-name-row";

  const nameEl = document.createElement("span");
  nameEl.className = "platform-name";
  nameEl.textContent = platform.label;
  nameRow.appendChild(nameEl);

  if (isActiveTab) {
    const activeBadge = document.createElement("span");
    activeBadge.className = "tag tag--active";
    activeBadge.textContent = "Tab aktif";
    nameRow.appendChild(activeBadge);
  }

  const scopeEl = document.createElement("p");
  scopeEl.className = "platform-scope";
  scopeEl.textContent = platform.scope;

  titleWrap.appendChild(nameRow);
  titleWrap.appendChild(scopeEl);
  identity.appendChild(titleWrap);
  head.appendChild(identity);

  const actions = document.createElement("div");
  actions.className = "platform-actions";

  if (browserStatus.ready) {
    const syncBtn = document.createElement("button");
    syncBtn.type = "button";
    syncBtn.className = "btn btn-outline btn-sm";
    syncBtn.dataset.action = "sync";
    syncBtn.dataset.platform = platform.id;
    syncBtn.textContent = "Sync";
    syncBtn.disabled = currentBusy;
    syncBtn.setAttribute("aria-label", `Sync cookie ${platform.label}`);
    actions.appendChild(syncBtn);
  } else {
    const openLink = document.createElement("a");
    openLink.href = platform.loginUrl;
    openLink.target = "_blank";
    openLink.rel = "noopener noreferrer";
    openLink.className = "btn btn-outline btn-sm";
    openLink.textContent = "Buka";
    openLink.setAttribute("aria-label", `Buka ${platform.label} untuk login`);
    actions.appendChild(openLink);
  }

  const hasServer = Boolean(serverStatus?.has_cookies);
  if (hasServer) {
    const delBtn = document.createElement("button");
    delBtn.type = "button";
    delBtn.className = "btn btn-danger-text btn-sm";
    delBtn.dataset.action = "delete";
    delBtn.dataset.platform = platform.id;
    delBtn.textContent = "Hapus";
    delBtn.disabled = currentBusy;
    delBtn.setAttribute("aria-label", `Hapus cookie server ${platform.label}`);
    actions.appendChild(delBtn);
  }

  head.appendChild(actions);
  card.appendChild(head);

  const statusLines = document.createElement("div");
  statusLines.className = "status-lines";

  const browserLine = document.createElement("div");
  browserLine.className = "status-line";
  const bKey = document.createElement("span");
  bKey.className = "status-k";
  bKey.textContent = "Browser:";
  const bVal = document.createElement("span");
  bVal.className = browserStatus.ready
    ? "status-v status-v--ok"
    : "status-v status-v--warn";
  bVal.textContent = browserStatus.ready
    ? `Siap (${browserStatus.count} cookie)`
    : browserStatus.reason ?? "Belum login";
  browserLine.appendChild(bKey);
  browserLine.appendChild(bVal);

  const serverLine = document.createElement("div");
  serverLine.className = "status-line";
  const sKey = document.createElement("span");
  sKey.className = "status-k";
  sKey.textContent = "Server:";
  const sVal = document.createElement("span");
  sVal.className = hasServer
    ? "status-v status-v--ok"
    : "status-v status-v--neutral";
  sVal.textContent = hasServer
    ? `Aktif di server (${serverStatus?.cookie_count ?? 0} key)`
    : "Belum diisi";
  serverLine.appendChild(sKey);
  serverLine.appendChild(sVal);

  statusLines.appendChild(browserLine);
  statusLines.appendChild(serverLine);
  card.appendChild(statusLines);

  return card;
}

function formatSyncTimestamp(isoString) {
  if (!isoString) {
    return "";
  }
  const date = new Date(isoString);
  if (Number.isNaN(date.getTime())) {
    return "";
  }
  return date.toLocaleString("id-ID", {
    day: "2-digit",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
  });
}

function renderState(state) {
  currentState = state;
  ui.loadingView.hidden = true;

  ui.profileLabel.textContent = state.isIncognito
    ? "Jendela Incognito aktif"
    : "Profil browser normal";

  if (state.lastSyncReport?.summary) {
    const formatted = formatSyncTimestamp(state.lastSyncReport.timestamp);
    ui.lastSyncText.textContent = formatted
      ? `Terakhir: ${state.lastSyncReport.summary} (${formatted})`
      : `Terakhir: ${state.lastSyncReport.summary}`;
  } else {
    ui.lastSyncText.textContent = "Belum ada sinkronisasi dari ekstensi ini.";
  }

  if (!state.authenticated) {
    ui.logoutBtn.hidden = true;
    ui.dashboardView.hidden = true;
    ui.loginView.hidden = false;
    return;
  }

  ui.logoutBtn.hidden = false;
  ui.loginView.hidden = true;
  ui.dashboardView.hidden = false;

  const readyPlatforms = PLATFORMS.filter(
    (platform) => state.browser?.[platform.id]?.ready,
  );
  ui.syncAllBtn.textContent = `Sync Semua Siap (${readyPlatforms.length})`;
  ui.syncAllBtn.disabled = currentBusy || readyPlatforms.length === 0;
  ui.refreshBtn.disabled = currentBusy;
  ui.restartCobaltBtn.disabled = currentBusy;
  ui.logoutBtn.disabled = currentBusy;

  if (readyPlatforms.length === 0) {
    ui.readyHint.textContent =
      "Belum ada sesi login siap sync di jendela ini. Buka YouTube atau Instagram dengan akun cadangan lalu tekan Refresh.";
  } else {
    const readyNames = readyPlatforms.map((platform) => platform.label).join(", ");
    ui.readyHint.textContent = `Siap dikirim dari browser ini: ${readyNames}.`;
  }

  ui.primaryList.textContent = "";
  ui.secondaryList.textContent = "";

  for (const platform of PLATFORMS) {
    const browserStatus = state.browser?.[platform.id] ?? {
      ready: false,
      count: 0,
      reason: "Status browser tidak tersedia",
    };
    const serverStatus = state.server?.[platform.id] ?? null;
    const isActiveTab = state.activePlatform === platform.id;
    const card = createPlatformCard(
      platform,
      browserStatus,
      serverStatus,
      isActiveTab,
    );
    if (platform.group === "primary") {
      ui.primaryList.appendChild(card);
    } else {
      ui.secondaryList.appendChild(card);
    }
  }
}

function setBusy(busy) {
  currentBusy = busy;
  ui.loginSubmitBtn.disabled = busy;
  ui.adminKeyInput.disabled = busy;
  ui.toggleKeyBtn.disabled = busy;
  if (currentState) {
    renderState(currentState);
  }
}

function showFatalLoadFallback(error) {
  ui.loadingView.hidden = true;
  ui.profileLabel.textContent = "Koneksi ekstensi bermasalah";
  ui.logoutBtn.hidden = true;
  ui.dashboardView.hidden = true;
  ui.loginView.hidden = false;
  const detail =
    error instanceof Error && error.message.trim() !== ""
      ? error.message
      : "Gagal menghubungi background service worker.";
  showBanner(detail, "error");
}

async function refreshState({ preserveBanner = true } = {}) {
  if (!preserveBanner) {
    hideBanner();
  }
  try {
    const state = await sendWorkerMessage({ type: "GET_STATE" });
    if (typeof state.authenticated !== "boolean") {
      throw new Error(
        "Respons status ekstensi tidak lengkap. Klik Reload pada ekstensi di chrome://extensions.",
      );
    }
    renderState(state);
    if (state.serverError) {
      showBanner(state.serverError, state.mustRotate ? "warn" : "error", {
        showSecurityLink: Boolean(state.mustRotate),
      });
    }
  } catch (error) {
    showFatalLoadFallback(error);
  }
}

async function handleLoginSubmit(event) {
  event.preventDefault();
  const adminKey = ui.adminKeyInput.value.trim();
  if (!adminKey) {
    showBanner("Masukkan admin key terlebih dahulu.", "error");
    ui.adminKeyInput.focus();
    return;
  }

  setBusy(true);
  hideBanner();
  try {
    const result = await sendWorkerMessage({ type: "LOGIN", adminKey });
    if (result.ok) {
      ui.adminKeyInput.value = "";
      await refreshState({ preserveBanner: true });
      showBanner(result.message, result.mustRotate ? "warn" : "ok", {
        showSecurityLink: Boolean(result.mustRotate),
      });
    } else {
      showBanner(result.message ?? "Gagal masuk admin.", "error");
    }
  } catch (error) {
    showBanner(
      error instanceof Error ? error.message : "Gagal masuk admin.",
      "error",
    );
  } finally {
    setBusy(false);
  }
}

async function handleSyncAll() {
  setBusy(true);
  showBanner("Menyinkronkan semua platform yang siap...", "info");
  try {
    const result = await sendWorkerMessage({ type: "SYNC_ALL_READY" });
    await refreshState({ preserveBanner: true });
    showBanner(
      result.message ?? "Sinkronisasi selesai.",
      result.ok ? "ok" : "error",
    );
  } catch (error) {
    showBanner(
      error instanceof Error ? error.message : "Gagal menyinkronkan cookie.",
      "error",
    );
  } finally {
    setBusy(false);
  }
}

async function handlePlatformAction(event) {
  const btn = event.target.closest("button[data-action]");
  if (!btn || currentBusy) {
    return;
  }
  const action = btn.dataset.action;
  const platform = btn.dataset.platform;
  if (!platform) {
    return;
  }

  if (action === "sync") {
    setBusy(true);
    showBanner(`Mengirim cookie ${platform} ke server...`, "info");
    try {
      const result = await sendWorkerMessage({ type: "SYNC_PLATFORM", platform });
      await refreshState({ preserveBanner: true });
      showBanner(
        result.message ?? "Sinkronisasi selesai.",
        result.ok ? "ok" : result.mustRotate ? "warn" : "error",
        { showSecurityLink: Boolean(result.mustRotate) },
      );
    } catch (error) {
      showBanner(
        error instanceof Error ? error.message : "Gagal menyinkronkan cookie.",
        "error",
      );
    } finally {
      setBusy(false);
    }
  } else if (action === "delete") {
    setBusy(true);
    try {
      const result = await sendWorkerMessage({ type: "DELETE_PLATFORM", platform });
      await refreshState({ preserveBanner: true });
      showBanner(result.message ?? "Cookie dihapus.", result.ok ? "ok" : "error");
    } catch (error) {
      showBanner(
        error instanceof Error ? error.message : "Gagal menghapus cookie server.",
        "error",
      );
    } finally {
      setBusy(false);
    }
  }
}

async function handleRestartCobalt() {
  setBusy(true);
  showBanner("Me-restart worker Cobalt...", "info");
  try {
    const result = await sendWorkerMessage({ type: "RESTART_COBALT" });
    await refreshState({ preserveBanner: true });
    showBanner(result.message ?? "Selesai.", result.ok ? "ok" : "error");
  } catch (error) {
    showBanner(
      error instanceof Error ? error.message : "Gagal me-restart Cobalt.",
      "error",
    );
  } finally {
    setBusy(false);
  }
}

async function handleLogout() {
  setBusy(true);
  try {
    const result = await sendWorkerMessage({ type: "LOGOUT" });
    await refreshState({ preserveBanner: true });
    showBanner(result.message ?? "Sesi admin keluar.", "info");
  } catch (error) {
    showBanner(
      error instanceof Error ? error.message : "Gagal keluar dari sesi admin.",
      "error",
    );
  } finally {
    setBusy(false);
  }
}

ui.themeToggle.addEventListener("click", async () => {
  const next = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
  applyTheme(next);
  try {
    await chrome.storage.local.set({ [THEME_KEY]: next });
  } catch {
    // Non-critical if storage is unavailable in preview.
  }
});

ui.toggleKeyBtn.addEventListener("click", () => {
  const reveal = ui.adminKeyInput.type === "password";
  ui.adminKeyInput.type = reveal ? "text" : "password";
  ui.toggleKeyBtn.textContent = reveal ? "Sembunyikan" : "Tampilkan";
  ui.toggleKeyBtn.setAttribute("aria-pressed", String(reveal));
});

ui.dismissBannerBtn.addEventListener("click", hideBanner);
ui.loginForm.addEventListener("submit", handleLoginSubmit);
ui.syncAllBtn.addEventListener("click", handleSyncAll);
ui.refreshBtn.addEventListener("click", async () => {
  setBusy(true);
  try {
    await refreshState({ preserveBanner: false });
  } finally {
    setBusy(false);
  }
});
ui.restartCobaltBtn.addEventListener("click", handleRestartCobalt);
ui.logoutBtn.addEventListener("click", handleLogout);
ui.primaryList.addEventListener("click", handlePlatformAction);
ui.secondaryList.addEventListener("click", handlePlatformAction);

document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && !ui.statusBanner.hidden) {
    hideBanner();
  }
});

(async () => {
  try {
    await initTheme();
    await refreshState({ preserveBanner: false });
  } catch (error) {
    showFatalLoadFallback(error);
  }
})();
