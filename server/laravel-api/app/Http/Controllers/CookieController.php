<?php

namespace App\Http\Controllers;

use App\Services\CobaltRestarter;
use App\Services\CookieSyncService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class CookieController extends Controller
{
    public function __construct(
        private readonly CookieSyncService $cookieSync,
        private readonly CobaltRestarter $cobalt,
    ) {}

    public function store(Request $request): JsonResponse
    {
        $platform = (string) $request->input('platform', '');
        $cookies = (string) $request->input('cookies', '');

        return response()->json($this->cookieSync->setCookies($platform, $cookies));
    }

    public function index(): JsonResponse
    {
        return response()->json($this->cookieSync->listCookies());
    }

    public function destroy(string $platform): JsonResponse
    {
        return response()->json($this->cookieSync->deleteCookies($platform));
    }

    public function restartCobalt(): JsonResponse
    {
        return response()->json([
            'status' => 'ok',
            'restarted' => $this->cobalt->restart(),
        ]);
    }
}
