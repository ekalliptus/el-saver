<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('admin_logs', function (Blueprint $table) {
            $table->bigIncrements('id');
            $table->timestampTz('ts')->index();
            $table->string('action', 64);
            $table->string('detail', 280)->nullable();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('admin_logs');
    }
};
