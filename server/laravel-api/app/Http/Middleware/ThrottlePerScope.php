<?php

namespace App\Http\Middleware;

use App\Exceptions\ApiException;
use Closure;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\RateLimiter;
use Symfony\Component\HttpFoundation\Response;

class ThrottlePerScope
{
    public function handle(
        Request $request,
        Closure $next,
        string $scope,
        int $maxAttempts,
        int $decaySeconds,
    ): Response {
        $ip = $request->ip() ?: 'unknown';
        $key = "elsaver:{$scope}:{$ip}";

        if (RateLimiter::tooManyAttempts($key, $maxAttempts)) {
            throw new ApiException(429, 'Terlalu banyak permintaan, coba lagi nanti');
        }

        RateLimiter::hit($key, $decaySeconds);

        return $next($request);
    }
}
