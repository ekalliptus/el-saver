<?php

namespace App\Services;

use App\Exceptions\ApiException;
use App\Models\License;
use App\Models\Order;
use App\Models\Package;
use Carbon\CarbonImmutable;
use Illuminate\Database\QueryException;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use InvalidArgumentException;

class OrderService
{
    public function __construct(
        private readonly LicenseService $licenses,
        private readonly QrisService $qris,
    ) {}

    public function amountsMatch(?string $a, ?string $b): bool
    {
        if ($a === null || $b === null || $a === '' || $b === '') {
            return false;
        }
        $numRe = '/^[+-]?\d+(\.\d+)?$/';
        if (preg_match($numRe, trim($a)) !== 1 || preg_match($numRe, trim($b)) !== 1) {
            return false;
        }

        return bccomp(trim($a), trim($b), 8) === 0;
    }

    public function sweepStalePending(): int
    {
        $cutoff = CarbonImmutable::now('UTC')->subHours((int) config('elsaver.pending_order_stale_hours', 24));
        $staleOrders = Order::query()
            ->where('status', 'pending')
            ->where('created_at', '<', $cutoff)
            ->lockForUpdate()
            ->get();

        $now = CarbonImmutable::now('UTC');
        foreach ($staleOrders as $order) {
            $reservedKey = $order->license_key;
            $order->status = 'cancelled';
            $order->cancelled_at = $now;
            $order->license_key = null;
            $order->save();

            if ($reservedKey) {
                License::query()->where('license_key', $reservedKey)->delete();
            }
        }

        return $staleOrders->count();
    }

    public function createOrder(string $rawDeviceId, string $packageId): array
    {
        $deviceId = $this->licenses->validateDeviceId($rawDeviceId);

        /** @var Package|null $pkg */
        $pkg = Package::query()->where('id', $packageId)->where('is_active', true)->first();
        if ($pkg === null) {
            throw new ApiException(400, 'Paket tidak dikenal');
        }

        $staticQris = trim((string) config('elsaver.static_qris', ''));
        if ($staticQris === '') {
            throw new ApiException(503, 'QRIS belum dikonfigurasi');
        }

        $validation = $this->qris->validateQris($staticQris);
        if (! $validation['valid']) {
            throw new ApiException(503, 'QRIS belum dikonfigurasi dengan benar');
        }

        try {
            $probe = $this->qris->toDynamic($staticQris, (string) $pkg->price);
        } catch (InvalidArgumentException) {
            throw new ApiException(503, 'QRIS belum dikonfigurasi dengan benar');
        }
        if ($probe === '') {
            throw new ApiException(503, 'QRIS belum dikonfigurasi dengan benar');
        }

        $freshCutoff = CarbonImmutable::now('UTC')->subHours(
            (int) config('elsaver.webhook_amount_match_max_age_hours', 48)
        );

        $orderId = '';
        $grossAmount = '';
        $maxTxRetries = 3;
        for ($txAttempt = 0; $txAttempt < $maxTxRetries; $txAttempt++) {
            try {
                [$orderId, $grossAmount] = DB::transaction(function () use ($deviceId, $pkg, $freshCutoff) {
                    $this->sweepStalePending();

                    $pendingCount = Order::query()
                        ->where('device_id', $deviceId)
                        ->where('status', 'pending')
                        ->lockForUpdate()
                        ->get(['order_id'])
                        ->count();

                    $cap = (int) config('elsaver.max_pending_orders_per_device', 3);
                    if ($pendingCount >= $cap) {
                        throw new ApiException(
                            429,
                            'Terlalu banyak order belum dibayar; tunggu atau selesaikan order lama'
                        );
                    }

                    $attempts = 0;
                    do {
                        $candidateId = bin2hex(random_bytes(8));
                        $suffix = $this->qris->uniqueSuffix($candidateId);
                        $candidateAmount = (string) ($pkg->price + $suffix);
                        $collision = Order::query()->where('order_id', $candidateId)->exists()
                            || Order::query()
                                ->where('status', 'pending')
                                ->where('gross_amount', $candidateAmount)
                                ->where('created_at', '>', $freshCutoff)
                                ->exists();
                        $attempts++;
                    } while ($collision && $attempts < 40);

                    if ($collision) {
                        throw new ApiException(503, 'Antrean pembayaran sedang penuh, coba lagi beberapa saat');
                    }

                    $licenseKey = $this->licenses->generateUniqueKey();
                    License::query()->create([
                        'license_key' => $licenseKey,
                        'device_id' => null,
                        'redeemed_at' => null,
                        'days' => $pkg->days,
                        'source' => 'order',
                    ]);

                    Order::query()->create([
                        'order_id' => $candidateId,
                        'device_id' => $deviceId,
                        'package_id' => $pkg->id,
                        'price' => $pkg->price,
                        'gross_amount' => $candidateAmount,
                        'status' => 'pending',
                        'license_key' => $licenseKey,
                        'paid_at' => null,
                    ]);

                    return [$candidateId, $candidateAmount];
                });
                break;
            } catch (QueryException $e) {
                $sqlState = (string) ($e->errorInfo[0] ?? $e->getCode());
                if ($txAttempt < $maxTxRetries - 1 && in_array($sqlState, ['23505', '23000'], true)) {
                    continue;
                }
                throw $e;
            }
        }

        $qrisPayload = $this->qris->toDynamic($staticQris, $grossAmount);

        return [
            'order_id' => $orderId,
            'package_id' => $pkg->id,
            'package_name' => $pkg->name,
            'price' => $pkg->price,
            'gross_amount' => $grossAmount,
            'qris' => $qrisPayload,
            'payment_info' => (string) config('elsaver.payment_info'),
        ];
    }

