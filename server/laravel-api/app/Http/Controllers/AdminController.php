<?php

namespace App\Http\Controllers;

use App\Exceptions\ApiException;
use App\Models\AdminLog;
use App\Models\License;
use App\Models\Order;
use App\Services\AdminAuthService;
use App\Services\LicenseService;
use App\Services\OrderService;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

class AdminController extends Controller
{
    public function __construct(
        private readonly LicenseService $licenses,
        private readonly AdminAuthService $auth,
        private readonly OrderService $orders,
    ) {}

    public function login(Request $request): JsonResponse
    {
        $provided = $request->input('admin_key');
        if (! is_string($provided) || ! $this->auth->verifyAdminKey($provided)) {
            throw new ApiException(403, 'Admin key salah');
        }

        $issued = $this->auth->issueSession($request->ip(), $request->userAgent());
        $status = $this->auth->status();

        return response()->json([
            'status' => 'ok',
            'token' => $issued['token'],
            'expires_at' => $issued['expires_at'],
            ...$status,
        ]);
    }

    public function sessionStatus(): JsonResponse
    {
        return response()->json([
            'status' => 'ok',
            ...$this->auth->status(),
        ]);
    }

    public function logout(Request $request): JsonResponse
    {
        $token = $request->header('X-Admin-Token');
        $revoked = is_string($token) && $token !== ''
            ? $this->auth->revokeSessionByToken($token)
            : false;

        return response()->json([
            'status' => 'ok',
            'revoked' => $revoked,
        ]);
    }

    public function changeKey(Request $request): JsonResponse
    {
        $current = $request->input('current_admin_key');
        if (! is_string($current) || ! $this->auth->verifyAdminKey($current)) {
            throw new ApiException(403, 'Admin key saat ini salah');
        }

        $newKeyRaw = $request->input('new_admin_key');
        if (! is_string($newKeyRaw)) {
            throw new ApiException(400, 'Admin key baru wajib diisi');
        }

        $trimmedNew = trim($newKeyRaw);
        if (hash_equals($current, $trimmedNew)) {
            throw new ApiException(400, 'Admin key baru harus berbeda dari admin key saat ini');
        }

        $result = $this->auth->setAdminKey(
            newKey: $trimmedNew,
            mustRotate: false,
            reissueSession: true,
            ip: $request->ip(),
            userAgent: $request->userAgent(),
        );

        return response()->json([
            'status' => 'ok',
            ...$result,
        ]);
    }

    public function confirm(Request $request): JsonResponse
    {
        $orderId = (string) $request->input('order_id', '');

        $result = DB::transaction(function () use ($orderId) {
            /** @var Order|null $order */
            $order = Order::query()->where('order_id', $orderId)->lockForUpdate()->first();
            if ($order === null) {
                throw new ApiException(404, 'Order tidak ditemukan');
            }
            if ($order->status === 'paid') {
                return ['status' => 'ok', 'already_paid' => true];
            }

            $order->load('package');
            $this->licenses->activateForOrder($order, mintIfMissing: $order->status === 'cancelled');

            $order->status = 'paid';
            $order->cancelled_at = null;
            $order->paid_at = CarbonImmutable::now('UTC');
            $order->save();

            return ['status' => 'ok', 'paid' => true];
        });

        return response()->json($result);
    }

    public function cancelOrder(Request $request): JsonResponse
    {
        return response()->json(
            $this->orders->adminCancelOrder((string) $request->input('order_id', ''))
        );
    }

    public function webhookTest(Request $request): JsonResponse
    {
        $grossAmount = trim((string) $request->input('gross_amount', ''));
        if (preg_match('/^\d{3,9}$/', $grossAmount) !== 1) {
            throw new ApiException(400, 'Nominal tidak valid (3-9 digit angka)');
        }

        $dryRunRaw = $request->input('dry_run', true);
        $dryRun = filter_var($dryRunRaw, FILTER_VALIDATE_BOOL, FILTER_NULL_ON_FAILURE) ?? true;

        if ($dryRun) {
            $match = $this->orders->dryRunWebhookMatch($grossAmount);
            $detail = $match['matched']
                ? "dry_run nominal={$grossAmount} matched={$match['order_id']}"
                : "dry_run nominal={$grossAmount} matched=none";
            $this->appendLogInternal('webhook-test', $detail);

            return response()->json([
                'status' => 'ok',
                'dry_run' => true,
                ...$match,
            ]);
        }

        $secret = (string) config('elsaver.webhook_secret', '');
        if ($secret === '') {
            throw new ApiException(503, 'Webhook belum dikonfigurasi');
        }

        $timestamp = CarbonImmutable::now('UTC')->timestamp;
        $signature = hash_hmac('sha256', "|{$grossAmount}|{$timestamp}", $secret);

        $result = $this->orders->processWebhook([
            'gross_amount' => $grossAmount,
            'timestamp' => $timestamp,
            'signature' => $signature,
        ]);

        $this->appendLogInternal(
            'webhook-test-live',
            "live nominal={$grossAmount} order=".(string) ($result['order_id'] ?? 'unknown')
        );

        return response()->json([
            ...$result,
            'dry_run' => false,
        ]);
    }

