# EL-Saver Backend Architecture: Laravel (Control Plane) + Rust/Axum (Media Worker)

Dokumen ini mendefinisikan arsitektur migrasi backend **EL-Saver** dari dua layanan Python (`server/cookie_sync.py` dan `server/ytdlp_api.py` + penyimpanan JSON) menjadi:

1. **Laravel Control Plane + PostgreSQL** (`127.0.0.1:9005`, menggantikan `server/cookie_sync.py` dan `*.json`)
2. **Rust / Axum Media Worker** (`server/rust-media/`, `127.0.0.1:9002`, menggantikan `server/ytdlp_api.py`)
3. **Cobalt Container** (`127.0.0.1:9000`, Docker `ghcr.io/imputnet/cobalt:11`, tetap dipertahankan)

Seluruh perubahan backend mempertahankan **100% kompatibilitas kontrak API** di balik Caddy (`https://api.ekalliptus.com`), sehingga aplikasi Flutter mobile (`el-saver` v1.14.x) dan web Next.js (`el-saver-web`) tetap berjalan tanpa modifikasi klien saat cutover.

---

## 1. Diagram Arsitektur & Peta Layanan

```mermaid
flowchart LR
    Mobile["Flutter App (el-saver)"] --> CF["Cloudflare Edge"]
    Web["Next.js Web (el-saver-web)"] --> CF
    Relay["Payment Webhook / Admin Console"] --> CF

    CF --> Caddy["Caddy Reverse Proxy (api.ekalliptus.com)"]

    Caddy -->|"/cookie-sync/*"| Laravel["Laravel API + Octane/PHP-FPM (127.0.0.1:9005)"]
    Caddy -->|"/ytdlp/*"| Rust["Rust/Axum el-saver-media (127.0.0.1:9002)"]
    Caddy -->|"/*"| Cobalt["Cobalt Docker (127.0.0.1:9000)"]

    Laravel --> PG[("PostgreSQL 16")]
    Laravel -->|"Atomic 0600 write"| CookiesJSON["/opt/anrsaver/cookies.json"]
    Laravel -->|"Atomic 0600 Netscape *.txt"| CookieDir["/opt/anrsaver/cookies/"]
    Laravel -->|"docker restart cobalt"| Cobalt

    CookiesJSON -.->|"read-only mount"| Cobalt
    CookieDir -.->|"--cookies"| Rust
    Rust -->|"yt-dlp + ffmpeg + deno"| Downloads["/opt/anrsaver/downloads"]
```

### Pembagian Tanggung Jawab

| Komponen | Bahasa / Runtime | Port Lokal | Prefix Publik Caddy | Tanggung Jawab |
| --- | --- | --- | --- | --- |
| **Control Plane** | PHP 8.3/8.4 + Laravel 11/12 + PostgreSQL 16 | `127.0.0.1:9005` | `/cookie-sync/*` | Paket premium, order QRIS dinamis, webhook HMAC-SHA256, redeem/verify/trial lisensi, sinkronisasi cookies (`cookies.json` + Netscape `*.txt`), restart Cobalt, endpoint & audit log admin |
| **Media Worker** | Rust (`el-saver-media`, Axum + Tokio + Reqwest) | `127.0.0.1:9002` | `/ytdlp/*` | Validasi SSRF/DNS publik, rate limiting per IP, ekstraktor Threads publik, orkestrasi `yt-dlp`/FFmpeg/Deno, streaming `/files/{filename}` |
| **Cobalt Core** | Docker (`ghcr.io/imputnet/cobalt:11`) | `127.0.0.1:9000` | `/*` | Ekstraksi media utama untuk platform yang didukung Cobalt |

---

## 2. Skema PostgreSQL & Migrasi Laravel

Menggantikan penyimpanan file JSON (`premium-licenses.json`, `premium-orders.json`, `admin-log.json`) dengan transaksi PostgreSQL ACID dan row-level locking (`->lockForUpdate()`).

### 2.1 DDL PostgreSQL Referensi

