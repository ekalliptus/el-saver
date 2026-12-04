<?php

use App\Services\OrderService;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schedule;

Schedule::call(function (OrderService $orders) {
    DB::transaction(fn () => $orders->sweepStalePending());
})->hourly();
