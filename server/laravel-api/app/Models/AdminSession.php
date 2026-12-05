<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class AdminSession extends Model
{
    public $timestamps = false;

    protected $fillable = [
        'token_hash',
        'ip_address',
        'user_agent',
        'expires_at',
        'last_used_at',
        'created_at',
    ];

    protected function casts(): array
    {
        return [
            'expires_at' => 'immutable_datetime',
            'last_used_at' => 'immutable_datetime',
            'created_at' => 'immutable_datetime',
        ];
    }
}
