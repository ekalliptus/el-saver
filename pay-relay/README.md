# EL-Saver Pay Relay

Tiny Android app for the MERCHANT's phone (yours). It turns DANA
money-in notifications into signed webhooks so the EL-Saver server can
auto-activate the matching pending premium order — no payment gateway
needed.

## How it works

```
DANA app notification ("Dana masuk Rp15.027")
  → NotificationListenerService (package id.dana)
  → parse unique whole-rupiah amount
  → POST {gross_amount, timestamp, signature} to
    https://api.ekalliptus.com/cookie-sync/premium/webhook
  → server matches a fresh (<48h) pending order by amount → license activated
```

Signature: HMAC-SHA256 over `"|<amount>|settlement|<unix-seconds>|<nonce>"` with the
same `WEBHOOK_SECRET` as the server (`/opt/anrsaver/.env` on the VPS).
Duplicate notifications of the same amount within 10 minutes are skipped.

Since 2.3 one notification goes to at most one server, because both use the
same DANA merchant account:

- A money-in from DANA that names QRIS and a single round amount in thousands
  (Rp 50.000, Rp 199.000) is a shop payment. It goes only to the ERP cashier
  (`https://erp-api.ekalliptus.com/api/public/qris/webhook`, signed with its own
  secret, `QRIS_WEBHOOK_SECRET` in `/opt/erp-ekalliptus/.env`), signed with the
  notification's own time so a replayed old notice cannot confirm a sale.
- Any other money-in with an amount that is not a round thousand is an
  EL-Saver order (price plus its suffix). It goes to EL-Saver as before.
- Anything else (other wallets, promo, balance, top-ups) is dropped.

The format of DANA's notification text was written from examples, not from a
captured merchant notice: if a shop payment does not confirm by itself, open
the app and read its log, then adjust `Merchant.accepts`.

## Setup (once, on the merchant phone)

1. Install the APK (built release, debug-signed).
2. Open "EL-Saver Pay Relay" → tap **1. Izinkan Akses Notifikasi** →
   enable it for this app.
3. Tap **2. Tes koneksi ERP (tanpa pembayaran)**: the log should show
   `ERP Rp0 -> 200 {"status":"ok","probe":true}`. It sends no amount, so
   nothing can be confirmed by it. The line above shows which secrets were
   built in: both must be ✓.
4. Keep the phone charged & connected; DANA notifications must be ON.

## Build (secret is NOT committed)

```
cd pay-relay
../android/gradlew.bat assembleRelease -PwebhookSecret=<value from /opt/anrsaver/.env> -PerpWebhookSecret=<QRIS_WEBHOOK_SECRET from /opt/erp-ekalliptus/.env>
```

Output: `app/build/outputs/apk/release/app-release.apk`.

## Notes

- The server side already supports this contract (amount-only matching,
  replay-protected timestamps); see `server/cookie_sync.py premium_webhook`.
- If amounts stop matching: webhook amount must equal a pending order's
  unique gross (whole rupiah, <48h old).

## Check the notification rule

```
cd pay-relay
javac -d build/check app/src/main/java/com/ekalliptus/payrelay/Merchant.java CheckMerchant.java && java -ea -cp build/check CheckMerchant
```

No output means every case passed. Add the real wording of a DANA merchant
notification there before loosening `Merchant.accepts`.
