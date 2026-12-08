<?php

return [
    'api_key' => env('API_KEY', 'change-me-to-a-secret-key'),
    'admin_key' => env('ADMIN_KEY', 'change-admin-key'),
    'webhook_secret' => env('WEBHOOK_SECRET', ''),
    'static_qris' => env('STATIC_QRIS', ''),
    'payment_info' => env(
        'PAYMENT_INFO',
        'Scan QRIS dengan e-wallet (GoPay/DANA/OVO) atau m-banking. Lisensi aktif otomatis setelah pembayaran terdeteksi.'
    ),

    'cookie_path' => env('COOKIE_PATH', storage_path('app/cookies.json')),
    'cookie_dir' => env('COOKIE_DIR', storage_path('app/cookies')),
    'cobalt_container' => env('COBALT_CONTAINER', 'cobalt'),
    'cobalt_restart_helper' => env('COBALT_RESTART_HELPER', ''),

    'max_pending_orders_per_device' => (int) env('MAX_PENDING_ORDERS_PER_DEVICE', 3),
    'pending_order_stale_hours' => (int) env('PENDING_ORDER_STALE_HOURS', 24),
    'trial_days' => (int) env('TRIAL_DAYS', 3),
    'webhook_timestamp_tolerance_seconds' => (int) env('WEBHOOK_TIMESTAMP_TOLERANCE_SECONDS', 300),
    'webhook_amount_match_max_age_hours' => (int) env('WEBHOOK_AMOUNT_MATCH_MAX_AGE_HOURS', 48),
    'webhook_require_v2' => filter_var(env('WEBHOOK_REQUIRE_V2', false), FILTER_VALIDATE_BOOLEAN),
    'admin_log_max_entries' => (int) env('ADMIN_LOG_MAX_ENTRIES', 1000),
];