    public function getOrderStatus(string $orderId, ?string $rawDeviceId = null): array
    {
        /** @var Order|null $order */
        $order = Order::query()->with(['package', 'license'])->find($orderId);
        if ($order === null) {
            throw new ApiException(404, 'Order tidak ditemukan');
        }

        if ($rawDeviceId !== null && trim($rawDeviceId) !== '') {
            $deviceId = $this->licenses->validateDeviceId($rawDeviceId);
            if ($order->device_id !== $deviceId) {
                throw new ApiException(403, 'Order bukan milik perangkat ini');
            }
        }

        $staticQris = trim((string) config('elsaver.static_qris', ''));
        $gross = trim((string) ($order->gross_amount ?? ''));
        $qrisPayload = '';
        if ($staticQris !== '' && $gross !== '') {
            try {
                $qrisPayload = $this->qris->toDynamic($staticQris, $gross);
            } catch (InvalidArgumentException) {
                $qrisPayload = '';
            }
        }

        $result = [
            'order_id' => $order->order_id,
            'status' => $order->status,
            'package_id' => $order->package_id,
            'price' => $order->price,
            'gross_amount' => $order->gross_amount,
            'qris' => $qrisPayload,
            'package_name' => $order->package?->name,
        ];

        if ($order->status === 'paid' && $order->license_key) {
            $result['license_key'] = $order->license_key;
            $result['expires_at'] = $order->license?->expires_at?->utc()->toIso8601String();
        }

        return $result;
    }

    public function historyForDevice(string $rawDeviceId): array
    {
        $deviceId = $this->licenses->validateDeviceId($rawDeviceId);

        $rows = Order::query()
            ->with('package')
            ->where('device_id', $deviceId)
            ->orderByDesc('created_at')
            ->limit(50)
            ->get()
            ->map(fn (Order $o) => [
                'order_id' => $o->order_id,
                'package_id' => $o->package_id,
                'package_name' => $o->package?->name,
                'price' => $o->price,
                'gross_amount' => $o->gross_amount,
                'status' => $o->status,
                'created_at' => $o->created_at?->utc()->toIso8601String(),
                'paid_at' => $o->paid_at?->utc()->toIso8601String(),
            ])
            ->values()
            ->all();

        return ['orders' => $rows];
    }

    public function cancelOrder(string $rawDeviceId, string $orderId): array
    {
        $deviceId = $this->licenses->validateDeviceId($rawDeviceId);

        return $this->performCancel($orderId, $deviceId);
    }

    public function adminCancelOrder(string $orderId): array
    {
        $normalized = trim($orderId);
        if ($normalized === '') {
            throw new ApiException(400, 'order_id wajib diisi');
        }

        return $this->performCancel($normalized, null);
    }

    private function performCancel(string $orderId, ?string $expectedDeviceId): array
    {
        return DB::transaction(function () use ($orderId, $expectedDeviceId) {
            /** @var Order|null $order */
            $order = Order::query()->where('order_id', $orderId)->lockForUpdate()->first();
            if ($order === null) {
                throw new ApiException(404, 'Order tidak ditemukan');
            }
            if ($expectedDeviceId !== null && $order->device_id !== $expectedDeviceId) {
                throw new ApiException(403, 'Order bukan milik perangkat ini');
            }
            if ($order->status !== 'pending') {
                return ['status' => 'ok', 'already' => $order->status];
            }

            $reservedKey = $order->license_key;
            $order->status = 'cancelled';
            $order->cancelled_at = CarbonImmutable::now('UTC');
            $order->license_key = null;
            $order->save();

            if ($reservedKey) {
                License::query()->where('license_key', $reservedKey)->delete();
            }

            return ['status' => 'ok', 'cancelled' => true];
        });
    }

    /**
     * Dry-run lookup for admin webhook tester without mutating any order.
     *
     * @return array{matched: bool, order_id: string|null, package_id: string|null, gross_amount: string}
     */
    public function dryRunWebhookMatch(string $grossAmount): array
    {
        $candidate = $this->findPendingOrderByAmount($grossAmount, lockForUpdate: false);

        return [
            'matched' => $candidate !== null,
            'order_id' => $candidate?->order_id,
            'package_id' => $candidate?->package_id,
            'gross_amount' => $grossAmount,
        ];
    }

