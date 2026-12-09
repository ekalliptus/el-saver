import test from "node:test";
import assert from "node:assert/strict";

import {
  PLATFORMS,
  buildCookiePayload,
  detectPlatformFromUrl,
  getPlatformById,
} from "../lib/cookie-format.js";

const NOW_MS = 1_800_000_000_000;
const FUTURE_EXP = 1_900_000_000;
const PAST_EXP = 1_700_000_000;

test("PLATFORMS matches all six supported backend platforms", () => {
  assert.deepEqual(
    PLATFORMS.map((p) => p.id),
    ["youtube", "instagram", "facebook", "twitter", "bilibili", "tiktok"],
  );
  assert.ok(getPlatformById("youtube"));
  assert.equal(getPlatformById("threads"), null);
});

test("buildCookiePayload rejects unknown platform", () => {
  assert.throws(() => buildCookiePayload("unknown", [], NOW_MS), {
    message: /Unknown platform: unknown/,
  });
});

test("buildCookiePayload keeps HttpOnly session cookies and filters expired or invalid entries", () => {
  const payload = buildCookiePayload(
    "instagram",
    [
      null,
      { name: "  ", value: "abc", domain: ".instagram.com", expirationDate: FUTURE_EXP },
      { name: "expired", value: "1", domain: ".instagram.com", expirationDate: PAST_EXP },
      { name: "bad\nname", value: "x", domain: ".instagram.com", expirationDate: FUTURE_EXP },
      { name: "badval", value: "a\tb", domain: ".instagram.com", expirationDate: FUTURE_EXP },
      { name: "semi;col", value: "x", domain: ".instagram.com", expirationDate: FUTURE_EXP },
      {
        name: "sessionid",
        value: "sess123",
        domain: ".instagram.com",
        httpOnly: true,
        secure: true,
        path: "/",
      },
      {
        name: "ds_user_id",
        value: "9988",
        domain: ".instagram.com",
        httpOnly: false,
        secure: true,
        path: "/",
        expirationDate: FUTURE_EXP,
      },
      {
        name: "csrftoken",
        value: "csrf77",
        domain: ".instagram.com",
        path: "/",
        expirationDate: FUTURE_EXP,
      },
    ],
    NOW_MS,
  );

  assert.equal(payload.ready, true);
  assert.equal(payload.reason, null);
  assert.equal(payload.count, 3);
  assert.deepEqual(payload.keys, ["sessionid", "ds_user_id", "csrftoken"]);
  assert.equal(
    payload.cookieHeader,
    "sessionid=sess123; ds_user_id=9988; csrftoken=csrf77",
  );
});

test("buildCookiePayload resolves duplicate cookie names deterministically by domain, path, secure, and expiry", () => {
  const yt = buildCookiePayload(
    "youtube",
    [
      {
        name: "SID",
        value: "from-studio",
        domain: "studio.youtube.com",
        path: "/",
        secure: true,
        expirationDate: FUTURE_EXP + 500,
      },
      {
        name: "SID",
        value: "from-music",
        domain: "music.youtube.com",
        path: "/",
        secure: true,
        expirationDate: FUTURE_EXP + 500,
      },
      {
        name: "SID",
        value: "from-root-dot",
        domain: ".youtube.com",
        path: "/",
        secure: true,
        expirationDate: FUTURE_EXP,
      },
      {
        name: "PREF",
        value: "nonroot",
        domain: ".youtube.com",
        path: "/watch",
        secure: true,
        expirationDate: FUTURE_EXP + 999,
      },
      {
        name: "PREF",
        value: "root-insecure",
        domain: ".youtube.com",
        path: "/",
        secure: false,
        expirationDate: FUTURE_EXP,
      },
      {
        name: "PREF",
        value: "root-secure",
        domain: ".youtube.com",
        path: "/",
        secure: true,
        expirationDate: FUTURE_EXP,
      },
      {
        name: "SAPISID",
        value: "older",
        domain: ".youtube.com",
        path: "/",
        secure: true,
        expirationDate: FUTURE_EXP,
      },
      {
        name: "SAPISID",
        value: "newer",
        domain: ".youtube.com",
        path: "/",
        secure: true,
        expirationDate: FUTURE_EXP + 200,
      },
    ],
    NOW_MS,
  );

  assert.equal(yt.ready, true);
  assert.equal(
    yt.cookieHeader,
    "SID=from-root-dot; PREF=root-secure; SAPISID=newer",
  );

  const twitter = buildCookiePayload(
    "twitter",
    [
      { name: "auth_token", value: "tw", domain: ".twitter.com", path: "/", secure: true },
      { name: "auth_token", value: "x", domain: ".x.com", path: "/", secure: true },
    ],
    NOW_MS,
  );
  assert.equal(twitter.ready, true);
  assert.equal(twitter.cookieHeader, "auth_token=x");

  const bilibili = buildCookiePayload(
    "bilibili",
    [
      { name: "SESSDATA", value: "intl", domain: ".biliintl.com", path: "/", secure: true },
      { name: "SESSDATA", value: "tv", domain: ".bilibili.tv", path: "/", secure: true },
    ],
    NOW_MS,
  );
  assert.equal(bilibili.ready, true);
  assert.equal(bilibili.cookieHeader, "SESSDATA=tv");
});

