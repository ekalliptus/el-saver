# EL-Saver Media Worker (`el-saver-media`)

Drop-in Rust/Axum replacement for `server/ytdlp_api.py` designed to run behind Caddy on `127.0.0.1:9002` (`/ytdlp/*`).

## Parity Guarantees

- **Endpoints:** `GET /health`, `POST /info`, `POST /download`, `GET /files/{filename}`
- **Auth & Rate Limiting:** Constant-time `X-Api-Key` check (`401` on missing/invalid), per-IP fixed-window limits trusting local proxy `X-Forwarded-For` (`40/60s` on `/info`, `20/60s` on `/download`, returning `429`)
- **Security:** Public HTTP(S) URL + DNS non-global IPv4/IPv6 SSRF protection, strict `https://threads.{net,com}/@user/{post,t}/...` validation, 2 MiB Threads response cap, redirect target validation, UUID-hex `/files/{filename}` canonical path confinement
- **Extractors:** Public Threads OpenGraph + JSON/JSON-LD hydration parser (video-first ordering, max 8 formats) and `yt-dlp` subprocess orchestration with per-platform cookie injection from `COOKIE_DIR`

## Environment Variables

| Variable | Required | Default | Description |
| --- | --- | --- | --- |
| `API_KEY` | Yes | - | Shared secret verified via `X-Api-Key` (rejects empty or `change-me`) |
| `DOWNLOAD_DIR` | No | System temp + `ytdlp-downloads` | Directory for merged MP4 / extracted MP3 outputs |
| `PUBLIC_BASE_URL` | No | `""` | Optional public prefix (e.g. `https://api.ekalliptus.com/ytdlp`) |
| `COOKIE_DIR` | No | `/opt/anrsaver/cookies` | Netscape cookie directory written by Laravel control plane |
| `YTDLP_BIN` | No | `yt-dlp` | Path to `yt-dlp` binary |
| `BIND_ADDR` | No | `127.0.0.1:9002` | Socket listen address |

## Local Test & Lint

```powershell
$env:NO_PROXY = "127.0.0.1,localhost,::1"
$env:no_proxy = "127.0.0.1,localhost,::1"
cargo test
cargo clippy --all-targets -- -D warnings
```

## Production Build (Linux VPS)

```bash
cargo build --release
sudo install -m 0755 target/release/el-saver-media /opt/anrsaver/bin/el-saver-media
```

See `server/LARAVEL_RUST_ARCHITECTURE.md` for canary port cutover (`:9003` -> `:9002`) and rollback instructions.
