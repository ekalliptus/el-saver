export const API_BASE = "https://api.ekalliptus.com/cookie-sync";
export const ADMIN_WEB_URL = "https://saver.ekalliptus.com/admin/cookies";
export const ADMIN_SECURITY_URL = "https://saver.ekalliptus.com/admin/security";

export const PLATFORMS = Object.freeze([
  {
    id: "youtube",
    group: "primary",
    label: "YouTube & YT Music",
    scope: "youtube.com, music.youtube.com",
    queryDomains: ["youtube.com"],
    preferredDomains: [".youtube.com", "www.youtube.com", "music.youtube.com"],
    tabHosts: ["youtube.com", "youtu.be"],
    requiredAll: [],
    requiredAnyOf: [
      "SID",
      "HSID",
      "SAPISID",
      "__Secure-1PSID",
      "__Secure-3PSID",
      "LOGIN_INFO",
    ],
    loginUrl: "https://www.youtube.com",
  },
  {
    id: "instagram",
    group: "primary",
    label: "Instagram",
    scope: "instagram.com (reel, post, story)",
    queryDomains: ["instagram.com"],
    preferredDomains: [".instagram.com", "www.instagram.com"],
    tabHosts: ["instagram.com"],
    requiredAll: ["sessionid", "ds_user_id"],
    requiredAnyOf: [],
    loginUrl: "https://www.instagram.com",
  },
  {
    id: "facebook",
    group: "secondary",
    label: "Facebook",
    scope: "facebook.com, fb.watch",
    queryDomains: ["facebook.com"],
    preferredDomains: [".facebook.com", "www.facebook.com"],
    tabHosts: ["facebook.com", "fb.watch"],
    requiredAll: ["c_user", "xs"],
    requiredAnyOf: [],
    loginUrl: "https://www.facebook.com",
  },
  {
    id: "twitter",
    group: "secondary",
    label: "X / Twitter",
    scope: "x.com, twitter.com",
    queryDomains: ["x.com", "twitter.com"],
    preferredDomains: [".x.com", "x.com", ".twitter.com", "twitter.com"],
    tabHosts: ["x.com", "twitter.com"],
    requiredAll: ["auth_token"],
    requiredAnyOf: [],
    loginUrl: "https://x.com",
  },
  {
    id: "bilibili",
    group: "secondary",
    label: "Bilibili",
    scope: "bilibili.tv, biliintl.com",
    queryDomains: ["bilibili.tv", "biliintl.com"],
    preferredDomains: [".bilibili.tv", "www.bilibili.tv", ".biliintl.com"],
    tabHosts: ["bilibili.tv", "biliintl.com"],
    requiredAll: ["SESSDATA"],
    requiredAnyOf: [],
    loginUrl: "https://www.bilibili.tv",
  },
  {
    id: "tiktok",
    group: "secondary",
    label: "TikTok",
    scope: "tiktok.com",
    queryDomains: ["tiktok.com"],
    preferredDomains: [".tiktok.com", "www.tiktok.com"],
    tabHosts: ["tiktok.com"],
    requiredAll: [],
    requiredAnyOf: ["sessionid", "sessionid_ss", "sid_tt"],
    loginUrl: "https://www.tiktok.com",
  },
]);

const PLATFORM_MAP = new Map(PLATFORMS.map((platform) => [platform.id, platform]));

export function getPlatformById(id) {
  return PLATFORM_MAP.get(id) ?? null;
}

export function detectPlatformFromUrl(url) {
  if (typeof url !== "string" || url.trim() === "") {
    return null;
  }
  let hostname = "";
  try {
    const parsed = new URL(url);
    if (parsed.protocol !== "https:" && parsed.protocol !== "http:") {
      return null;
    }
    hostname = parsed.hostname.toLowerCase();
  } catch {
    return null;
  }

  for (const platform of PLATFORMS) {
    for (const tabHost of platform.tabHosts) {
      if (hostname === tabHost || hostname.endsWith(`.${tabHost}`)) {
        return platform.id;
      }
    }
  }
  return null;
}

function getDomainRank(domain, preferredDomains) {
  const normalized = typeof domain === "string" ? domain.trim().toLowerCase() : "";
  const idx = preferredDomains.indexOf(normalized);
  return idx === -1 ? Number.MAX_SAFE_INTEGER : idx;
}

function getExpiryScore(cookie) {
  if (typeof cookie.expirationDate !== "number" || Number.isNaN(cookie.expirationDate)) {
    return Number.MAX_SAFE_INTEGER;
  }
  return cookie.expirationDate;
}

function isHigherPriority(candidate, current, platform) {
  const candidateRank = getDomainRank(candidate.domain, platform.preferredDomains);
  const currentRank = getDomainRank(current.domain, platform.preferredDomains);
  if (candidateRank !== currentRank) {
    return candidateRank < currentRank;
  }

  const candidateRoot = candidate.path === "/";
  const currentRoot = current.path === "/";
  if (candidateRoot !== currentRoot) {
    return candidateRoot;
  }

  const candidateSecure = Boolean(candidate.secure);
  const currentSecure = Boolean(current.secure);
  if (candidateSecure !== currentSecure) {
    return candidateSecure;
  }

  return getExpiryScore(candidate) > getExpiryScore(current);
}

export function buildCookiePayload(platformId, rawCookies, nowMs = Date.now()) {
  const platform = getPlatformById(platformId);
  if (!platform) {
    throw new Error(`Unknown platform: ${platformId}`);
  }

  const list = Array.isArray(rawCookies) ? rawCookies : [];
  const selectedByName = new Map();

  for (const cookie of list) {
    if (!cookie || typeof cookie !== "object") {
      continue;
    }
    if (typeof cookie.name !== "string" || typeof cookie.value !== "string") {
      continue;
    }
    const name = cookie.name.trim();
    const value = cookie.value;
    if (name === "") {
      continue;
    }
    if (/[\t\r\n;]/.test(name) || /[\t\r\n]/.test(value)) {
      continue;
    }
    if (
      typeof cookie.expirationDate === "number" &&
      !Number.isNaN(cookie.expirationDate) &&
      cookie.expirationDate * 1000 <= nowMs
    ) {
      continue;
    }

    const normalized = { ...cookie, name, value };
    const existing = selectedByName.get(name);
    if (!existing || isHigherPriority(normalized, existing, platform)) {
      selectedByName.set(name, normalized);
    }
  }

  const pairs = [];
  for (const cookie of selectedByName.values()) {
    pairs.push([cookie.name, cookie.value]);
  }

  const keys = pairs.map(([name]) => name);
  const keySet = new Set(keys);
  const cookieHeader = pairs.map(([name, value]) => `${name}=${value}`).join("; ");

  const missingAll = platform.requiredAll.filter((key) => !keySet.has(key));
  const hasRequiredAny =
    platform.requiredAnyOf.length === 0 ||
    platform.requiredAnyOf.some((key) => keySet.has(key));
  const ready = pairs.length > 0 && missingAll.length === 0 && hasRequiredAny;

  let reason = null;
  if (!ready) {
    if (pairs.length === 0) {
      reason = "Tidak ada cookie di browser";
    } else if (missingAll.length > 0) {
      reason = `Belum login (butuh ${missingAll.join(", ")})`;
    } else {
      reason = `Belum login di ${platform.label} pada jendela ini`;
    }
  }

  return {
    platform: platformId,
    ready,
    count: pairs.length,
    keys,
    cookieHeader,
    missingAll,
    hasRequiredAny,
    reason,
  };
}
