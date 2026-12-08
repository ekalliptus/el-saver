<?php

namespace Tests\Feature;

use App\Models\License;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class LicenseAndTrialTest extends TestCase
{
    use RefreshDatabase;

    private function apiHeaders(string $ip = '10.9.1.1'): array
    {
        return [
            'X-Api-Key' => 'test-api-key',
            'X-Forwarded-For' => $ip,
        ];
    }

    public function test_redeem_binds_device_and_blocks_second_device(): void
    {
        $key = 'ELS-ABCD-EFGH-JKLM';
        License::query()->create(['license_key' => $key]);

        $this->withHeaders($this->apiHeaders('10.9.1.1'))
            ->postJson('/premium/redeem', ['key' => strtolower($key), 'device_id' => str_repeat('a', 16)])
            ->assertOk()
            ->assertJson(['status' => 'ok', 'premium' => true]);

        $this->withHeaders($this->apiHeaders('10.9.1.2'))
            ->postJson('/premium/redeem', ['key' => $key, 'device_id' => str_repeat('b', 16)])
            ->assertStatus(409);
    }

    public function test_redeem_rejects_unknown_key_and_bad_format(): void
    {
        $this->withHeaders($this->apiHeaders('10.9.2.1'))
            ->postJson('/premium/redeem', ['key' => 'ELS-ZZZZ-ZZZZ-ZZZZ', 'device_id' => str_repeat('a', 16)])
            ->assertStatus(404);

        $this->withHeaders($this->apiHeaders('10.9.2.2'))
            ->postJson('/premium/redeem', ['key' => 'NOT-A-KEY', 'device_id' => str_repeat('a', 16)])
            ->assertStatus(400);
    }

    public function test_expiry_status_for_unbound_active_and_expired_licenses(): void
    {
        $now = CarbonImmutable::now('UTC');

        $unbound = new License(['license_key' => 'ELS-0001-0001-0001']);
        $this->assertFalse($unbound->isActive());

        $perpetual = new License(['license_key' => 'ELS-0001-0001-0002', 'device_id' => str_repeat('a', 16)]);
        $this->assertTrue($perpetual->isActive());

        $future = new License([
            'license_key' => 'ELS-0001-0001-0003',
            'device_id' => str_repeat('a', 16),
            'expires_at' => $now->addDay(),
        ]);
        $this->assertTrue($future->isActive());

        $past = new License([
            'license_key' => 'ELS-0001-0001-0004',
            'device_id' => str_repeat('a', 16),
            'expires_at' => $now->subDay(),
        ]);
        $this->assertFalse($past->isActive());
    }

    public function test_trial_grants_then_is_idempotent(): void
    {
        $device = str_repeat('d', 16);

        $first = $this->withHeaders($this->apiHeaders('10.9.5.1'))
            ->postJson('/premium/trial', ['device_id' => $device])
            ->assertOk()
            ->json();

        $this->assertSame('active', $first['status']);
        $this->assertSame(1, License::query()->count());
        $entry = License::query()->first();
        $this->assertSame('trial', $entry->tag);
        $this->assertSame($device, $entry->device_id);

        $second = $this->withHeaders($this->apiHeaders('10.9.5.2'))
            ->postJson('/premium/trial', ['device_id' => $device])
            ->assertOk()
            ->json();

        $this->assertSame($first['trial_key'], $second['trial_key']);
        $this->assertSame(1, License::query()->count());
    }

    public function test_trial_rebinds_legacy_held_trial(): void
    {
        $legacy = str_repeat('a', 16);
        $current = str_repeat('b', 16);

        $first = $this->withHeaders($this->apiHeaders('10.9.5.3'))
            ->postJson('/premium/trial', ['device_id' => $legacy])
            ->assertOk()
            ->json();

        $second = $this->withHeaders($this->apiHeaders('10.9.5.4'))
            ->postJson('/premium/trial', ['device_id' => $current, 'legacy_device_id' => $legacy])
            ->assertOk()
            ->json();

        $this->assertSame($first['trial_key'], $second['trial_key']);
        $this->assertSame($current, License::query()->find($first['trial_key'])->device_id);
    }

    public function test_trial_expires_then_device_is_not_premium(): void
    {
        $device = str_repeat('e', 16);
        $resp = $this->withHeaders($this->apiHeaders('10.9.5.5'))
            ->postJson('/premium/trial', ['device_id' => $device])
            ->assertOk()
            ->json();

        $this->travel(4)->days();

        $this->assertSame('expired', License::query()->find($resp['trial_key'])->status());

        $this->withHeaders($this->apiHeaders('10.9.5.5'))
            ->postJson('/premium/verify', ['device_id' => $device])
            ->assertOk()
            ->assertJson(['premium' => false]);
    }

    public function test_trial_device_counts_as_premium_in_verify(): void
    {
        $device = str_repeat('f', 16);
        $this->withHeaders($this->apiHeaders('10.9.5.6'))
            ->postJson('/premium/trial', ['device_id' => $device])
            ->assertOk();

        $this->withHeaders($this->apiHeaders('10.9.5.6'))
            ->postJson('/premium/verify', ['device_id' => $device])
            ->assertOk()
            ->assertJson(['premium' => true]);
    }

    public function test_verify_migrates_legacy_binding_only_for_matching_legacy_id(): void
    {
        $legacy = str_repeat('a', 16);
        $current = str_repeat('b', 16);
        License::query()->create(['license_key' => 'ELS-AAAA-BBBB-CCCC', 'device_id' => $legacy]);

        $this->withHeaders($this->apiHeaders('10.9.6.1'))
            ->postJson('/premium/verify', ['device_id' => $current, 'legacy_device_id' => $legacy])
            ->assertOk()
            ->assertJson(['premium' => true]);

        $this->assertSame($current, License::query()->find('ELS-AAAA-BBBB-CCCC')->device_id);

        // Foreign device cannot claim someone else's license via forged legacy_device_id mismatch.
        License::query()->create(['license_key' => 'ELS-AAAA-BBBB-CCCD', 'device_id' => str_repeat('c', 16)]);
        $this->withHeaders($this->apiHeaders('10.9.6.2'))
            ->postJson('/premium/verify', ['device_id' => str_repeat('d', 16), 'legacy_device_id' => str_repeat('e', 16)])
            ->assertOk()
            ->assertJson(['premium' => false]);
        $this->assertSame(str_repeat('c', 16), License::query()->find('ELS-AAAA-BBBB-CCCD')->device_id);
    }

    public function test_redeem_rebinds_legacy_bound_key_and_blocks_foreign(): void
    {
        $key = 'ELS-DDDD-EEEE-FFFF';
        License::query()->create(['license_key' => $key, 'device_id' => str_repeat('a', 16)]);

        $this->withHeaders($this->apiHeaders('10.9.6.3'))
            ->postJson('/premium/redeem', [
                'key' => $key,
                'device_id' => str_repeat('b', 16),
                'legacy_device_id' => str_repeat('a', 16),
            ])
            ->assertOk()
            ->assertJson(['premium' => true]);
        $this->assertSame(str_repeat('b', 16), License::query()->find($key)->device_id);

        $key2 = 'ELS-GGGG-HHHH-IIII';
        License::query()->create(['license_key' => $key2, 'device_id' => str_repeat('a', 16)]);
        $this->withHeaders($this->apiHeaders('10.9.6.4'))
            ->postJson('/premium/redeem', [
                'key' => $key2,
                'device_id' => str_repeat('b', 16),
                'legacy_device_id' => str_repeat('c', 16),
            ])
            ->assertStatus(409);
    }

    public function test_redeem_rejects_expired_license(): void
    {
        $key = 'ELS-EXP1-0000-0001';
        $device = str_repeat('e', 16);
        License::query()->create([
            'license_key' => $key,
            'device_id' => $device,
            'days' => 30,
            'redeemed_at' => CarbonImmutable::now('UTC')->subDays(40),
            'expires_at' => CarbonImmutable::now('UTC')->subDays(10),
        ]);

        $this->withHeaders($this->apiHeaders('10.9.6.5'))
            ->postJson('/premium/redeem', ['key' => $key, 'device_id' => $device])
            ->assertStatus(410);
    }
}