    public function orders(): JsonResponse
    {
        $pending = Order::query()
            ->where('status', 'pending')
            ->orderBy('created_at')
            ->get()
            ->map(fn (Order $o) => [
                'order_id' => $o->order_id,
                'package_id' => $o->package_id,
                'price' => $o->price,
                'created_at' => $o->created_at?->utc()->toIso8601String(),
            ])
            ->values()
            ->all();

        return response()->json(['pending' => $pending]);
    }

    public function ordersAll(Request $request): JsonResponse
    {
        $wantedStatus = $request->input('status');
        if ($wantedStatus !== null && ! in_array($wantedStatus, ['pending', 'paid', 'cancelled'], true)) {
            throw new ApiException(400, 'Status filter tidak dikenal');
        }

        $limit = max(1, min(500, (int) $request->input('limit', 200)));
        $now = CarbonImmutable::now('UTC');

        $countsByStatus = Order::query()
            ->selectRaw('status, COUNT(*) as cnt')
            ->groupBy('status')
            ->pluck('cnt', 'status');

        $pending = (int) ($countsByStatus['pending'] ?? 0);
        $paid = (int) ($countsByStatus['paid'] ?? 0);
        $cancelled = (int) ($countsByStatus['cancelled'] ?? 0);
        $total = $pending + $paid + $cancelled;

        $todayStart = CarbonImmutable::now('Asia/Jakarta')->startOfDay()->utc();
        $todayStats = $this->paidWindowStats($todayStart, $todayStart->addDay(), inclusiveEnd: false);
        $stats7d = $this->paidWindowStats($now->subDays(7), null, inclusiveStart: false);
        $stats30d = $this->paidWindowStats($now->subDays(30), null, inclusiveStart: false);

        $summary = [
            'total' => $total,
            'pending' => $pending,
            'paid' => $paid,
            'cancelled' => $cancelled,
            'paid_today' => $todayStats['count'],
            'revenue_today' => $todayStats['revenue'],
            'paid_7d' => $stats7d['count'],
            'revenue_7d' => $stats7d['revenue'],
            'paid_30d' => $stats30d['count'],
            'revenue_30d' => $stats30d['revenue'],
        ];

        $rows = Order::query()
            ->with('package')
            ->when($wantedStatus !== null, fn ($q) => $q->where('status', $wantedStatus))
            ->orderByDesc('created_at')
            ->limit($limit)
            ->get()
            ->map(fn (Order $o) => [
                'order_id' => $o->order_id,
                'package_id' => $o->package_id,
                'package_name' => $o->package?->name,
                'price' => $o->price,
                'gross_amount' => $o->gross_amount,
                'device_id' => $o->device_id,
                'status' => $o->status,
                'created_at' => $o->created_at?->utc()->toIso8601String(),
                'paid_at' => $o->paid_at?->utc()->toIso8601String(),
            ])
            ->values()
            ->all();

        return response()->json([
            'orders' => $rows,
            'summary' => $summary,
        ]);
    }

    /**
     * @return array{count: int, revenue: int}
     */
    private function paidWindowStats(
        CarbonImmutable $start,
        ?CarbonImmutable $end,
        bool $inclusiveStart = true,
        bool $inclusiveEnd = true,
    ): array {
        $sumExpr = DB::getDriverName() === 'pgsql'
            ? "COUNT(*) as cnt, COALESCE(SUM(CASE WHEN gross_amount ~ '^[0-9]+(\\.[0-9]+)?$' THEN FLOOR(gross_amount::numeric) ELSE 0 END), 0) as rev"
            : 'COUNT(*) as cnt, COALESCE(SUM(CAST(gross_amount AS INTEGER)), 0) as rev';

        $row = Order::query()
            ->where('status', 'paid')
            ->whereNotNull('paid_at')
            ->where('paid_at', $inclusiveStart ? '>=' : '>', $start)
            ->when($end !== null, fn ($q) => $q->where('paid_at', $inclusiveEnd ? '<=' : '<', $end))
            ->selectRaw($sumExpr)
            ->first();

        return [
            'count' => (int) ($row?->cnt ?? 0),
            'revenue' => (int) ($row?->rev ?? 0),
        ];
    }

    public function licenses(Request $request): JsonResponse
    {
        $wanted = strtolower(trim((string) ($request->input('status') ?? 'all')));
        if (! in_array($wanted, ['all', 'bound', 'unbound', 'active', 'expired'], true)) {
            throw new ApiException(400, 'Status filter tidak dikenal');
        }

        $reservedPendingKeys = Order::query()
            ->where('status', 'pending')
            ->whereNotNull('license_key')
            ->pluck('license_key')
            ->all();

        $all = License::query()
            ->when($reservedPendingKeys !== [], fn ($q) => $q->whereNotIn('license_key', $reservedPendingKeys))
            ->get();
        $total = $all->count();
        $rows = [];

        foreach ($all as $lic) {
            $status = $lic->status();
            if ($wanted === 'unbound' && $status !== 'unbound') {
                continue;
            }
            if ($wanted === 'bound' && $status === 'unbound') {
                continue;
            }
            if (in_array($wanted, ['active', 'expired'], true) && $status !== $wanted) {
                continue;
            }

            $rows[] = [
                'key' => $lic->license_key,
                'status' => $status,
                'device_id' => $lic->device_id,
                'redeemed_at' => $lic->redeemed_at?->utc()->toIso8601String(),
                'expires_at' => $lic->expires_at?->utc()->toIso8601String(),
                'days' => $lic->days,
                'note' => $lic->note,
            ];
        }

        usort($rows, fn (array $a, array $b) => strcmp($b['redeemed_at'] ?? '', $a['redeemed_at'] ?? ''));

        return response()->json([
            'licenses' => $rows,
            'total' => $total,
        ]);
    }

