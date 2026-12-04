<?php

namespace App\Console\Commands;

use App\Services\CookieSyncService;
use Illuminate\Console\Command;

class SyncCookiesCommand extends Command
{
    protected $signature = 'elsaver:sync-cookies';

    protected $description = 'Materialize encrypted DB cookies to Cobalt cookies.json and yt-dlp Netscape *.txt files';

    public function handle(CookieSyncService $cookieSync): int
    {
        $count = $cookieSync->syncAllToDisk();
        $this->info("Synced {$count} platform cookie(s) to disk.");

        return self::SUCCESS;
    }
}