```sql
CREATE TABLE packages (
    id              VARCHAR(32) PRIMARY KEY, -- 'monthly', 'yearly', 'lifetime'
    name            VARCHAR(120) NOT NULL,
    price           INTEGER NOT NULL CHECK (price > 0),
    days            INTEGER NULL CHECK (days IS NULL OR days > 0),
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order      SMALLINT NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE licenses (
    license_key     VARCHAR(19) PRIMARY KEY, -- format: ELS-XXXX-XXXX-XXXX
    device_id       VARCHAR(64) NULL,
    redeemed_at     TIMESTAMPTZ NULL,
    expires_at      TIMESTAMPTZ NULL,
    days            INTEGER NULL CHECK (days IS NULL OR days > 0),
    tag             VARCHAR(32) NULL,        -- 'trial' untuk lisensi trial
    source          VARCHAR(32) NULL,        -- 'trial' | 'order' | 'manual'
    note            VARCHAR(200) NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_license_key_format
        CHECK (license_key ~ '^ELS-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$'),
    CONSTRAINT chk_license_device_id_format
        CHECK (device_id IS NULL OR device_id ~ '^[a-f0-9]{8,64}$')
);

CREATE INDEX idx_licenses_device_id ON licenses (device_id) WHERE device_id IS NOT NULL;
CREATE INDEX idx_licenses_tag_device ON licenses (tag, device_id) WHERE tag IS NOT NULL;
CREATE INDEX idx_licenses_redeemed_at ON licenses (redeemed_at DESC NULLS LAST);

CREATE TABLE orders (
    order_id        VARCHAR(32) PRIMARY KEY, -- 16-char hex UUID prefix dari app
    device_id       VARCHAR(64) NOT NULL,
    package_id      VARCHAR(32) NOT NULL REFERENCES packages(id),
    price           INTEGER NOT NULL CHECK (price > 0),
    gross_amount    BIGINT NOT NULL CHECK (gross_amount > 0),
    status          VARCHAR(16) NOT NULL CHECK (status IN ('pending', 'paid', 'cancelled')),
    license_key     VARCHAR(19) NULL REFERENCES licenses(license_key) ON DELETE SET NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    paid_at         TIMESTAMPTZ NULL,
    cancelled_at    TIMESTAMPTZ NULL,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_order_device_id_format CHECK (device_id ~ '^[a-f0-9]{8,64}$')
);

CREATE INDEX idx_orders_device_pending ON orders (device_id, created_at DESC)
    WHERE status = 'pending';
CREATE INDEX idx_orders_device_created ON orders (device_id, created_at DESC);
CREATE INDEX idx_orders_pending_amount ON orders (gross_amount, created_at DESC)
    WHERE status = 'pending';
CREATE INDEX idx_orders_status_created ON orders (status, created_at DESC);

CREATE TABLE platform_cookies (
    platform        VARCHAR(32) PRIMARY KEY, -- youtube, instagram, twitter, facebook, bilibili, tiktok
    cookie_payload  TEXT NOT NULL,           -- dienkripsi di Laravel Model cast ('encrypted')
    cookie_keys     JSONB NOT NULL DEFAULT '[]'::jsonb,
    synced_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE admin_logs (
    id              BIGSERIAL PRIMARY KEY,
    ts              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    action          VARCHAR(64) NOT NULL,
    detail          VARCHAR(280) NULL
);

CREATE INDEX idx_admin_logs_ts ON admin_logs (ts DESC);
```

### 2.2 Seed Paket Bawaan (`packages`)

Cocok 1:1 dengan `PREMIUM_PACKAGES` pada `server/cookie_sync.py`:

- `monthly`: `name = 'Premium 1 Bulan'`, `price = 6000`, `days = 30`, `sort_order = 1`
- `yearly`: `name = 'Premium 1 Tahun'`, `price = 20000`, `days = 365`, `sort_order = 2`
- `lifetime`: `name = 'Premium Selamanya'`, `price = 39000`, `days = NULL`, `sort_order = 3`

### 2.3 Konkurensi Pengganti `_json_lock`

Semua operasi mutasi (`redeem`, `verify` rebinding, `trial`, `order`, `order/cancel`, `admin/confirm`, `webhook`, `license/create|revoke|delete`) dijalankan di dalam `DB::transaction(...)`:

- **`/premium/order`:** Lock seluruh baris `orders` dengan `WHERE device_id = ? AND status = 'pending'` menggunakan `lockForUpdate()`, jalankan sweep pending kedaluwarsa (`created_at < NOW() - INTERVAL '24 hours'`), hitung jumlah pending (maks `3` -> HTTP `429`), buat `licenses` cadangan (`device_id = NULL`) dan `orders` baru.
- **`/premium/webhook` & `/premium/admin/confirm`:** Lock baris `orders` terkait (`lockForUpdate()`), cek idempotensi (`status === 'paid'`), lock baris `licenses`, bind `device_id`, set `redeemed_at` dan `expires_at` (`NOW()->startOfSecond()->addDays($pkg->days)` atau `NULL`), lalu update order `paid`.

