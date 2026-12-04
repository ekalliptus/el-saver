<?php

namespace App\Http\Middleware;

use App\Exceptions\ApiException;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class VerifyAdminKey
{
    public function handle(Request $request, Closure $next): Response
    {
        $expected = (string) config('elsaver.admin_key', '');
        if ($expected === '' || $expected === 'change-admin-key') {
            throw new ApiException(500, 'ADMIN_KEY must be set to a strong secret in the environment');
        }

        $provided = $request->input('admin_key');
        if (! is_string($provided) || $provided === '' || ! hash_equals($expected, $provided)) {
            throw new ApiException(403, 'Admin key salah');
        }

        return $next($request);
    }
}
