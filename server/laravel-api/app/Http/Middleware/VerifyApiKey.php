<?php

namespace App\Http\Middleware;

use App\Exceptions\ApiException;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class VerifyApiKey
{
    public function handle(Request $request, Closure $next): Response
    {
        $expected = (string) config('elsaver.api_key', '');
        if ($expected === '' || in_array($expected, ['change-me', 'change-me-to-a-secret-key'], true)) {
            throw new ApiException(500, 'API_KEY must be set to a strong secret in the environment');
        }

        $provided = $request->header('X-Api-Key');
        if (! is_string($provided) || $provided === '' || ! hash_equals($expected, $provided)) {
            throw new ApiException(401, 'Invalid API key');
        }

        return $next($request);
    }
}
