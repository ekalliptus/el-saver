<?php

namespace App\Services;

use Illuminate\Support\Facades\Process;
use Throwable;

class DockerCobaltRestarter implements CobaltRestarter
{
    public function restart(): bool
    {
        try {
            $container = (string) config('elsaver.cobalt_container', 'cobalt');
            $result = Process::timeout(30)->run(['docker', 'restart', $container]);

            return $result->successful();
        } catch (Throwable) {
            return false;
        }
    }
}
