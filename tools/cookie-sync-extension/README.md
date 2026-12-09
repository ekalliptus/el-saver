# EL-Saver Cookie Sync Extension

Ekstensi Chrome/Edge Manifest V3 lokal untuk menyinkronkan cookie akun cadangan (termasuk cookie `HttpOnly` seperti `sessionid`, `SID`, dan `HSID`) langsung dari browser ke backend EL-Saver tanpa copy-paste manual.

## Cara Memasang (Sekali Saja)

1. Buka `chrome://extensions` (Chrome) atau `edge://extensions` (Edge).
2. Aktifkan toggle **Developer mode**.
3. Klik **Load unpacked** lalu pilih folder `tools/cookie-sync-extension` dari repo ini.
4. Klik **Details** pada **EL-Saver Cookie Sync** lalu aktifkan **Allow in incognito** (disarankan agar login akun cadangan terpisah dari akun pribadi Anda).

## Cara Pakai Harian (1 Klik Sync)

1. Buka jendela Incognito lalu login ke YouTube (`https://www.youtube.com`, otomatis mencakup YouTube & YouTube Music) dan Instagram (`https://www.instagram.com`) memakai akun cadangan server.
2. Klik ikon **EL-Saver Cookie Sync** di toolbar jendela Incognito tersebut.
3. Saat pertama kali dipakai, masukkan **Admin key** EL-Saver Anda lalu klik **Masuk Admin** (ekstensi hanya menyimpan token sesi, bukan admin key mentah).
4. Klik **Sync Semua Siap** (atau klik **Sync** per platform). Backend akan memperbarui `/cookies.json`, Netscape `.txt`, dan me-restart worker Cobalt otomatis.

## Pengembangan & Pengujian

Jalankan unit test format cookie tanpa dependensi eksternal (membutuhkan Node 20+):

```sh
node --test tools/cookie-sync-extension/tests/cookie-format.test.mjs
```
