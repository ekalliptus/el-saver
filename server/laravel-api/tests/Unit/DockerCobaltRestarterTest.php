<?php

namespace Tests\Unit;

use App\Services\DockerCobaltRestarter;
use Illuminate\Support\Facades\Process;
use Tests\TestCase;

class DockerCobaltRestarterTest extends TestCase
{
    public function test_uses_sudo_helper_when_configured(): void
    {
        Process::fake();
        config([
            'elsaver.cobalt_restart_helper' => '/usr/local/sbin/elsaver-restart-cobalt',
            'elsaver.cobalt_container' => 'cobalt',
        ]);

        $ok = (new DockerCobaltRestarter())->restart();

        $this->assertTrue($ok);
        Process::assertRan(fn ($process) => $process->command === [
            'sudo',
            '-n',
            '/usr/local/sbin/elsaver-restart-cobalt',
        ]);
    }

    public function test_falls_back_to_docker_restart_when_helper_empty(): void
    {
        Process::fake();
        config([
            'elsaver.cobalt_restart_helper' => '',
            'elsaver.cobalt_container' => 'cobalt',
        ]);

        $ok = (new DockerCobaltRestarter())->restart();

        $this->assertTrue($ok);
        Process::assertRan(fn ($process) => $process->command === [
            'docker',
            'restart',
            'cobalt',
        ]);
    }

    public function test_rejects_invalid_container_name(): void
    {
        Process::fake();
        config(['elsaver.cobalt_restart_helper' => '']);

        foreach (['--help', 'cobalt; id', '', '../cobalt'] as $bad) {
            config(['elsaver.cobalt_container' => $bad]);
            $this->assertFalse((new DockerCobaltRestarter())->restart());
        }

        Process::assertNothingRan();
    }
}
