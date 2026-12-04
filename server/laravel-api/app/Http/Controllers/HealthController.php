<?php

namespace App\Http\Controllers;

use Illuminate\Http\JsonResponse;
use Illuminate\Support\Facades\DB;
use Throwable;

class HealthController extends Controller
{
    public function __invoke(): JsonResponse
    {
        $dbHealthy = true;
        try {
            DB::select('SELECT 1');
        } catch (Throwable) {
            $dbHealthy = false;
        }

        return response()->json([
            'status' => $dbHealthy ? 'ok' : 'degraded',
            'cookie_store_exists' => is_file((string) config('elsaver.cookie_path')),
            'database' => $dbHealthy ? 'ok' : 'error',
        ], $dbHealthy ? 200 : 503);
    }
}
