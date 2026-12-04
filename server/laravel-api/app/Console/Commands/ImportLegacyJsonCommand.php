<?php

namespace App\Console\Commands;

use App\Models\AdminLog;
use App\Models\License;
use App\Models\Order;
use App\Models\Package;
use App\Models\PlatformCookie;
use App\Services\CookieSyncService;
use Carbon\CarbonImmutable;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use JsonException;
use Throwable;

class ImportLegacyJsonCommand extends Command
{
    protected $signature = 'elsaver:import-json
        {--dir=/opt/anrsaver : Directory containing legacy JSON store files}
        {--dry-run : Validate and preview counts without modifying database}
        {--no-backup : Skip writing timestamped JSON backups before import}
        {--sync-files : Also materialize cookies.json and Netscape *.txt files after import}';

    protected $description = 'One-time idempotent import of legacy EL-Saver JSON stores into SQL/PostgreSQL';

    public function handle(CookieSyncService $cookieSync): int
    {
        $dir = rtrim((string) $this->option('dir'), '/\\');
        $dryRun = (bool) $this->option('dry-run');
        $noBackup = (bool) $this->option('no-backup');

        $files = [
            'licenses' => $dir.DIRECTORY_SEPARATOR.'premium-licenses.json',
            'orders' => $dir.DIRECTORY_SEPARATOR.'premium-orders.json',
            'admin_log' => $dir.DIRECTORY_SEPARATOR.'admin-log.json',
            'cookies' => $dir.DIRECTORY_SEPARATOR.'cookies.json',
        ];

        try {
            $licensesData = $this->readJsonMap($files['licenses']);
            $ordersData = $this->readJsonMap($files['orders']);
            $logsData = $this->readJsonList($files['admin_log']);
            $cookiesData = $this->readJsonMap($files['cookies']);
        } catch (Throwable $e) {
            $this->error('Gagal membaca JSON: '.$e->getMessage());

            return self::FAILURE;
        }

        if (! $dryRun && ! $noBackup) {
            $stamp = CarbonImmutable::now('UTC')->format('YmdHis');
            foreach ($files as $path) {
                if (is_file($path)) {
                    @copy($path, "{$path}.bak-{$stamp}");
                }
            }
        }

        $counts = [
            'licenses' => count($licensesData),
            'orders' => count($ordersData),
            'admin_logs' => count($logsData),
            'cookies' => count($cookiesData),
        ];

        if ($dryRun) {
            $this->info('Dry-run validasi sukses:');
            $this->line(json_encode($counts, JSON_PRETTY_PRINT));

            return self::SUCCESS;
        }

        $this->ensurePackages();

        DB::transaction(function () use ($licensesData, $ordersData, $logsData, $cookiesData, $cookieSync) {
            foreach ($licensesData as $key => $entry) {
                if (! is_array($entry)) {
                    continue;
                }
                $licenseKey = strtoupper(trim((string) $key));
                License::query()->updateOrCreate(
                    ['license_key' => $licenseKey],
                    [
                        'device_id' => isset($entry['device_id']) && $entry['device_id'] !== null
                            ? strtolower(trim((string) $entry['device_id']))
                            : null,
                        'redeemed_at' => $this->parseTs($entry['redeemed_at'] ?? null),
                        'expires_at' => $this->parseTs($entry['expires_at'] ?? null),
                        'days' => isset($entry['days']) ? (int) $entry['days'] : null,
                        'tag' => $entry['tag'] ?? null,
                        'source' => $entry['source'] ?? null,
                        'note' => $entry['note'] ?? null,
                    ]
                );
            }

            foreach ($ordersData as $oid => $entry) {
                if (! is_array($entry)) {
                    continue;
                }
                $licenseKey = isset($entry['license']) && $entry['license'] !== null
                    ? strtoupper(trim((string) $entry['license']))
                    : null;

                // Keep null if the reserved license was later removed on cancellation.
                if ($licenseKey !== null && ! License::query()->where('license_key', $licenseKey)->exists()) {
                    $licenseKey = null;
                }

                Order::query()->updateOrCreate(
                    ['order_id' => (string) $oid],
                    [
                        'device_id' => strtolower(trim((string) ($entry['device_id'] ?? ''))),
                        'package_id' => (string) ($entry['package_id'] ?? 'monthly'),
                        'price' => (int) ($entry['price'] ?? 0),
                        'gross_amount' => (string) ($entry['gross_amount'] ?? ($entry['price'] ?? '0')),
                        'status' => (string) ($entry['status'] ?? 'pending'),
                        'license_key' => $licenseKey,
                        'created_at' => $this->parseTs($entry['created_at'] ?? null) ?? CarbonImmutable::now('UTC'),
                        'paid_at' => $this->parseTs($entry['paid_at'] ?? null),
                        'cancelled_at' => $this->parseTs($entry['cancelled_at'] ?? null),
                    ]
                );
            }

            foreach ($logsData as $entry) {
                if (! is_array($entry)) {
                    continue;
                }
                $ts = $this->parseTs($entry['ts'] ?? null) ?? CarbonImmutable::now('UTC');
                $action = trim((string) ($entry['action'] ?? ''));
                if ($action === '') {
                    continue;
                }
                $detail = isset($entry['detail']) && trim((string) $entry['detail']) !== ''
                    ? trim((string) $entry['detail'])
                    : null;

                $exists = AdminLog::query()
                    ->where('ts', $ts)
                    ->where('action', $action)
                    ->where('detail', $detail)
                    ->exists();

                if (! $exists) {
                    AdminLog::query()->create([
                        'ts' => $ts,
                        'action' => $action,
                        'detail' => $detail,
                    ]);
                }
            }

            foreach ($cookiesData as $platform => $values) {
                if (! is_array($values) || ! isset($values[0]) || ! is_string($values[0])) {
                    continue;
                }
                $cookieStr = $values[0];
                $pairs = $cookieSync->parseCookiePairs($cookieStr);
                $keys = array_values(array_unique(array_map(fn (array $p) => $p[0], $pairs)));

                PlatformCookie::query()->updateOrCreate(
                    ['platform' => strtolower(trim((string) $platform))],
                    [
                        'cookie_payload' => $cookieStr,
                        'cookie_keys' => $keys,
                        'synced_at' => CarbonImmutable::now('UTC'),
                    ]
                );
            }
        });

        if ((bool) $this->option('sync-files')) {
            $cookieSync->syncAllToDisk();
        }

        $this->info('Impor selesai:');
        $this->line(json_encode([
            'imported_sources' => $counts,
            'db_totals' => [
                'licenses' => License::query()->count(),
                'orders' => Order::query()->count(),
                'admin_logs' => AdminLog::query()->count(),
                'platform_cookies' => PlatformCookie::query()->count(),
            ],
        ], JSON_PRETTY_PRINT));

        return self::SUCCESS;
    }