---

## 3. Spesifikasi Kontrak API 1:1 (19+ Endpoint)

Seluruh route berikut disajikan di root app Laravel dan diekspos Caddy lewat `handle_path /cookie-sync/*` (yang men-strip prefix `/cookie-sync`). Autentikasi `X-Api-Key` wajib mengembalikan HTTP `401` `{"detail": "Invalid API key"}` memakai `hash_equals` (bukan Laravel validation `422`). Error rate limit mengembalikan HTTP `429` `{"detail": "Terlalu banyak permintaan, coba lagi nanti"}`.

### 3.1 Middleware & Rate Limit Buckets

| Middleware | Aturan | Response Gagal |
| --- | --- | --- |
| `VerifyApiKey` | Bandingkan header `X-Api-Key` via `hash_equals(..., config('elsaver.api_key'))` | `401 {"detail": "Invalid API key"}` |
| `VerifyAdminKey` | Bandingkan field JSON `admin_key` via `hash_equals(..., config('elsaver.admin_key'))` | `403 {"detail": "Admin key salah"}` |
| `VerifyWebhookSignature` | HMAC-SHA256 atas `"{$orderId}\|{$grossAmount}"` atau `"{$orderId}\|{$grossAmount}\|{$timestamp}"` (`±300s`) | `403 {"detail": "..."}` / `503` jika secret kosong |
| `RateLimiter` | Trusted proxies Cloudflare + localhost Caddy; bucket per IP | `429 {"detail": "Terlalu banyak permintaan, coba lagi nanti"}` |

### 3.2 Tabel Endpoint Lengkap

