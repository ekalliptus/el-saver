<?php

namespace Tests\Feature;

use App\Services\CobaltRestarter;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class CookieSyncTest extends TestCase
{
    use RefreshDatabase;

    private string $tempDir;

    protected function setUp(): void
    {
        parent::setUp();
        $this->tempDir = sys_get_temp_dir().DIRECTORY_SEPARATOR.'elsaver_cookie_'.bin2hex(random_bytes(4));
        mkdir($this->tempDir, 0700, true);
        config([
            'elsaver.cookie_path' => $this->tempDir.DIRECTORY_SEPARATOR.'cookies.json',
            'elsaver.cookie_dir' => $this->tempDir.DIRECTORY_SEPARATOR.'cookies',
        ]);
        $this->app->instance(CobaltRestarter::class, new class implements CobaltRestarter
        {
            public bool $called = false;

            public function restart(): bool
            {
                $this->called = true;

                return false;
            }
        });
    }

    protected function tearDown(): void
    {
        $this->removeDir($this->tempDir);
        parent::tearDown();
    }

    private function removeDir(string $dir): void
    {
        if (! is_dir($dir)) {
            return;
        }
        foreach (scandir($dir) ?: [] as $entry) {
            if ($entry === '.' || $entry === '..') {
                continue;
            }
            $path = $dir.DIRECTORY_SEPARATOR.$entry;
            is_dir($path) ? $this->removeDir($path) : @unlink($path);
        }
        @rmdir($dir);
    }

    public function test_bilibili_global_uses_bilibili_tv_domain_without_guessed_keys(): void
    {
        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/cookies', [
                'platform' => 'bilibili',
                'cookies' => 'SESSDATA=value; bili_jct=csrf',
            ])
            ->assertOk()
            ->assertJsonPath('status', 'ok')
            ->assertJsonPath('platform', 'bilibili');

        $netscapePath = config('elsaver.cookie_dir').DIRECTORY_SEPARATOR.'bilibili.txt';
        $this->assertFileExists($netscapePath);
        $lines = file($netscapePath, FILE_IGNORE_NEW_LINES);
        $cookieLines = array_values(array_filter($lines, fn (string $l) => ! str_starts_with($l, '#')));
        $this->assertNotEmpty($cookieLines);
        foreach ($cookieLines as $line) {
            $this->assertStringStartsWith(".bilibili.tv\tTRUE\t", $line);
        }
        $joined = implode("\n", $cookieLines);
        $this->assertStringContainsString("\tSESSDATA\tvalue", $joined);
        $this->assertStringContainsString("\tbili_jct\tcsrf", $joined);
    }

    public function test_meta_platforms_require_complete_auth_cookie_sets(): void
    {
        foreach ([
            'instagram' => 'sessionid=s',
            'facebook' => 'c_user=1',
        ] as $platform => $cookies) {
            $this->withHeaders(['X-Api-Key' => 'test-api-key'])
                ->postJson('/cookies', [
                    'platform' => $platform,
                    'cookies' => $cookies,
                ])
                ->assertStatus(400);
        }
    }

    public function test_complete_instagram_cookie_set_is_accepted_and_listed(): void
    {
        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/cookies', [
                'platform' => 'instagram',
                'cookies' => 'sessionid=s; ds_user_id=1; csrftoken=c',
            ])
            ->assertOk()
            ->assertJson([
                'status' => 'ok',
                'platform' => 'instagram',
                'cobalt_restarted' => false,
            ]);

        $this->assertFileExists(config('elsaver.cookie_path'));

        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->getJson('/cookies')
            ->assertOk()
            ->assertJsonPath('platforms.instagram.has_cookies', true)
            ->assertJsonPath('platforms.instagram.cookie_count', 3)
            ->assertJsonPath('platforms.instagram.cookie_keys', ['sessionid', 'ds_user_id', 'csrftoken']);
    }

    public function test_rejects_netscape_control_character_injection(): void
    {
        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/cookies', [
                'platform' => 'instagram',
                'cookies' => "sessionid=s; ds_user_id=1; name=value\n.example\tTRUE\tvalue",
            ])
            ->assertStatus(400);
    }

    public function test_delete_rejects_unknown_platform(): void
    {
        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->deleteJson('/cookies/../evil')
            ->assertStatus(400);
    }

    public function test_delete_removes_cookies_and_netscape_file(): void
    {
        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/cookies', [
                'platform' => 'tiktok',
                'cookies' => 'sessionid=tt1',
            ])
            ->assertOk();

        $netscapePath = config('elsaver.cookie_dir').DIRECTORY_SEPARATOR.'tiktok.txt';
        $this->assertFileExists($netscapePath);

        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->deleteJson('/cookies/tiktok')
            ->assertOk()
            ->assertJson(['status' => 'ok', 'platform' => 'tiktok', 'deleted' => true]);

        $this->assertFileDoesNotExist($netscapePath);
    }

    public function test_missing_or_wrong_api_key_returns_401(): void
    {
        $this->getJson('/cookies')->assertStatus(401)->assertJson(['detail' => 'Invalid API key']);
        $this->withHeaders(['X-Api-Key' => 'wrong'])
            ->postJson('/restart-cobalt')
            ->assertStatus(401)
            ->assertJson(['detail' => 'Invalid API key']);
    }

    public function test_health_and_restart_cobalt_endpoints(): void
    {
        $this->getJson('/health')
            ->assertOk()
            ->assertJson([
                'status' => 'ok',
                'cookie_store_exists' => false,
                'database' => 'ok',
            ]);

        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/restart-cobalt')
            ->assertOk()
            ->assertJson(['status' => 'ok', 'restarted' => false]);
    }

    public function test_sync_cookies_command_regenerates_disk_files(): void
    {
        $this->withHeaders(['X-Api-Key' => 'test-api-key'])
            ->postJson('/cookies', [
                'platform' => 'youtube',
                'cookies' => 'SID=abc; HSID=xyz',
            ])
            ->assertOk();

        @unlink(config('elsaver.cookie_path'));
        $netscape = config('elsaver.cookie_dir').DIRECTORY_SEPARATOR.'youtube.txt';
        @unlink($netscape);

        $this->artisan('elsaver:sync-cookies')->assertExitCode(0);

        $this->assertFileExists(config('elsaver.cookie_path'));
        $this->assertFileExists($netscape);
    }
}