    public function licenseCreate(Request $request): JsonResponse
    {
        $daysRaw = $request->input('days');
        $days = $daysRaw === null ? null : (is_int($daysRaw) ? $daysRaw : (ctype_digit((string) $daysRaw) ? (int) $daysRaw : -1));
        if (! in_array($days, [null, 30, 365], true)) {
            throw new ApiException(400, 'days harus 30, 365, atau null (lifetime)');
        }

        $noteRaw = trim((string) ($request->input('note') ?? ''));
        $note = $noteRaw === '' ? null : $noteRaw;
        if ($note !== null && mb_strlen($note) > 200) {
            throw new ApiException(400, 'note terlalu panjang (maks 200 karakter)');
        }

        $key = DB::transaction(function () use ($days, $note) {
            $generated = $this->licenses->generateUniqueKey();
            License::query()->create([
                'license_key' => $generated,
                'device_id' => null,
                'redeemed_at' => null,
                'expires_at' => null,
                'days' => $days,
                'source' => 'manual',
                'note' => $note,
            ]);

            return $generated;
        });

        return response()->json([
            'key' => $key,
            'days' => $days,
            'note' => $note,
        ]);
    }

    public function licenseRevoke(Request $request): JsonResponse
    {
        $key = strtoupper(trim((string) $request->input('key', '')));
        if (preg_match(LicenseService::LICENSE_RE, $key) !== 1) {
            throw new ApiException(400, 'Format kunci tidak valid');
        }

        DB::transaction(function () use ($key) {
            /** @var License|null $entry */
            $entry = License::query()->where('license_key', $key)->lockForUpdate()->first();
            if ($entry === null) {
                throw new ApiException(404, 'Lisensi tidak ditemukan');
            }

            // Clear expiry as well so a re-redeemed key starts a fresh duration window.
            $entry->device_id = null;
            $entry->redeemed_at = null;
            $entry->expires_at = null;
            $entry->save();
        });

        return response()->json([
            'status' => 'ok',
            'key' => $key,
            'unbound' => true,
        ]);
    }

    public function licenseDelete(Request $request): JsonResponse
    {
        $key = strtoupper(trim((string) $request->input('key', '')));

        DB::transaction(function () use ($key) {
            $deleted = License::query()->where('license_key', $key)->delete();
            if ($deleted === 0) {
                throw new ApiException(404, 'Lisensi tidak ditemukan');
            }
        });

        return response()->json([
            'status' => 'ok',
            'key' => $key,
            'deleted' => true,
        ]);
    }

    public function logAppend(Request $request): JsonResponse
    {
        $action = trim((string) $request->input('action', ''));
        if ($action === '' || mb_strlen($action) > 64) {
            throw new ApiException(400, 'action tidak valid (1-64 karakter)');
        }

        $detailRaw = trim((string) ($request->input('detail') ?? ''));
        $detail = $detailRaw === '' ? null : $detailRaw;
        if ($detail !== null && mb_strlen($detail) > 280) {
            throw new ApiException(400, 'detail terlalu panjang (maks 280 karakter)');
        }

        $this->appendLogInternal($action, $detail);

        return response()->json(['status' => 'ok']);
    }

    public function logList(Request $request): JsonResponse
    {
        $limit = max(1, min(200, (int) $request->input('limit', 50)));

        $entries = AdminLog::query()
            ->orderByDesc('id')
            ->limit($limit)
            ->get()
            ->map(fn (AdminLog $log) => [
                'id' => $log->id,
                'ts' => $log->ts?->utc()->toIso8601String(),
                'action' => $log->action,
                'detail' => $log->detail,
            ])
            ->values()
            ->all();

        return response()->json(['entries' => $entries]);
    }

    private function appendLogInternal(string $action, ?string $detail): void
    {
        $maxEntries = max(1, (int) config('elsaver.admin_log_max_entries', 1000));

        DB::transaction(function () use ($action, $detail, $maxEntries) {
            AdminLog::query()->create([
                'ts' => CarbonImmutable::now('UTC'),
                'action' => $action,
                'detail' => $detail,
            ]);

            $total = AdminLog::query()->count();
            if ($total > $maxEntries) {
                $excess = $total - $maxEntries;
                $oldIds = AdminLog::query()
                    ->orderBy('id')
                    ->limit($excess)
                    ->pluck('id');
                AdminLog::query()->whereIn('id', $oldIds)->delete();
            }
        });
    }
}