| Method & Path | Auth | Rate Limit | Request / Perilaku | Response & Status Penting |
| --- | --- | --- | --- | --- |
| `GET /health` | Publik | - | Cek eksistensi `COOKIE_PATH` & koneksi PostgreSQL | `200 {"status": "ok", "cookie_store_exists": bool}` |
| `POST /cookies` | `X-Api-Key` | `cookies-write` (`10/60s`) | Validasi platform (`youtube, instagram, twitter, facebook, bilibili, tiktok`), key wajib (`instagram`: `sessionid, ds_user_id`; `facebook`: `c_user, xs`), tolak karakter `\t\r\n`; simpan ke DB + tulis atomik `cookies.json` (`0600`) + `cookies/{platform}.txt` Netscape (`0600`) + restart Cobalt | `200 {"status": "ok", "platform", "synced_at", "cobalt_restarted": bool}` (`400` jika invalid) |
| `GET /cookies` | `X-Api-Key` | - | Baca status cookie per platform | `200 {"platforms": {platform: {"has_cookies", "cookie_count", "cookie_keys"}}}` |
| `DELETE /cookies/{platform}` | `X-Api-Key` | `cookies-write` (`10/60s`) | Hapus dari DB, `cookies.json`, `{platform}.txt`, restart Cobalt jika ada | `200 {"status": "ok", "platform", "deleted": true}` (`400` unknown platform) |
| `POST /restart-cobalt` | `X-Api-Key` | - | Jalankan `docker restart $COBALT_CONTAINER` (timeout 30s) | `200 {"status": "ok", "restarted": bool}` |
| `GET /premium/packages` | Publik | - | Daftar paket aktif urut `sort_order` | `200 {"packages": [{"id", "name", "price", "days"}]}` |
| `POST /premium/redeem` | `X-Api-Key` | `premium-redeem` (`10/60s`) | `{key, device_id, legacy_device_id?}`. Validasi regex `ELS-XXXX-XXXX-XXXX` & `^[a-f0-9]{8,64}$`. Bind ke `device_id` jika unbound / cocok `device_id` / cocok `legacy_device_id`; set `expires_at` jika `days` terisi & belum punya `expires_at` | `200 {"status": "ok", "premium": true}` (`400`, `404`, `409`) |
| `POST /premium/verify` | `X-Api-Key` | - | `{device_id, legacy_device_id?}`. Cek lisensi aktif untuk `device_id`; jika tidak ada dan `legacy_device_id` cocok lisensi aktif, migrasikan `device_id` ke ID baru dalam transaksi | `200 {"premium": bool}` (`400` device_id invalid) |
| `POST /premium/trial` | `X-Api-Key` | `premium-trial` (`5/300s`) | `{device_id, legacy_device_id?}`. Idempoten per perangkat (`tag='trial'`, 3 hari); rebind jika cocok `legacy_device_id` | `200 {"trial_key", "status": "unbound\|active\|expired", "expires_at"}` |
| `POST /premium/order` | `X-Api-Key` | `premium-order` (`5/60s`) | `{device_id, package_id}`. Sweep pending >24j; cap 3 pending/device (`429`); generate `order_id` 16 hex; `suffix = (hexdec(substr($orderId, 0, 4)) % 99) + 1`; `gross_amount = str($price + $suffix)`; konversi `STATIC_QRIS` -> dinamis; cadangkan license unbound | `200 {"order_id", "package_id", "package_name", "price", "gross_amount", "qris", "payment_info"}` (`400`, `429`, `503`) |
| `GET /premium/order/{order_id}` | `X-Api-Key` | - | Status order + regenerasi deterministik `qris` dari `STATIC_QRIS` & `gross_amount`. Jika `paid`, sertakan `license_key` & `expires_at` | `200 {...}` (`404` jika tidak ada) |
| `POST /premium/orders/history` | `X-Api-Key` | `premium-history` (`20/60s`) | `{device_id}`. Maks 50 order terbaru milik perangkat | `200 {"orders": [...]}` |
| `POST /premium/order/cancel` | `X-Api-Key` | `premium-cancel` (`20/60s`) | `{device_id, order_id}`. Hanya pemilik `device_id` (`403` jika bukan). Jika `pending`, ubah `cancelled` + hapus license cadangan | `200 {"status": "ok", "cancelled": true}` atau `{"status": "ok", "already": "..."}` |
| `POST /premium/webhook` | `HMAC-SHA256` | `premium-webhook` (`60/60s`) | `{order_id?, gross_amount?, status="settlement", timestamp?, signature}`. Jika status bukan `{settlement, paid, success}` -> `200 {"status": "ignored", "reason"}`. Match by `order_id` (tolak `409` jika amount bertentangan) atau fallback pending fresh `<48h` dengan `gross_amount` sama. Aktifkan lisensi & tandai `paid` | `200 {"status": "ok", "paid": true, "order_id"}` / `already_paid: true` (`403`, `404`, `409`, `503`) |
| `POST /premium/admin/confirm` | `admin_key` | `premium-admin` (`30/60s`) | `{admin_key, order_id}`. Aktivasi manual order pending | `200 {"status": "ok", "paid": true}` / `already_paid: true` (`403`, `404`) |
| `POST /premium/admin/orders` | `admin_key` | `premium-admin` (`30/60s`) | `{admin_key}`. Daftar ringkas order `pending` | `200 {"pending": [{"order_id", "package_id", "price", "created_at"}]}` |
| `POST /premium/admin/orders/all` | `admin_key` | `premium-admin-read` (`120/60s`) | `{admin_key, status?, limit=200}` (`limit` di-clamp `1..500`). Kembalikan list order + `summary` (`total`, `pending`, `paid`, `cancelled`, `paid_today`, `revenue_today`, `paid_7d`, `revenue_7d`, `paid_30d`, `revenue_30d`) berbasis agregasi SQL UTC | `200 {"orders": [...], "summary": {...}}` |
| `POST /premium/admin/licenses` | `admin_key` | `premium-admin-read` (`120/60s`) | `{admin_key, status="all"}` (`all\|bound\|unbound\|active\|expired`) | `200 {"licenses": [...], "total": int}` |
| `POST /premium/admin/license/create` | `admin_key` | `premium-admin` (`30/60s`) | `{admin_key, days?, note?}`. Validasi `days in {null, 30, 365}`, `note <= 200` char | `200 {"key", "days", "note"}` |
| `POST /premium/admin/license/revoke` | `admin_key` | `premium-admin` (`30/60s`) | `{admin_key, key}`. Reset `device_id = NULL`, `redeemed_at = NULL`, `expires_at = NULL` | `200 {"status": "ok", "key", "unbound": true}` (`400`, `404`) |
| `POST /premium/admin/license/delete` | `admin_key` | `premium-admin` (`30/60s`) | `{admin_key, key}`. Hapus baris lisensi | `200 {"status": "ok", "key", "deleted": true}` (`404`) |
| `POST /premium/admin/log` | `admin_key` | `premium-admin` (`60/60s`) | `{admin_key, action, detail?}`. Validasi `action` `1..64`, `detail <= 280` | `200 {"status": "ok"}` |
| `POST /premium/admin/log/list` | `admin_key` | `premium-admin-read` (`120/60s`) | `{admin_key, limit=50}` (clamp `1..200`), urutan terbaru dulu | `200 {"entries": [{"ts", "action", "detail"}]}` |

