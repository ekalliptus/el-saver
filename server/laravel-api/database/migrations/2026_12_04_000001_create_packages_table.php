<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('packages', function (Blueprint $table) {
            $table->string('id', 32)->primary();
            $table->string('name', 120);
            $table->unsignedInteger('price');
            $table->unsignedInteger('days')->nullable();
            $table->boolean('is_active')->default(true);
            $table->unsignedSmallInteger('sort_order')->default(0);
            $table->timestamps();
        });

        $now = now('UTC')->toDateTimeString();
        DB::table('packages')->insertOrIgnore([
            [
                'id' => 'monthly',
                'name' => 'Premium 1 Bulan',
                'price' => 6000,
                'days' => 30,
                'is_active' => true,
                'sort_order' => 1,
                'created_at' => $now,
                'updated_at' => $now,
            ],
            [
                'id' => 'yearly',
                'name' => 'Premium 1 Tahun',
                'price' => 20000,
                'days' => 365,
                'is_active' => true,
                'sort_order' => 2,
                'created_at' => $now,
                'updated_at' => $now,
            ],
            [
                'id' => 'lifetime',
                'name' => 'Premium Selamanya',
                'price' => 39000,
                'days' => null,
                'is_active' => true,
                'sort_order' => 3,
                'created_at' => $now,
                'updated_at' => $now,
            ],
        ]);
    }

    public function down(): void
    {
        Schema::dropIfExists('packages');
    }
};
