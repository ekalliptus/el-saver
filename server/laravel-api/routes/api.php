<?php

use App\Http\Controllers\AdminController;
use App\Http\Controllers\CookieController;
use App\Http\Controllers\HealthController;
use App\Http\Controllers\PremiumController;
use Illuminate\Support\Facades\Route;

// Public health and pricing catalog
Route::get('/health', HealthController::class);
Route::get('/premium/packages', [PremiumController::class, 'packages']);

// Payment webhook (HMAC-SHA256 verified inside OrderService)
Route::post('/premium/webhook', [PremiumController::class, 'webhook'])
    ->middleware('elsaver.throttle:premium-webhook,60,60');

// Cookie sync & Cobalt orchestration
Route::middleware('elsaver.api_key')->group(function () {
    Route::post('/cookies', [CookieController::class, 'store'])
        ->middleware('elsaver.throttle:cookies-write,10,60');
    Route::get('/cookies', [CookieController::class, 'index']);
    Route::delete('/cookies/{platform}', [CookieController::class, 'destroy'])
        ->where('platform', '.*')
        ->middleware('elsaver.throttle:cookies-write,10,60');
    Route::post('/restart-cobalt', [CookieController::class, 'restartCobalt']);

    // App / web premium license & order routes
    Route::post('/premium/redeem', [PremiumController::class, 'redeem'])
        ->middleware('elsaver.throttle:premium-redeem,10,60');
    Route::post('/premium/verify', [PremiumController::class, 'verify']);
    Route::post('/premium/trial', [PremiumController::class, 'trial'])
        ->middleware('elsaver.throttle:premium-trial,5,300');
    Route::post('/premium/order', [PremiumController::class, 'createOrder'])
        ->middleware('elsaver.throttle:premium-order,5,60');
    Route::get('/premium/order/{order_id}', [PremiumController::class, 'orderStatus']);
    Route::post('/premium/orders/history', [PremiumController::class, 'orderHistory'])
        ->middleware('elsaver.throttle:premium-history,20,60');
    Route::post('/premium/order/cancel', [PremiumController::class, 'cancelOrder'])
        ->middleware('elsaver.throttle:premium-cancel,20,60');
});

// Admin console routes
Route::post('/premium/admin/login', [AdminController::class, 'login'])
    ->middleware('elsaver.throttle:premium-admin-auth,10,300');

Route::middleware('elsaver.admin_key')->prefix('/premium/admin')->group(function () {
    Route::post('/session', [AdminController::class, 'sessionStatus'])
        ->middleware('elsaver.throttle:premium-admin-read,120,60');
    Route::post('/logout', [AdminController::class, 'logout'])
        ->middleware('elsaver.throttle:premium-admin,30,60');
    Route::post('/key/change', [AdminController::class, 'changeKey'])
        ->middleware('elsaver.throttle:premium-admin-auth,10,300');
    Route::post('/confirm', [AdminController::class, 'confirm'])
        ->middleware('elsaver.throttle:premium-admin,30,60');
    Route::post('/orders', [AdminController::class, 'orders'])
        ->middleware('elsaver.throttle:premium-admin,30,60');
    Route::post('/orders/all', [AdminController::class, 'ordersAll'])
        ->middleware('elsaver.throttle:premium-admin-read,120,60');
    Route::post('/licenses', [AdminController::class, 'licenses'])
        ->middleware('elsaver.throttle:premium-admin-read,120,60');
    Route::post('/license/create', [AdminController::class, 'licenseCreate'])
        ->middleware('elsaver.throttle:premium-admin,30,60');
    Route::post('/license/revoke', [AdminController::class, 'licenseRevoke'])
        ->middleware('elsaver.throttle:premium-admin,30,60');
    Route::post('/license/delete', [AdminController::class, 'licenseDelete'])
        ->middleware('elsaver.throttle:premium-admin,30,60');
    Route::post('/log', [AdminController::class, 'logAppend'])
        ->middleware('elsaver.throttle:premium-admin-log,60,60');
    Route::post('/log/list', [AdminController::class, 'logList'])
        ->middleware('elsaver.throttle:premium-admin-read,120,60');
});