Catatan perilaku penting: di `POST /premium/webhook`, `gross_amount` JSON dikirim sebagai string angka (misal `"6042"` atau `"6042.00"`). Simpan di DB sebagai `BIGINT` (atau `NUMERIC`) dan samakan perbandingan desimal `Decimal("5000.5") == Decimal("5000.50")` (`bccomp`), serta kembalikan `gross_amount` sebagai string di JSON agar konsisten dengan `cookie_sync.py`.

---

## 4. Spesifikasi Layanan Inti Laravel

Struktur folder target ketika Laravel di-scaffold: `server/laravel-api/`.

### 4.1 `App\Services\QrisService`
- **`crc16(string $payload): string`**: Implementasi CRC-16/CCITT-FALSE (`init 0xFFFF`, `poly 0x1021`), return `strtoupper(sprintf('%04X', $crc))`.
- **`tlvParse(string $qris): array`**: Parse berurutan `tag (2 digit) + length (2 digit) + value`. Lempar `InvalidArgumentException('Malformed QRIS payload')` jika panjang/digit tidak valid.
- **`toDynamic(string $staticQris, string $amount): string`**:
  1. Hapus tag `63` (CRC lama).
  2. Ubah tag `01` menjadi `'12'` (dynamic).
  3. Sisipkan `('54', $amount)` tepat setelah tag `53` (atau ganti tag `54` yang ada; fallback sebelum tag `58` jika `53` tidak ditemukan).
  4. Bangun kembali TLV, append `'6304'`, lalu append `crc16($body . '6304')`.
- **`uniqueSuffix(string $orderId): int`**: `(hexdec(substr($orderId, 0, 4)) % 99) + 1`.

### 4.2 `App\Services\CookieSyncService`
- **`writeAtomic(string $path, string $contents): void`**: Tulis ke `{path}.{pid}.{uniqid}.tmp`, `chmod 0600`, lalu `rename()` atomik agar Cobalt maupun Rust/yt-dlp tidak pernah membaca file terpotong.
- **`syncToDiskAndCobalt(bool $restartCobalt = true): bool`**:
  1. Rebuild `/opt/anrsaver/cookies.json` format `{platform: [cookieString]}` (`JSON_PRETTY_PRINT`).
  2. Tulis Netscape file `/opt/anrsaver/cookies/{platform}.txt` dengan domain map:
     - `youtube -> .youtube.com`
     - `instagram -> .instagram.com`
     - `twitter -> .twitter.com`
     - `facebook -> .facebook.com`
     - `bilibili -> .bilibili.tv`
     - `tiktok -> .tiktok.com`
  3. Hapus `{platform}.txt` saat `DELETE /cookies/{platform}`.
  4. Jalankan `Process::timeout(30)->run(['docker', 'restart', config('elsaver.cobalt_container')])` (dengan user service memiliki `SupplementaryGroups=docker`).

### 4.3 `App\Services\LicenseService` & `App\Services\OrderService`
- Pembangkit kunci lisensi unik `ELS-XXXX-XXXX-XXXX` dari `bin2hex(random_bytes(6))` (uppercase, retry pada collision PK PostgreSQL).
- Helper `status(License $lic): string` (`unbound` | `active` | `expired`).
- Scheduler Laravel (`routes/console.php`): jalankan sweep order pending >24 jam setiap 1 jam sebagai pelapis selain sweep on-demand di `/premium/order`.

---

## 5. Impor Satu Kali JSON -> PostgreSQL (`php artisan elsaver:import-json`)

Command Artisan idempoten untuk memigrasikan data produksi eksisting tanpa kehilangan lisensi atau order aktif:

