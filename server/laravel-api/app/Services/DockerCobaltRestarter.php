<?php

namespace App\Services;

use Illuminate\Support\Facades\Process;
use Throwable;

class DockerCobaltRestarter implements CobaltRestarter
{
    public function restart(): bool
    {
        try {
            $helper = trim((string) config('elsaver.cobalt_restart_helper', ''));
            if ($helper !== '') {
                $result = Process::timeout(30)->run(['sudo', '-n', $helper]);

                return $result->successful();
            }

            $container = trim((string) config('elsaver.cobalt_container', 'cobalt'));
            if (preg_match('/^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,63}$/', $container) !== 1) {
                return false;
            }

            $result = Process::timeout(30)->run(['docker', 'restart', $container]);

            return $result->successful();
        } catch (Throwable) {
            return false;
        }
    }
}
