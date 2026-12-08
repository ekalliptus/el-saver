<?php

namespace App\Http\Middleware;

use App\Exceptions\ApiException;
use App\Services\AdminAuthService;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class VerifyAdminKey
{
    public function __construct(private readonly AdminAuthService $auth) {}

    public function handle(Request $request, Closure $next): Response
    {
        $token = $request->header('X-Admin-Token');
        if (! is_string($token) || $token === '') {
            throw new ApiException(401, 'Token sesi admin wajib dikirim');
        }

        $session = $this->auth->findActiveSession($token);
        if ($session === null) {
            throw new ApiException(401, 'Sesi admin tidak valid atau sudah berakhir');
        }

        if (
            $this->auth->mustRotate()
            && ! $request->is('premium/admin/session', 'premium/admin/logout', 'premium/admin/key/change')
        ) {
            throw new ApiException(403, 'Admin key awal wajib diganti terlebih dahulu di menu Keamanan');
        }

        $request->attributes->set('admin_session', $session);

        return $next($request);
    }
}