    private function readJsonMap(string $path): array
    {
        if (! is_file($path)) {
            return [];
        }
        $raw = trim((string) file_get_contents($path));
        if ($raw === '') {
            return [];
        }
        $decoded = json_decode($raw, true, 512, JSON_THROW_ON_ERROR);
        if (! is_array($decoded)) {
            throw new JsonException("Struktur tidak valid di {$path}");
        }

        return $decoded;
    }

    private function readJsonList(string $path): array
    {
        if (! is_file($path)) {
            return [];
        }
        $raw = trim((string) file_get_contents($path));
        if ($raw === '') {
            return [];
        }
        $decoded = json_decode($raw, true, 512, JSON_THROW_ON_ERROR);
        if (! is_array($decoded)) {
            throw new JsonException("Struktur list tidak valid di {$path}");
        }

        return array_values($decoded);
    }

    private function parseTs(mixed $value): ?CarbonImmutable
    {
        if (! is_string($value) || trim($value) === '') {
            return null;
        }
        // Treat naive ISO strings from legacy Python utcnow() as UTC.
        $hasOffset = preg_match('/(Z|[+-]\d{2}:\d{2})$/i', trim($value)) === 1;

        return $hasOffset
            ? CarbonImmutable::parse($value)->utc()
            : CarbonImmutable::parse($value, 'UTC')->utc();
    }

    private function ensurePackages(): void
    {
        $defaults = [
            ['id' => 'monthly', 'name' => 'Premium 1 Bulan', 'price' => 6000, 'days' => 30, 'is_active' => true, 'sort_order' => 1],
            ['id' => 'yearly', 'name' => 'Premium 1 Tahun', 'price' => 20000, 'days' => 365, 'is_active' => true, 'sort_order' => 2],
            ['id' => 'lifetime', 'name' => 'Premium Selamanya', 'price' => 39000, 'days' => null, 'is_active' => true, 'sort_order' => 3],
        ];
        foreach ($defaults as $pkg) {
            Package::query()->updateOrCreate(['id' => $pkg['id']], $pkg);
        }
    }
}
