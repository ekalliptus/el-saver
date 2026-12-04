<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('platform_cookies', function (Blueprint $table) {
            $table->string('platform', 32)->primary();
            $table->text('cookie_payload');
            $table->json('cookie_keys');
            $table->timestampTz('synced_at');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('platform_cookies');
    }
};
