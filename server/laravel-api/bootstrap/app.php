<?php

use App\Exceptions\ApiException;
use App\Http\Middleware\ThrottlePerScope;
use App\Http\Middleware\VerifyAdminKey;
use App\Http\Middleware\VerifyApiKey;
use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;
use Illuminate\Http\Request;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        api: __DIR__.'/../routes/api.php',
        apiPrefix: '',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware): void {
        // Trust localhost Caddy reverse proxy so X-Forwarded-For yields real client IP.
        $middleware->trustProxies(at: ['127.0.0.1', '::1']);
        $middleware->alias([
            'elsaver.api_key' => VerifyApiKey::class,
            'elsaver.admin_key' => VerifyAdminKey::class,
            'elsaver.throttle' => ThrottlePerScope::class,
        ]);
    })
    ->withExceptions(function (Exceptions $exceptions): void {
        $exceptions->shouldRenderJsonWhen(
            fn (Request $request) => true,
        );
        $exceptions->render(function (ApiException $e) {
            return response()->json(['detail' => $e->getMessage()], $e->status());
        });
    })->create();
