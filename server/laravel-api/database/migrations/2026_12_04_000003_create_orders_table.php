<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('orders', function (Blueprint $table) {
            $table->string('order_id', 32)->primary();
            $table->string('device_id', 64);
            $table->string('package_id', 32);
            $table->unsignedInteger('price');
            $table->string('gross_amount', 32);
            $table->string('status', 16);
            $table->string('license_key', 19)->nullable();
            $table->timestampTz('paid_at')->nullable();
            $table->timestampTz('cancelled_at')->nullable();
            $table->timestamps();

            $table->foreign('package_id')->references('id')->on('packages');
            $table->foreign('license_key')->references('license_key')->on('licenses')->nullOnDelete();

            $table->index(['device_id', 'status']);
            $table->index(['device_id', 'created_at']);
            $table->index(['status', 'created_at']);
        });

        if (DB::getDriverName() === 'pgsql') {
            DB::statement("ALTER TABLE orders ADD CONSTRAINT chk_order_status CHECK (status IN ('pending', 'paid', 'cancelled'))");
            DB::statement("ALTER TABLE orders ADD CONSTRAINT chk_order_device_id_format CHECK (device_id ~ '^[a-f0-9]{8,64}$')");
            DB::statement("CREATE INDEX idx_orders_pending_device ON orders (device_id, created_at DESC) WHERE status = 'pending'");
            DB::statement("CREATE INDEX idx_orders_pending_amount ON orders (gross_amount, created_at DESC) WHERE status = 'pending'");
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('orders');
    }
};