1. **Flag:** `--dir=/opt/anrsaver` `--dry-run`
2. **Langkah:**
   - Validasi & backup timestamped seluruh file sumber (`premium-licenses.json`, `premium-orders.json`, `admin-log.json`, `cookies.json`).
   - Seed `packages` (`monthly`, `yearly`, `lifetime`).
   - Upsert `licenses` dari `premium-licenses.json` (menormalkan timestamp naive menjadi UTC).
   - Upsert `orders` dari `premium-orders.json` (parsing `gross_amount` string -> `BIGINT` bulat; mempertahankan `status`, `created_at`, `paid_at`, `cancelled_at`).
   - Insert `admin_logs` dari `admin-log.json` (berdasarkan `ts + action + detail` untuk mencegah duplikat jika dijalankan ulang).
   - Upsert `platform_cookies` dari `cookies.json`.
   - Cetak ringkasan verifikasi jumlah baris: `JSON count == PostgreSQL count` untuk setiap tabel, dan gagalkan command dengan exit non-zero jika ada mismatch atau format tidak valid.

---

## 6. Rencana Cutover & Rollback Zero-Downtime di `elsaver-vps`

Urutan eksekusi disarankan **bertahap per layanan** agar risiko terisolasi dan rollback bisa dilakukan dalam hitungan detik:

### Fase A: Cutover Rust Media Worker (`ytdlp_api.py` -> `el-saver-media`)
1. Build binary release untuk arsitektur VPS (`cargo build --release`), install ke `/opt/anrsaver/bin/el-saver-media`.
2. Jalankan unit canary pada port sementara `127.0.0.1:9003` (`EnvironmentFile=/opt/anrsaver/.env`).
3. Verifikasi lokal di VPS:
   - `GET http://127.0.0.1:9003/health` -> `ytdlp_version` valid (`yt-dlp` & `deno` ditemukan di `PATH`).
   - `POST /info` & `POST /download` (YouTube + non-YouTube + Threads).
4. Ubah `server/Caddyfile` sementara `handle_path /ytdlp/* { reverse_proxy 127.0.0.1:9003 }`, jalankan `caddy reload`.
5. Pantau log `journalctl -u ytdlp-rust -f` dan trafik aplikasi; bila stabil, hentikan `ytdlp-api.service`, pindahkan systemd Rust ke `127.0.0.1:9002` memakai `server/rust-media/ytdlp-rust.service`, kembalikan `Caddyfile` ke `:9002`, reload Caddy.
6. **Rollback Rust (<10 detik):** arahkan kembali Caddy ke `:9002` dan `systemctl start ytdlp-api`.

### Fase B: Cutover Laravel Control Plane (`cookie_sync.py` -> Laravel + PostgreSQL)
1. Siapkan PostgreSQL 16 + database `elsaver` + role terdedikasi (`elsaver_app`) dengan password acak di `/opt/anrsaver/.env`.
2. Deploy `server/laravel-api/`, jalankan `php artisan migrate --force`, jalankan `php artisan elsaver:import-json --dry-run` lalu import aktual.
3. Jalankan Laravel pada port canary `127.0.0.1:9006` (Octane FrankenPHP/Swoole atau PHP-FPM + Nginx/Caddy local listener), dengan `User=anrsaver` dan `SupplementaryGroups=docker` agar `COOKIE_PATH`, `COOKIE_DIR`, dan `docker restart cobalt` tetap berfungsi identik.
4. Uji endpoint kritikal terhadap staging/canary port `:9006`: `/health`, `/premium/packages`, `/premium/verify`, `/premium/order` + CRC QRIS.
5. Sebelum flip Caddy ke `:9006`, hentikan penulisan baru sesaat (`systemctl stop cookie-sync`, ~1-2 detik), jalankan delta `elsaver:import-json` ulang untuk menangkap transaksi detik terakhir, arahkan Caddy `/cookie-sync/*` ke `:9006` (atau pindahkan Laravel ke `:9005`), reload Caddy.
6. **Rollback Laravel (<10 detik):** bila ditemukan anomali pasca-cutover sebelum order baru masuk, revert Caddy `/cookie-sync/*` dan nyalakan kembali `cookie-sync.service`.

---

## 7. Matriks Downloader Per-Platform & Tuning Produksi

Alur ekstraksi di aplikasi Flutter (`el-saver`) terhubung dengan tiga layanan backend secara komplementer:

