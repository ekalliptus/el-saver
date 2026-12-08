<?php

namespace Tests\Feature;

use App\Models\AdminCredential;
use App\Models\AdminLog;
use App\Models\AdminSession;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;
use Tests\TestCase;

class AdminAuthAndRotationTest extends TestCase
{
    use RefreshDatabase;

    public function test_login_falls_back_to_env_when_no_db_credential_exists(): void
    {
        $this->postJson('/premium/admin/login', [
            'admin_key' => 'wrong-admin-key',
        ])->assertStatus(403);

        $login = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json();

        $this->assertSame('ok', $login['status']);
        $this->assertMatchesRegularExpression('/^[a-f0-9]{64}$/', $login['token']);
        $this->assertSame('env', $login['key_source']);
        $this->assertFalse($login['must_rotate']);

        $this->withHeaders(['X-Admin-Token' => $login['token']])
            ->postJson('/premium/admin/orders/all')
            ->assertOk();

        $this->withHeaders(['X-Admin-Token' => $login['token']])
            ->postJson('/premium/admin/session')
            ->assertOk()
            ->assertJson([
                'status' => 'ok',
                'key_source' => 'env',
                'must_rotate' => false,
            ]);
    }

    public function test_key_change_validates_current_key_length_and_uniqueness(): void
    {
        $token = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json('token');

        $this->withHeaders(['X-Admin-Token' => $token])
            ->postJson('/premium/admin/key/change', [
                'current_admin_key' => 'wrong-current',
                'new_admin_key' => 'new-strong-secret-key-9999',
            ])->assertStatus(403);

        $this->withHeaders(['X-Admin-Token' => $token])
            ->postJson('/premium/admin/key/change', [
                'current_admin_key' => 'test-admin-key',
                'new_admin_key' => 'too-short',
            ])->assertStatus(400);

        $this->withHeaders(['X-Admin-Token' => $token])
            ->postJson('/premium/admin/key/change', [
                'current_admin_key' => 'test-admin-key',
                'new_admin_key' => '15-char-key-123',
            ])->assertStatus(400);

        // Same key as active key must be rejected
        $this->withHeaders(['X-Admin-Token' => $token])
            ->postJson('/premium/admin/key/change', [
                'current_admin_key' => 'test-admin-key',
                'new_admin_key' => 'test-admin-key',
            ])->assertStatus(400);
    }

    public function test_key_change_rotates_credential_disables_env_key_and_invalidates_prior_sessions(): void
    {
        $sessionA = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json('token');

        $sessionB = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json('token');

        $newKey = 'rotated-super-secret-admin-key-2026';

        $rotated = $this->withHeaders(['X-Admin-Token' => $sessionA])
            ->postJson('/premium/admin/key/change', [
                'current_admin_key' => 'test-admin-key',
                'new_admin_key' => $newKey,
            ])->assertOk()->json();

        $this->assertSame('ok', $rotated['status']);
        $this->assertSame('database', $rotated['key_source']);
        $this->assertFalse($rotated['must_rotate']);
        $this->assertNotNull($rotated['key_rotated_at']);
        $this->assertMatchesRegularExpression('/^[a-f0-9]{64}$/', $rotated['token']);
        $this->assertNotSame($sessionA, $rotated['token']);

        // Old .env key and body admin_key fallback are both disabled
        $this->flushHeaders()
            ->postJson('/premium/admin/login', [
                'admin_key' => 'test-admin-key',
            ])->assertStatus(403);

        $this->flushHeaders()
            ->postJson('/premium/admin/orders/all', [
                'admin_key' => 'test-admin-key',
            ])->assertStatus(401);

        // Prior sessions A & B are invalidated
        $this->withHeaders(['X-Admin-Token' => $sessionA])
            ->postJson('/premium/admin/session')
            ->assertStatus(401);

        $this->withHeaders(['X-Admin-Token' => $sessionB])
            ->postJson('/premium/admin/orders/all')
            ->assertStatus(401);

        // Reissued token works immediately
        $this->withHeaders(['X-Admin-Token' => $rotated['token']])
            ->postJson('/premium/admin/orders/all')
            ->assertOk();

        // New key can log in
        $this->postJson('/premium/admin/login', [
            'admin_key' => $newKey,
        ])->assertOk();

        // Audit log records action without plaintext key
        $log = AdminLog::query()->latest('id')->first();
        $this->assertNotNull($log);
        $this->assertSame('change-admin-key', $log->action);
        $this->assertStringNotContainsString($newKey, (string) $log->detail);
    }

    public function test_logout_revokes_active_session(): void
    {
        $token = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json('token');

        $this->withHeaders(['X-Admin-Token' => $token])
            ->postJson('/premium/admin/logout')
            ->assertOk()
            ->assertJson(['status' => 'ok', 'revoked' => true]);

        $this->withHeaders(['X-Admin-Token' => $token])
            ->postJson('/premium/admin/session')
            ->assertStatus(401);
    }

    public function test_artisan_set_admin_key_generates_must_rotate_key_and_revokes_sessions(): void
    {
        $oldToken = $this->postJson('/premium/admin/login', [
            'admin_key' => 'test-admin-key',
        ])->assertOk()->json('token');

        $exit = Artisan::call('elsaver:set-admin-key', [
            '--generate' => true,
            '--must-rotate' => true,
        ]);
        $this->assertSame(0, $exit);

        $output = Artisan::output();
        $this->assertMatchesRegularExpression('/ADMIN_KEY=(elsadm_[A-Za-z0-9\-_]+)/', $output);
        preg_match('/ADMIN_KEY=(elsadm_[A-Za-z0-9\-_]+)/', $output, $matches);
        $generatedKey = $matches[1];

        $this->assertSame(0, AdminSession::query()->count());
        $this->assertTrue(AdminCredential::query()->find(1)->must_rotate);

        $this->withHeaders(['X-Admin-Token' => $oldToken])
            ->postJson('/premium/admin/session')
            ->assertStatus(401);

        $login = $this->postJson('/premium/admin/login', [
            'admin_key' => $generatedKey,
        ])->assertOk()->json();

        $this->assertTrue($login['must_rotate']);
        $this->assertSame('database', $login['key_source']);

        // While must_rotate is true, only session/logout/key-change are permitted
        $this->withHeaders(['X-Admin-Token' => $login['token']])
            ->postJson('/premium/admin/session')
            ->assertOk();

        $this->withHeaders(['X-Admin-Token' => $login['token']])
            ->postJson('/premium/admin/orders/all')
            ->assertStatus(403);
    }
}
