# EL-Saver Laravel Control Plane (`laravel-api`)

Drop-in Laravel + PostgreSQL replacement for `server/cookie_sync.py` designed to sit behind Caddy on `127.0.0.1:9005` (`/cookie-sync/*`).

## Parity Guarantees

- **Root routes** (`apiPrefix: ''` matching Caddy `handle_path /cookie-sync/*`):
  - Cookies & Cobalt: `POST /cookies`, `GET /cookies`, `DELETE /cookies/{platform}`, `POST /restart-cobalt`, `GET /health`
  - Public & App Premium: `GET /premium/packages`, `POST /premium/redeem`, `POST /premium/verify`, `POST /premium/trial`, `POST /premium/order`, `GET /premium/order/{order_id}`, `POST /premium/orders/history`, `POST /premium/order/cancel`, `POST /premium/webhook`
  - Admin Console: `POST /premium/admin/confirm`, `POST /premium/admin/orders`, `POST /premium/admin/orders/all`, `POST /premium/admin/licenses`, `POST /premium/admin/license/create`, `POST /premium/admin/license/revoke`, `POST /premium/admin/license/delete`, `POST /premium/admin/log`, `POST /premium/admin/log/list`
- **ACID Row Locking:** PostgreSQL transactions (`lockForUpdate()`) replace Python's in-process `_json_lock`.
- **Encrypted Cookies at Rest:** Stored encrypted in `platform_cookies` and atomically materialized with `0600` to `COOKIE_PATH` (`cookies.json`) + `COOKIE_DIR/{platform}.txt` (Netscape format).

## Setup & Tests

```bash
cp .env.example .env
php artisan key:generate
php artisan migrate --force
php artisan test
```

## Legacy JSON Import

```bash
php artisan elsaver:import-json --dir=/opt/anrsaver --dry-run
php artisan elsaver:import-json --dir=/opt/anrsaver
```

See `server/LARAVEL_RUST_ARCHITECTURE.md` for full PostgreSQL DDL and canary cutover instructions.