    private function findPendingOrderByAmount(string $grossAmount, bool $lockForUpdate): ?Order
    {
        $cutoff = CarbonImmutable::now('UTC')->subHours((int) config('elsaver.webhook_amount_match_max_age_hours', 48));
        $query = Order::query()
            ->where('status', 'pending')
            ->where('created_at', '>', $cutoff)
            ->orderByDesc('created_at');

        if ($lockForUpdate) {
            $query->lockForUpdate();
        }

        foreach ($query->get() as $candidate) {
            if ($this->amountsMatch($candidate->gross_amount, $grossAmount)) {
                return $candidate;
            }
        }

        return null;
    }

    public function processWebhook(array $payload): array
    {
        $secret = (string) config('elsaver.webhook_secret', '');
        if ($secret === '') {
            throw new ApiException(503, 'Webhook belum dikonfigurasi');
        }

        $orderId = isset($payload['order_id']) ? (string) $payload['order_id'] : '';
        $grossAmount = isset($payload['gross_amount']) ? (string) $payload['gross_amount'] : '';
        $status = (string) ($payload['status'] ?? 'settlement');
        $timestamp = $payload['timestamp'] ?? null;
        $nonce = isset($payload['nonce']) ? trim((string) $payload['nonce']) : '';
        $signature = (string) ($payload['signature'] ?? '');

        $requireV2 = (bool) config('elsaver.webhook_require_v2', false);
        $tolerance = (int) config('elsaver.webhook_timestamp_tolerance_seconds', 300);
        $isV2 = $nonce !== '' || ((int) ($payload['sig_version'] ?? 0) === 2);

        if ($requireV2 && ! $isV2) {
            throw new ApiException(403, 'Webhook v2 signature diperlukan');
        }

        if ($isV2) {
            if (preg_match('/^[A-Za-z0-9._-]{8,128}$/', $nonce) !== 1) {
                throw new ApiException(403, 'Nonce webhook tidak valid');
            }
            if ($timestamp === null || $timestamp === '' || ! is_numeric((string) $timestamp)) {
                throw new ApiException(403, 'Timestamp webhook kedaluwarsa');
            }
            $tsInt = (int) $timestamp;
            if (abs(CarbonImmutable::now('UTC')->timestamp - $tsInt) > $tolerance) {
                throw new ApiException(403, 'Timestamp webhook kedaluwarsa');
            }
            $msg = "{$orderId}|{$grossAmount}|{$status}|{$tsInt}|{$nonce}";
            $expected = hash_hmac('sha256', $msg, $secret);
            if ($signature === '' || ! hash_equals($expected, $signature)) {
                throw new ApiException(403, 'Signature tidak valid');
            }
            $nonceKey = 'elsaver:wh_nonce:'.hash('sha256', $nonce);
            if (! Cache::add($nonceKey, 1, max(60, $tolerance * 2))) {
                throw new ApiException(409, 'Webhook replay terdeteksi');
            }
        } else {
            $base = "{$orderId}|{$grossAmount}";
            if ($timestamp !== null && $timestamp !== '') {
                $tsInt = (int) $timestamp;
                if (abs(CarbonImmutable::now('UTC')->timestamp - $tsInt) > $tolerance) {
                    throw new ApiException(403, 'Timestamp webhook kedaluwarsa');
                }
                $msg = "{$base}|{$tsInt}";
            } else {
                $msg = $base;
            }

            $expected = hash_hmac('sha256', $msg, $secret);
            if ($signature === '' || ! hash_equals($expected, $signature)) {
                throw new ApiException(403, 'Signature tidak valid');
            }
        }

        if (! in_array(strtolower($status), ['settlement', 'paid', 'success'], true)) {
            return ['status' => 'ignored', 'reason' => $status];
        }

        return DB::transaction(function () use ($orderId, $grossAmount) {
            /** @var Order|null $order */
            $order = null;

            if ($orderId !== '') {
                $order = Order::query()->where('order_id', $orderId)->lockForUpdate()->first();
                if ($order === null) {
                    throw new ApiException(404, 'Order tidak ditemukan');
                }
                if ($grossAmount !== '' && ! $this->amountsMatch($grossAmount, $order->gross_amount)) {
                    throw new ApiException(409, 'Jumlah pembayaran tidak cocok dengan order');
                }
            } elseif ($grossAmount !== '') {
                $order = $this->findPendingOrderByAmount($grossAmount, lockForUpdate: true);
            }

            if ($order === null) {
                throw new ApiException(404, 'Order tidak ditemukan');
            }

            if ($order->status === 'paid') {
                return [
                    'status' => 'ok',
                    'already_paid' => true,
                    'order_id' => $order->order_id,
                ];
            }

            $order->load('package');
            // Recover gracefully if user paid an order right after 24h auto-sweep/cancel.
            $this->licenses->activateForOrder($order, mintIfMissing: $order->status === 'cancelled');

            $order->status = 'paid';
            $order->cancelled_at = null;
            $order->paid_at = CarbonImmutable::now('UTC');
            $order->save();

            return [
                'status' => 'ok',
                'paid' => true,
                'order_id' => $order->order_id,
            ];
        });
    }
}
