<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class AdminCredential extends Model
{
    public $incrementing = false;

    protected $keyType = 'int';

    protected $fillable = [
        'id',
        'key_hash',
        'must_rotate',
        'rotated_at',
    ];

    protected function casts(): array
    {
        return [
            'id' => 'integer',
            'must_rotate' => 'boolean',
            'rotated_at' => 'immutable_datetime',
            'created_at' => 'immutable_datetime',
            'updated_at' => 'immutable_datetime',
        ];
    }
}
