<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('admin_credentials', function (Blueprint $table) {
            $table->unsignedSmallInteger('id')->primary();
            $table->string('key_hash', 255);
            $table->boolean('must_rotate')->default(false);
            $table->timestampTz('rotated_at')->nullable();
            $table->timestampTz('created_at');
            $table->timestampTz('updated_at');
        });

        Schema::create('admin_sessions', function (Blueprint $table) {
            $table->bigIncrements('id');
            $table->string('token_hash', 64)->unique();
            $table->string('ip_address', 64)->nullable();
            $table->string('user_agent', 255)->nullable();
            $table->timestampTz('expires_at')->index();
            $table->timestampTz('last_used_at')->nullable();
            $table->timestampTz('created_at');
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('admin_sessions');
        Schema::dropIfExists('admin_credentials');
    }
};
