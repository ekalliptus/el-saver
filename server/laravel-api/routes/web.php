<?php

use Illuminate\Support\Facades\Route;

Route::get('/', function () {
    return response()->json([
        'service' => 'el-saver-control-plane',
        'status' => 'ok',
    ]);
});