| Platform / Mode | Ekstraktor Utama | Fallback / Cookie & Catatan Teknis |
| --- | --- | --- |
| **YouTube & `youtu.be` / `youtube-nocookie.com`** | Rust `el-saver-media` (`/info` -> `/download`) | `deno` di `PATH` untuk EJS n-challenge; selalu server-side merge MP4 (`/files/{filename}` dengan HTTP `Range`) karena URL `googlevideo` terkunci ke IP server; Cobalt backup |
| **YouTube Music (`music.youtube.com`)** | Rust `el-saver-media` | Berbagi cookie `youtube.txt` yang disinkronkan Laravel |
| **Audio MP3 (`mode: "audio"`)** | Rust `el-saver-media` (`/download`) | Ekstraksi server-side FFmpeg MP3 (`--audio-quality 0`), serve via `/files/*.mp3` |
| **Instagram Posts & Reels** | Cobalt (`cookies.json`) -> Rust | Cookie `instagram` (`sessionid`, `ds_user_id`) disinkronkan Laravel; pesan *Please wait a few minutes* diklasifikasikan `temporarily-unavailable` |
| **Instagram / Facebook Stories** | Rust `el-saver-media` | Mengutamakan Rust `--cookies` saat path `/stories/` atau `facebook.com/share` terdeteksi |
| **Threads (`threads.net` / `threads.com`)** | Rust public HTML extractor | Ekstraksi publik 2 MiB capped tanpa cookie; jika private/timeout kembali `temporarily-unavailable` |
| **TikTok / Douyin** | TikWM -> Cobalt -> Rust | TikTok menggunakan `tiktok.txt` di Rust sebagai fallback watermark-free/server |
| **Twitter/X, Facebook, Bilibili Global (`biliintl.com`, `b23.tv`)** | Cobalt (`cookies.json`) -> Rust | Bila URL direct dari Rust berupa manifest `.m3u8` / `.mpd`, worker otomatis fallback ke server-side remux MP4 agar validasi file di mobile tidak gagal |

### Pengamanan & Skalabilitas Produksi Baru
- **PostgreSQL Unix Socket + Kernel SSRF Firewall:** Unit systemd `anrsaver-ssrf-guard.service` memblokir trafik keluar `uid=anrsaver` ke `127.0.0.0/8`. Oleh karena itu, konfigurasi produksi Laravel wajib memakai `DB_HOST=/var/run/postgresql` (Unix domain socket) agar koneksi DB bebas hambatan tanpa membuka akses loopback TCP.
- **Runtime PHP-FPM + Scheduler:** Gunakan [php-fpm-elsaver.conf](file:///C:/dev/el-saver/server/laravel-api/php-fpm-elsaver.conf), [Caddyfile.laravel-rust.example](file:///C:/dev/el-saver/server/Caddyfile.laravel-rust.example), dan [laravel-api.service](file:///C:/dev/el-saver/server/laravel-api/laravel-api.service) (`schedule:work` untuk sweep order kedaluwarsa tiap jam) plus systemd override `SupplementaryGroups=docker` pada unit `php8.4-fpm.service`.
- **Backpressure & Resource Cap Worker Rust:** [ytdlp-rust.service](file:///C:/dev/el-saver/server/rust-media/ytdlp-rust.service) membatasi subprocess konkuren (`MAX_CONCURRENT_INFO=8`, `MAX_CONCURRENT_DOWNLOADS=4`), cache metadata `/info` ber-TTL (`INFO_CACHE_TTL_SECS=120`), auto-sweep file `/downloads` tiap 5 menit (`DOWNLOAD_TTL_SECS=3600`), serta mendukung HTTP `Range` (`206 Partial Content`) pada `/files/{filename}`.

---

## 8. Checklist Setup Lokal Berikutnya

1. Untuk menjalankan & mengembangkan Laravel di mesin lokal secara permanen (opsional di luar scratch runner): pasang **PHP 8.3/8.4** (`pdo_pgsql`, `mbstring`, `openssl`, `bcmath`, `curl`), **Composer**, dan **PostgreSQL 16**.
2. Pada saat deployment ke `elsaver-vps`, jalankan `php artisan migrate --force`, `php artisan elsaver:import-json --dir=/opt/anrsaver --sync-files`, dan uji `GET /ytdlp/health` + `GET /cookie-sync/health` sebelum flip penuh di Caddy.

