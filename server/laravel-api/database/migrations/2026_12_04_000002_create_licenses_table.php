<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('licenses', function (Blueprint $table) {
            $table->string('license_key', 19)->primary();
            $table->string('device_id', 64)->nullable()->index();
            $table->timestampTz('redeemed_at')->nullable()->index();
            $table->timestampTz('expires_at')->nullable();
            $table->unsignedInteger('days')->nullable();
            $table->string('tag', 32)->nullable();
            $table->string('source', 32)->nullable();
            $table->string('note', 200)->nullable();
            $table->timestamps();

            $table->index(['tag', 'device_id']);
        });

        if (DB::getDriverName() === 'pgsql') {
            DB::statement(
                "ALTER TABLE licenses ADD CONSTRAINT chk_license_key_format CHECK (license_key ~ '^ELS-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$')"
            );
            DB::statement(
                "ALTER TABLE licenses ADD CONSTRAINT chk_license_device_id_format CHECK (device_id IS NULL OR device_id ~ '^[a-f0-9]{8,64}$')"
            );
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('licenses');
    }
};
