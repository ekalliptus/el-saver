<?php

namespace Tests\Feature;

use App\Models\License;
use App\Models\Order;
use App\Services\QrisService;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class OrderAndWebhookTest extends TestCase
{
    use RefreshDatabase;

    private string $staticQris;

    protected function setUp(): void
    {
        parent::setUp();
        $qris = new QrisService();
        $withoutCrc = $qris->tlvBuild([
            ['00', '01'],
            ['01', '11'],
            ['26', $qris->tlvBuild([['00', 'ID.CO.QRIS.WWW'], ['01', '936009990000000001']])],
            ['52', '8999'],
            ['53', '360'],
            ['58', 'ID'],
            ['59', 'Test Merchant'],
            ['60', 'Jakarta'],
        ]).'6304';
        $this->staticQris = $withoutCrc.$qris->crc16($withoutCrc);
        config(['elsaver.static_qris' => $this->staticQris]);
    }

    private function sign(string $orderId, string $amount, ?int $timestamp = null): string
    {
        $msg = $timestamp !== null ? "{$orderId}|{$amount}|{$timestamp}" : "{$orderId}|{$amount}";

        return hash_hmac('sha256', $msg, 'test-whsec');
    }

    private function signV2(
        string $orderId,
        string $amount,
        string $status,
        int $timestamp,
        string $nonce
    ): string {
        $msg = "{$orderId}|{$amount}|{$status}|{$timestamp}|{$nonce}";

        return hash_hmac('sha256', $msg, 'test-whsec');
    }

    private function createOrder(string $ip, ?string $device = null, string $package = 'monthly'): array
    {
        return $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => $ip])
            ->postJson('/premium/order', [
                'device_id' => $device ?? str_repeat('a', 16),
                'package_id' => $package,
            ])
            ->assertOk()
            ->json();
    }

    public function test_packages_endpoint_returns_expected_catalog(): void
    {
        $resp = $this->getJson('/premium/packages')->assertOk()->json();
        $ids = array_column($resp['packages'], 'id');
        $this->assertSame(['monthly', 'yearly', 'lifetime'], $ids);
    }

    public function test_order_requires_configured_qris(): void
    {
        config(['elsaver.static_qris' => '']);
        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.3.1'])
            ->postJson('/premium/order', ['device_id' => str_repeat('a', 16), 'package_id' => 'monthly'])
            ->assertStatus(503);

        // Corrupt CRC / structurally invalid static QRIS must also fail fast with 503
        config(['elsaver.static_qris' => substr($this->staticQris, 0, -4).'0000']);
        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.3.21'])
            ->postJson('/premium/order', ['device_id' => str_repeat('a', 16), 'package_id' => 'monthly'])
            ->assertStatus(503);
    }

    public function test_order_creates_reserved_license_dynamic_qris_and_whole_rupiah(): void
    {
        $order = $this->createOrder('10.9.3.2');
        $qris = new QrisService();
        $entries = [];
        foreach ($qris->tlvParse($order['qris']) as [$tag, $val]) {
            $entries[$tag] = $val;
        }

        $this->assertSame('12', $entries['01']);
        $this->assertSame($order['gross_amount'], $entries['54']);
        $this->assertSame($qris->crc16(substr($order['qris'], 0, -4)), $entries['63']);
        $this->assertSame($order['gross_amount'], (string) ((int) $order['gross_amount']));

        $stored = Order::query()->find($order['order_id']);
        $this->assertSame('pending', $stored->status);
        $this->assertNotNull(License::query()->find($stored->license_key));

        $statusResp = $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->getJson("/premium/order/{$order['order_id']}")
            ->assertOk()
            ->json();
        $statusEntries = [];
        foreach ($qris->tlvParse($statusResp['qris']) as [$tag, $val]) {
            $statusEntries[$tag] = $val;
        }
        $this->assertSame($order['gross_amount'], $statusEntries['54']);
    }

    public function test_order_caps_pending_orders_and_sweeps_stale_pending(): void
    {
        $device = str_repeat('c', 16);
        for ($i = 0; $i < 3; $i++) {
            $this->createOrder("10.9.3.{$i}", $device);
        }

        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.3.9'])
            ->postJson('/premium/order', ['device_id' => $device, 'package_id' => 'monthly'])
            ->assertStatus(429);

        Order::query()->where('device_id', $device)->update([
            'created_at' => CarbonImmutable::now('UTC')->subHours(25),
        ]);

        $fresh = $this->createOrder('10.9.3.10', $device);
        $this->assertNotEmpty($fresh['order_id']);
        $this->assertSame(1, Order::query()->where('device_id', $device)->where('status', 'pending')->count());
        $this->assertSame(3, Order::query()->where('device_id', $device)->where('status', 'cancelled')->count());
    }

    public function test_history_lists_orders_for_device_only(): void
    {
        $mine = $this->createOrder('10.9.7.10', str_repeat('d', 16));
        $this->createOrder('10.9.7.11', str_repeat('e', 16));

        $resp = $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.7.12'])
            ->postJson('/premium/orders/history', ['device_id' => str_repeat('d', 16)])
            ->assertOk()
            ->json();

        $this->assertSame([$mine['order_id']], array_column($resp['orders'], 'order_id'));
    }

    public function test_cancel_ownership_release_and_idempotency(): void
    {
        $device = str_repeat('f', 16);
        $order = $this->createOrder('10.9.8.1', $device);
        $licKey = Order::query()->find($order['order_id'])->license_key;

        // Foreign device forbidden
        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.8.2'])
            ->postJson('/premium/order/cancel', ['device_id' => str_repeat('a', 16), 'order_id' => $order['order_id']])
            ->assertStatus(403);

        // Owner cancels -> license released
        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.8.3'])
            ->postJson('/premium/order/cancel', ['device_id' => $device, 'order_id' => $order['order_id']])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'cancelled' => true]);

        $this->assertNull(License::query()->find($licKey));
        $this->assertSame('cancelled', Order::query()->find($order['order_id'])->status);

        // Paid order cancel is idempotent with already=paid
        $paid = $this->createOrder('10.9.8.4', $device);
        $this->withHeaders(['X-Forwarded-For' => '10.9.8.5'])
            ->postJson('/premium/webhook', [
                'order_id' => $paid['order_id'],
                'gross_amount' => $paid['gross_amount'],
                'signature' => $this->sign($paid['order_id'], $paid['gross_amount']),
            ])
            ->assertOk();

        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.8.6'])
            ->postJson('/premium/order/cancel', ['device_id' => $device, 'order_id' => $paid['order_id']])
            ->assertOk()
            ->assertJsonPath('already', 'paid');
    }

    public function test_webhook_signature_amount_matching_and_anti_replay(): void
    {
        $order = $this->createOrder('10.9.4.1', str_repeat('d', 16), 'yearly');

        // Bad signature
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.2'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'signature' => 'bad',
            ])
            ->assertStatus(403);

        // Mismatched amount for known order
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.3'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => '9999.99',
                'signature' => $this->sign($order['order_id'], '9999.99'),
            ])
            ->assertStatus(409);

        // Non-settlement status ignored
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.4'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'status' => 'pending',
                'signature' => $this->sign($order['order_id'], $order['gross_amount']),
            ])
            ->assertOk()
            ->assertJson(['status' => 'ignored']);

        // Stale timestamp rejected
        $oldTs = CarbonImmutable::now('UTC')->timestamp - 3600;
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.5'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'timestamp' => $oldTs,
                'signature' => $this->sign($order['order_id'], $order['gross_amount'], $oldTs),
            ])
            ->assertStatus(403);

        // Timestamp outside signature rejected
        $nowTs = CarbonImmutable::now('UTC')->timestamp;
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.6'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'timestamp' => $nowTs,
                'signature' => $this->sign($order['order_id'], $order['gross_amount']),
            ])
            ->assertStatus(403);

        // Valid timestamped signature activates order and exposes license on status endpoint
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.7'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'timestamp' => $nowTs,
                'signature' => $this->sign($order['order_id'], $order['gross_amount'], $nowTs),
            ])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'paid' => true]);

        $status = $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->getJson("/premium/order/{$order['order_id']}")
            ->assertOk()
            ->json();
        $this->assertSame('paid', $status['status']);
        $this->assertNotEmpty($status['license_key']);
        $this->assertNotNull($status['expires_at']);
    }

    public function test_webhook_numeric_amount_fallback_and_stale_order_ignore(): void
    {
        $order = $this->createOrder('10.9.4.8', str_repeat('e', 16), 'monthly');
        $equiv = $order['gross_amount'].'.00';

        // Numeric equivalence ("6042" == "6042.00") without order_id
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.9'])
            ->postJson('/premium/webhook', [
                'gross_amount' => $equiv,
                'signature' => $this->sign('', $equiv),
            ])
            ->assertOk()
            ->assertJson(['paid' => true, 'order_id' => $order['order_id']]);

        // Fresh order aged > 48h must NOT match by amount fallback
        $staleOrder = $this->createOrder('10.9.4.10', str_repeat('e', 16), 'yearly');
        Order::query()->where('order_id', $staleOrder['order_id'])->update([
            'created_at' => CarbonImmutable::now('UTC')->subDays(3),
        ]);

        $this->withHeaders(['X-Forwarded-For' => '10.9.4.11'])
            ->postJson('/premium/webhook', [
                'gross_amount' => $staleOrder['gross_amount'],
                'signature' => $this->sign('', $staleOrder['gross_amount']),
            ])
            ->assertStatus(404);
    }

    public function test_rate_limit_burst_rejects_excess_per_ip_only(): void
    {
        // /premium/order allows 5 req / 60s
        for ($i = 0; $i < 5; $i++) {
            $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '99.9.9.9'])
                ->postJson('/premium/order', ['device_id' => 'bad', 'package_id' => 'monthly'])
                ->assertStatus(400);
        }

        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '99.9.9.9'])
            ->postJson('/premium/order', ['device_id' => 'bad', 'package_id' => 'monthly'])
            ->assertStatus(429);

        // Separate IP unaffected
        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '99.9.9.8'])
            ->postJson('/premium/order', ['device_id' => 'bad', 'package_id' => 'monthly'])
            ->assertStatus(400);
    }

    public function test_webhook_recovers_cancelled_order_and_accepts_integer_gross_amount(): void
    {
        $device = str_repeat('a', 16);
        $order = $this->createOrder('10.9.4.12', $device, 'monthly');

        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.4.12'])
            ->postJson('/premium/order/cancel', [
                'device_id' => $device,
                'order_id' => $order['order_id'],
            ])
            ->assertOk();

        $this->assertSame('cancelled', Order::query()->find($order['order_id'])->status);

        // Numeric integer gross_amount (not quoted string) + paid-after-cancel recovery
        $amtInt = (int) $order['gross_amount'];
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.13'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $amtInt,
                'signature' => $this->sign($order['order_id'], (string) $amtInt),
            ])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'paid' => true]);

        $recovered = Order::query()->find($order['order_id']);
        $this->assertSame('paid', $recovered->status);
        $this->assertNotNull($recovered->license_key);
        $this->assertTrue(License::query()->find($recovered->license_key)->isActive());
        // Unknown explicit order_id must NOT fall back to matching another pending order by amount
        $this->withHeaders(['X-Forwarded-For' => '10.9.4.14'])
            ->postJson('/premium/webhook', [
                'order_id' => 'unknown-order-id',
                'gross_amount' => $order['gross_amount'],
                'signature' => $this->sign('unknown-order-id', $order['gross_amount']),
            ])
            ->assertStatus(404);
    }

    public function test_concurrent_pending_orders_never_share_gross_amount_for_same_package(): void
    {
        $amounts = [];
        for ($d = 1; $d <= 2; $d++) {
            $device = str_repeat((string) $d, 16);
            for ($i = 0; $i < 3; $i++) {
                $created = $this->createOrder("10.9.8.{$d}{$i}", $device, 'monthly');
                $amounts[] = $created['gross_amount'];
            }
        }
        $this->assertCount(6, array_unique($amounts));
    }

    public function test_unpaid_order_license_cannot_be_redeemed_and_paid_license_preserves_days_on_revoke(): void
    {
        $device = str_repeat('a', 16);
        $order = $this->createOrder('10.9.10.1', $device, 'monthly');
        $storedOrder = Order::query()->find($order['order_id']);
        $reservedKey = $storedOrder->license_key;

        // Reserved unpaid license cannot be manually redeemed
        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.10.2'])
            ->postJson('/premium/redeem', [
                'key' => $reservedKey,
                'device_id' => $device,
            ])
            ->assertStatus(403);

        // Confirm via webhook -> days preserved as 30
        $this->withHeaders(['X-Forwarded-For' => '10.9.10.3'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'signature' => $this->sign($order['order_id'], $order['gross_amount']),
            ])
            ->assertOk();

        $paidLicense = License::query()->find($reservedKey);
        $this->assertSame(30, $paidLicense->days);

        // Admin revoke unbinds, then re-redeem on another device still sets 30-day expiry (NOT lifetime)
        $adminToken = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json('token');

        $this->withHeaders(['X-Admin-Token' => $adminToken])
            ->postJson('/premium/admin/license/revoke', [
                'key' => $reservedKey,
            ])->assertOk();

        $otherDevice = str_repeat('b', 16);
        $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => '10.9.10.4'])
            ->postJson('/premium/redeem', [
                'key' => $reservedKey,
                'device_id' => $otherDevice,
            ])
            ->assertOk();

        $reRedeemed = License::query()->find($reservedKey);
        $this->assertSame(30, $reRedeemed->days);
        $this->assertNotNull($reRedeemed->expires_at);
    }

    public function test_webhook_v2_signs_status_and_blocks_replay_and_optional_enforcement(): void
    {
        $device = str_repeat('a', 16);
        $order = $this->createOrder('10.9.11.1', $device, 'monthly');
        $nowTs = CarbonImmutable::now('UTC')->timestamp;
        $nonce = 'nonce_valid_123456';

        // Tampered status relative to signed status is rejected
        $this->withHeaders(['X-Forwarded-For' => '10.9.11.2'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'status' => 'settlement',
                'timestamp' => $nowTs,
                'nonce' => $nonce,
                'signature' => $this->signV2($order['order_id'], $order['gross_amount'], 'pending', $nowTs, $nonce),
            ])
            ->assertStatus(403);

        // Missing timestamp with nonce (v2) is rejected
        $this->withHeaders(['X-Forwarded-For' => '10.9.11.3'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'status' => 'settlement',
                'nonce' => $nonce,
                'signature' => $this->signV2($order['order_id'], $order['gross_amount'], 'settlement', $nowTs, $nonce),
            ])
            ->assertStatus(403);

        // Valid v2 webhook activates order
        $this->withHeaders(['X-Forwarded-For' => '10.9.11.4'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'status' => 'settlement',
                'timestamp' => $nowTs,
                'nonce' => $nonce,
                'signature' => $this->signV2($order['order_id'], $order['gross_amount'], 'settlement', $nowTs, $nonce),
            ])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'paid' => true]);

        // Replaying exact same nonce is blocked with 409
        $this->withHeaders(['X-Forwarded-For' => '10.9.11.5'])
            ->postJson('/premium/webhook', [
                'order_id' => $order['order_id'],
                'gross_amount' => $order['gross_amount'],
                'status' => 'settlement',
                'timestamp' => $nowTs,
                'nonce' => $nonce,
                'signature' => $this->signV2($order['order_id'], $order['gross_amount'], 'settlement', $nowTs, $nonce),
            ])
            ->assertStatus(409);

        // Optional strict v2 enforcement blocks legacy v1 while accepting v2
        $secondOrder = $this->createOrder('10.9.11.6', $device, 'yearly');
        config(['elsaver.webhook_require_v2' => true]);

        $this->withHeaders(['X-Forwarded-For' => '10.9.11.7'])
            ->postJson('/premium/webhook', [
                'order_id' => $secondOrder['order_id'],
                'gross_amount' => $secondOrder['gross_amount'],
                'timestamp' => $nowTs,
                'signature' => $this->sign($secondOrder['order_id'], $secondOrder['gross_amount'], $nowTs),
            ])
            ->assertStatus(403);

        $nonce2 = 'nonce_valid_789012';
        $this->withHeaders(['X-Forwarded-For' => '10.9.11.8'])
            ->postJson('/premium/webhook', [
                'gross_amount' => $secondOrder['gross_amount'],
                'status' => 'settlement',
                'timestamp' => $nowTs,
                'nonce' => $nonce2,
                'signature' => $this->signV2('', $secondOrder['gross_amount'], 'settlement', $nowTs, $nonce2),
            ])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'paid' => true, 'order_id' => $secondOrder['order_id']]);
    }
}
