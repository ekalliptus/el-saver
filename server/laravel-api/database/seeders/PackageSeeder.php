<?php

namespace Database\Seeders;

use App\Models\Package;
use Illuminate\Database\Seeder;

class PackageSeeder extends Seeder
{
    public function run(): void
    {
        $rows = [
            ['id' => 'monthly', 'name' => 'Premium 1 Bulan', 'price' => 6000, 'days' => 30, 'is_active' => true, 'sort_order' => 1],
            ['id' => 'yearly', 'name' => 'Premium 1 Tahun', 'price' => 20000, 'days' => 365, 'is_active' => true, 'sort_order' => 2],
            ['id' => 'lifetime', 'name' => 'Premium Selamanya', 'price' => 39000, 'days' => null, 'is_active' => true, 'sort_order' => 3],
        ];

        foreach ($rows as $row) {
            Package::query()->updateOrCreate(['id' => $row['id']], $row);
        }
    }
}
