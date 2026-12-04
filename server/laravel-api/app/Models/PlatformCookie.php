<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class PlatformCookie extends Model
{
    protected $primaryKey = 'platform';
    public $incrementing = false;
    protected $keyType = 'string';

    protected $fillable = [
        'platform',
        'cookie_payload',
        'cookie_keys',
        'synced_at',
    ];

    protected function casts(): array
    {
        return [
            'cookie_payload' => 'encrypted',
            'cookie_keys' => 'array',
            'synced_at' => 'immutable_datetime',
        ];
    }
}
