<?php

namespace App\Models;

use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;

class License extends Model
{
    protected $primaryKey = 'license_key';
    public $incrementing = false;
    protected $keyType = 'string';

    protected $fillable = [
        'license_key',
        'device_id',
        'redeemed_at',
        'expires_at',
        'days',
        'tag',
        'source',
        'note',
    ];

    protected function casts(): array
    {
        return [
            'redeemed_at' => 'immutable_datetime',
            'expires_at' => 'immutable_datetime',
            'days' => 'integer',
        ];
    }

    public function status(): string
    {
        if (! $this->device_id) {
            return 'unbound';
        }
        if (! $this->expires_at) {
            return 'active';
        }

        return $this->expires_at->greaterThan(CarbonImmutable::now('UTC')) ? 'active' : 'expired';
    }

    public function isActive(): bool
    {
        return $this->status() === 'active';
    }
}