test("buildCookiePayload validates readiness rules across all platforms", () => {
  const emptyIg = buildCookiePayload("instagram", [], NOW_MS);
  assert.equal(emptyIg.ready, false);
  assert.equal(emptyIg.reason, "Tidak ada cookie di browser");

  const partialIg = buildCookiePayload(
    "instagram",
    [{ name: "csrftoken", value: "c", domain: ".instagram.com" }],
    NOW_MS,
  );
  assert.equal(partialIg.ready, false);
  assert.deepEqual(partialIg.missingAll, ["sessionid", "ds_user_id"]);
  assert.equal(partialIg.reason, "Belum login (butuh sessionid, ds_user_id)");

  const anonYt = buildCookiePayload(
    "youtube",
    [{ name: "VISITOR_INFO1_LIVE", value: "v1", domain: ".youtube.com" }],
    NOW_MS,
  );
  assert.equal(anonYt.ready, false);
  assert.equal(anonYt.hasRequiredAny, false);
  assert.equal(anonYt.reason, "Belum login di YouTube & YT Music pada jendela ini");

  const fbOk = buildCookiePayload(
    "facebook",
    [
      { name: "c_user", value: "1001", domain: ".facebook.com" },
      { name: "xs", value: "secret", domain: ".facebook.com", httpOnly: true },
    ],
    NOW_MS,
  );
  assert.equal(fbOk.ready, true);

  const tiktokNoLogin = buildCookiePayload(
    "tiktok",
    [{ name: "ttwid", value: "anon", domain: ".tiktok.com" }],
    NOW_MS,
  );
  assert.equal(tiktokNoLogin.ready, false);

  const tiktokOk = buildCookiePayload(
    "tiktok",
    [{ name: "sessionid", value: "tk", domain: ".tiktok.com" }],
    NOW_MS,
  );
  assert.equal(tiktokOk.ready, true);
});

test("detectPlatformFromUrl detects supported domains and ignores internal URLs", () => {
  assert.equal(detectPlatformFromUrl("https://www.youtube.com/watch?v=1"), "youtube");
  assert.equal(detectPlatformFromUrl("https://music.youtube.com/watch?v=1"), "youtube");
  assert.equal(detectPlatformFromUrl("https://youtu.be/dQw4w9WgXcQ"), "youtube");
  assert.equal(detectPlatformFromUrl("https://www.instagram.com/reel/abc"), "instagram");
  assert.equal(detectPlatformFromUrl("https://fb.watch/xyz"), "facebook");
  assert.equal(detectPlatformFromUrl("https://x.com/home"), "twitter");
  assert.equal(detectPlatformFromUrl("https://twitter.com/user"), "twitter");
  assert.equal(detectPlatformFromUrl("https://www.bilibili.tv/en"), "bilibili");
  assert.equal(detectPlatformFromUrl("https://www.biliintl.com/en"), "bilibili");
  assert.equal(detectPlatformFromUrl("https://www.tiktok.com/@user"), "tiktok");
  assert.equal(detectPlatformFromUrl("https://saver.ekalliptus.com/"), null);
  assert.equal(detectPlatformFromUrl("chrome://extensions"), null);
  assert.equal(detectPlatformFromUrl("not-a-url"), null);
});
