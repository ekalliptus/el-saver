<?php

use App\Services\AdminAuthService;
use App\Services\OrderService;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schedule;

Schedule::call(function (OrderService $orders, AdminAuthService $auth) {
    DB::transaction(fn () => $orders->sweepStalePending());
    $auth->pruneExpiredSessions();
})->hourly();
