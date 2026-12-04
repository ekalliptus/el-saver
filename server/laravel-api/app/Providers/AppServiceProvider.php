<?php

namespace App\Providers;

use App\Services\CobaltRestarter;
use App\Services\DockerCobaltRestarter;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        $this->app->bind(CobaltRestarter::class, DockerCobaltRestarter::class);
    }

    public function boot(): void
    {
        //
    }
}
