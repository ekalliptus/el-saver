<?php

namespace Tests\Feature;

use App\Models\License;
use App\Models\Order;
use App\Services\LicenseService;
use App\Services\QrisService;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class AdminDashboardTest extends TestCase
{
    use RefreshDatabase;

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
        config([
            'elsaver.static_qris' => $withoutCrc.$qris->crc16($withoutCrc),
        ]);
    }

    private function createOrder(?string $device = null, string $ip = '10.9.9.1'): array
    {
        return $this->withHeaders(['X-Api-Key' => 'test-api-key', 'X-Forwarded-For' => $ip])
            ->postJson('/premium/order', [
                'device_id' => $device ?? str_repeat('a', 16),
                'package_id' => 'monthly',
            ])
            ->assertOk()
            ->json();
    }

    private function adminHeaders(): array
    {
        $token = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json('token');

        return ['X-Admin-Token' => $token];
    }

    public function test_admin_confirm_requires_admin_token_activates_and_is_idempotent(): void
    {
        $order = $this->createOrder();
        $headers = $this->adminHeaders();

        $this->withHeaders(['X-Admin-Token' => 'invalid-token'])
            ->postJson('/premium/admin/confirm', ['order_id' => $order['order_id']])
            ->assertStatus(401);

        $this->postJson('/premium/admin/confirm', [
            'admin_key' => 'test-admin-key',
            'order_id' => $order['order_id'],
        ])->assertStatus(401);

        $this->withHeaders($headers)
            ->postJson('/premium/admin/confirm', ['order_id' => $order['order_id']])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'paid' => true]);

        $stored = Order::query()->find($order['order_id']);
        $lic = License::query()->find($stored->license_key);
        $this->assertSame(str_repeat('a', 16), $lic->device_id);
        $this->assertNotNull($lic->expires_at);

        $this->withHeaders($headers)
            ->postJson('/premium/admin/confirm', ['order_id' => $order['order_id']])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'already_paid' => true]);
    }

    public function test_license_create_validates_days_and_sets_expiry_at_redemption(): void
    {
        $headers = $this->adminHeaders();

        $this->withHeaders($headers)
            ->postJson('/premium/admin/license/create', ['days' => 7])
            ->assertStatus(400);

        $created30 = $this->withHeaders($headers)
            ->postJson('/premium/admin/license/create', ['days' => 30, 'note' => 'giveaway'])
            ->assertOk()
            ->json();

        $this->assertMatchesRegularExpression(LicenseService::LICENSE_RE, $created30['key']);
        $entry30 = License::query()->find($created30['key']);
        $this->assertNull($entry30->device_id);
        $this->assertSame(30, $entry30->days);
        $this->assertSame('giveaway', $entry30->note);

        // Expiry begins at redemption
        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/premium/redeem', ['key' => $created30['key'], 'device_id' => str_repeat('a', 16)])
            ->assertOk();
        $entry30->refresh();
        $this->assertNotNull($entry30->expires_at);
        $this->assertLessThan(60, abs($entry30->expires_at->diffInSeconds(CarbonImmutable::now('UTC')->addDays(30))));

        // Lifetime key stays perpetual (expires_at = null)
        $createdLifetime = $this->withHeaders($headers)
            ->postJson('/premium/admin/license/create', ['days' => null])
            ->assertOk()
            ->json();

        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/premium/redeem', ['key' => $createdLifetime['key'], 'device_id' => str_repeat('b', 16)])
            ->assertOk();
        $this->assertNull(License::query()->find($createdLifetime['key'])->expires_at);
    }

    public function test_license_list_filters_revoke_delete_and_excludes_pending_reservations(): void
    {
        $headers = $this->adminHeaders();

        // Pending order creates an internal reservation key that must NOT appear in /licenses unbound list
        $this->createOrder(str_repeat('9', 16), '10.9.9.19');

        $c1 = $this->withHeaders($headers)->postJson('/premium/admin/license/create', ['days' => 365])->json();
        $c2 = $this->withHeaders($headers)->postJson('/premium/admin/license/create', [])->json();

        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/premium/redeem', ['key' => $c1['key'], 'device_id' => str_repeat('a', 16)])
            ->assertOk();

        License::query()->create([
            'license_key' => 'ELS-OLD0-0000-0000',
            'device_id' => str_repeat('b', 16),
            'redeemed_at' => CarbonImmutable::parse('2024-01-01T00:00:00+00:00'),
            'expires_at' => CarbonImmutable::parse('2024-01-02T00:00:00+00:00'),
        ]);

        $this->assertCount(3, $this->withHeaders($headers)->postJson('/premium/admin/licenses', [])->json('licenses'));
        $this->assertCount(1, $this->withHeaders($headers)->postJson('/premium/admin/licenses', ['status' => 'unbound'])->json('licenses'));
        $this->assertCount(2, $this->withHeaders($headers)->postJson('/premium/admin/licenses', ['status' => 'bound'])->json('licenses'));
        $this->assertCount(1, $this->withHeaders($headers)->postJson('/premium/admin/licenses', ['status' => 'active'])->json('licenses'));
        $this->assertCount(1, $this->withHeaders($headers)->postJson('/premium/admin/licenses', ['status' => 'expired'])->json('licenses'));
        $this->withHeaders($headers)->postJson('/premium/admin/licenses', ['status' => 'bogus'])->assertStatus(400);

        // Revoke unbinds & clears expiry so another device can redeem
        $this->withHeaders($headers)
            ->postJson('/premium/admin/license/revoke', ['key' => strtolower($c1['key'])])
            ->assertOk()
            ->assertJson(['unbound' => true]);

        $revoked = License::query()->find($c1['key']);
        $this->assertNull($revoked->device_id);
        $this->assertNull($revoked->expires_at);

        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/premium/redeem', ['key' => $c1['key'], 'device_id' => str_repeat('d', 16)])
            ->assertOk()
            ->assertJson(['premium' => true]);
        $this->assertNotNull(License::query()->find($c1['key'])->expires_at);

        // Delete removes key; unknown returns 404
        $this->withHeaders($headers)
            ->postJson('/premium/admin/license/delete', ['key' => $c2['key']])
            ->assertOk()
            ->assertJson(['deleted' => true]);
        $this->assertNull(License::query()->find($c2['key']));

        $this->withHeaders($headers)->postJson('/premium/admin/license/revoke', ['key' => 'ELS-ZZZZ-ZZZZ-ZZZZ'])->assertStatus(404);
        $this->withHeaders($headers)->postJson('/premium/admin/license/delete', ['key' => 'ELS-ZZZZ-ZZZZ-ZZZZ'])->assertStatus(404);
    }

    public function test_orders_all_lists_every_status_with_summary_and_filters(): void
    {
        $headers = $this->adminHeaders();

        $paid = $this->createOrder(str_repeat('a', 16), '10.9.9.10');
        $this->travel(1)->seconds();
        $this->createOrder(str_repeat('b', 16), '10.9.9.11');
        $this->travel(1)->seconds();
        $cancelled = $this->createOrder(str_repeat('c', 16), '10.9.9.12');

        $sig = hash_hmac('sha256', "{$paid['order_id']}|{$paid['gross_amount']}", 'test-whsec');
        $this->postJson('/premium/webhook', [
            'order_id' => $paid['order_id'],
            'gross_amount' => $paid['gross_amount'],
            'signature' => $sig,
        ])->assertOk();

        $this->withHeaders($headers)
            ->postJson('/premium/admin/order/cancel', ['order_id' => $cancelled['order_id']])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'cancelled' => true]);

        $all = $this->withHeaders($headers)
            ->postJson('/premium/admin/orders/all', [])
            ->assertOk()
            ->json();

        $this->assertSame($cancelled['order_id'], $all['orders'][0]['order_id']);
        $this->assertSame(3, $all['summary']['total']);
        $this->assertSame(1, $all['summary']['paid']);
        $this->assertSame(1, $all['summary']['pending']);
        $this->assertSame(1, $all['summary']['cancelled']);
        $this->assertSame(1, $all['summary']['paid_today']);
        $this->assertSame((int) $paid['gross_amount'], $all['summary']['revenue_7d']);
        $this->assertSame((int) $paid['gross_amount'], $all['summary']['revenue_30d']);

        $this->assertCount(1, $this->withHeaders($headers)->postJson('/premium/admin/orders/all', ['status' => 'pending'])->json('orders'));
        $this->assertCount(2, $this->withHeaders($headers)->postJson('/premium/admin/orders/all', ['limit' => 2])->json('orders'));
        $this->withHeaders($headers)->postJson('/premium/admin/orders/all', ['status' => 'bogus'])->assertStatus(400);
    }

    public function test_admin_log_append_list_validation_cap_and_ids(): void
    {
        $headers = $this->adminHeaders();

        $this->withHeaders($headers)
            ->postJson('/premium/admin/log', ['action' => '   '])
            ->assertStatus(400);

        config(['elsaver.admin_log_max_entries' => 3]);
        for ($i = 0; $i < 5; $i++) {
            $this->withHeaders($headers)
                ->postJson('/premium/admin/log', [
                    'action' => "act-{$i}",
                    'detail' => $i === 4 ? 'latest detail' : null,
                ])
                ->assertOk();
        }

        $entries = $this->withHeaders($headers)
            ->postJson('/premium/admin/log/list', ['limit' => 10])
            ->assertOk()
            ->json('entries');

        $this->assertSame(['act-4', 'act-3', 'act-2'], array_column($entries, 'action'));
        $this->assertSame('latest detail', $entries[0]['detail']);
        $this->assertArrayHasKey('id', $entries[0]);
    }

    public function test_admin_webhook_test_dry_run_does_not_settle_order_and_logs(): void
    {
        $headers = $this->adminHeaders();
        $order = $this->createOrder(str_repeat('f', 16), '10.9.9.25');

        $res = $this->withHeaders($headers)
            ->postJson('/premium/admin/webhook/test', [
                'gross_amount' => $order['gross_amount'],
                'dry_run' => true,
            ])
            ->assertOk()
            ->json();

        $this->assertTrue($res['dry_run']);
        $this->assertTrue($res['matched']);
        $this->assertSame($order['order_id'], $res['order_id']);
        $this->assertSame('pending', Order::query()->find($order['order_id'])->status);

        $entries = $this->withHeaders($headers)->postJson('/premium/admin/log/list', [])->json('entries');
        $this->assertSame('webhook-test', $entries[0]['action']);
    }

    public function test_all_admin_endpoints_reject_missing_or_invalid_token(): void
    {
        $endpoints = [
            ['/premium/admin/confirm', ['order_id' => 'abc']],
            ['/premium/admin/order/cancel', ['order_id' => 'abc']],
            ['/premium/admin/webhook/test', ['gross_amount' => '15037']],
            ['/premium/admin/orders', []],
            ['/premium/admin/orders/all', []],
            ['/premium/admin/licenses', []],
            ['/premium/admin/license/create', ['days' => 30]],
            ['/premium/admin/license/revoke', ['key' => 'ELS-AAAA-BBBB-CCCC']],
            ['/premium/admin/license/delete', ['key' => 'ELS-AAAA-BBBB-CCCC']],
            ['/premium/admin/log', ['action' => 'x', 'detail' => 'y']],
            ['/premium/admin/log/list', []],
        ];

        foreach ($endpoints as [$uri, $payload]) {
            $this->postJson($uri, $payload)->assertStatus(401);
            $this->withHeaders(['X-Admin-Token' => 'bad-token'])
                ->postJson($uri, $payload)
                ->assertStatus(401);
        }
    }

    public function test_admin_confirm_recovers_cancelled_order(): void
    {
        $headers = $this->adminHeaders();
        $device = str_repeat('e', 16);
        $order = $this->createOrder($device, '10.9.9.20');

        $this->withHeaders($headers)
            ->postJson('/premium/admin/order/cancel', ['order_id' => $order['order_id']])
            ->assertOk();

        $this->withHeaders($headers)
            ->postJson('/premium/admin/confirm', ['order_id' => $order['order_id']])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'paid' => true]);

        $confirmed = Order::query()->find($order['order_id']);
        $this->assertSame('paid', $confirmed->status);
        $this->assertNotNull($confirmed->license_key);
        $this->assertTrue(License::query()->find($confirmed->license_key)->isActive());
    }

    public function test_orders_all_window_aggregates_distinguish_today_7d_and_30d(): void
    {
        $headers = $this->adminHeaders();
        $oldOrder = $this->createOrder(str_repeat('1', 16), '10.9.9.21');
        $todayOrder = $this->createOrder(str_repeat('2', 16), '10.9.9.22');

        foreach ([$oldOrder, $todayOrder] as $o) {
            $this->withHeaders($headers)
                ->postJson('/premium/admin/confirm', ['order_id' => $o['order_id']])
                ->assertOk();
        }

        Order::query()->where('order_id', $oldOrder['order_id'])->update([
            'paid_at' => CarbonImmutable::now('UTC')->subDays(10),
        ]);

        $summary = $this->withHeaders($headers)
            ->postJson('/premium/admin/orders/all', [])
            ->assertOk()
            ->json('summary');

        $this->assertSame(2, $summary['paid']);
        $this->assertSame(1, $summary['paid_today']);
        $this->assertSame((int) $todayOrder['gross_amount'], $summary['revenue_today']);
        $this->assertSame(1, $summary['paid_7d']);
        $this->assertSame((int) $todayOrder['gross_amount'], $summary['revenue_7d']);
        $this->assertSame(2, $summary['paid_30d']);
        $this->assertSame(
            (int) $oldOrder['gross_amount'] + (int) $todayOrder['gross_amount'],
            $summary['revenue_30d']
        );
    }
}
