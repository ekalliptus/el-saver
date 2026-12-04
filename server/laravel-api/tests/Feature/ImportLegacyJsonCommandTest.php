<?php

namespace Tests\Feature;

use App\Models\AdminLog;
use App\Models\License;
use App\Models\Order;
use App\Models\PlatformCookie;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class ImportLegacyJsonCommandTest extends TestCase
{
    use RefreshDatabase;

    private string $tempDir;

    protected function setUp(): void
    {
        parent::setUp();
        $this->tempDir = sys_get_temp_dir().DIRECTORY_SEPARATOR.'elsaver_import_'.bin2hex(random_bytes(4));
        mkdir($this->tempDir, 0700, true);
    }

    protected function tearDown(): void
    {
        foreach (glob($this->tempDir.DIRECTORY_SEPARATOR.'*') ?: [] as $f) {
            @unlink($f);
        }
        @rmdir($this->tempDir);
        parent::tearDown();
    }

    public function test_import_command_dry_run_and_idempotent_import(): void
    {
        file_put_contents($this->tempDir.DIRECTORY_SEPARATOR.'premium-licenses.json', json_encode([
            'ELS-1111-2222-3333' => [
                'device_id' => str_repeat('a', 16),
                'redeemed_at' => '2026-01-01T00:00:00',
                'expires_at' => '2027-01-01T00:00:00+00:00',
                'days' => 365,
                'note' => 'migrated',
            ],
        ]));

        file_put_contents($this->tempDir.DIRECTORY_SEPARATOR.'premium-orders.json', json_encode([
            'abcdef0123456789' => [
                'device_id' => str_repeat('a', 16),
                'package_id' => 'yearly',
                'price' => 20000,
                'gross_amount' => '20042',
                'status' => 'paid',
                'license' => 'ELS-1111-2222-3333',
                'created_at' => '2026-01-01T00:00:00+00:00',
                'paid_at' => '2026-01-01T00:05:00+00:00',
            ],
        ]));

        file_put_contents($this->tempDir.DIRECTORY_SEPARATOR.'admin-log.json', json_encode([
            ['ts' => '2026-01-01T00:05:00+00:00', 'action' => 'confirm', 'detail' => 'order abcdef0123456789'],
        ]));

        file_put_contents($this->tempDir.DIRECTORY_SEPARATOR.'cookies.json', json_encode([
            'youtube' => ['SID=s1; HSID=h1'],
        ]));

        $this->artisan('elsaver:import-json', ['--dir' => $this->tempDir, '--dry-run' => true])
            ->assertExitCode(0);
        $this->assertSame(0, License::query()->count());

        $this->artisan('elsaver:import-json', ['--dir' => $this->tempDir])
            ->assertExitCode(0);

        $this->assertSame(1, License::query()->count());
        $this->assertSame(1, Order::query()->count());
        $this->assertSame(1, AdminLog::query()->count());
        $this->assertSame(1, PlatformCookie::query()->count());
        $this->assertSame('SID=s1; HSID=h1', PlatformCookie::query()->find('youtube')->cookie_payload);

        // Re-running must be idempotent without creating duplicate log or license rows
        $this->artisan('elsaver:import-json', ['--dir' => $this->tempDir, '--no-backup' => true])
            ->assertExitCode(0);

        $this->assertSame(1, License::query()->count());
        $this->assertSame(1, Order::query()->count());
        $this->assertSame(1, AdminLog::query()->count());
        $this->assertSame(1, PlatformCookie::query()->count());
    }
}
