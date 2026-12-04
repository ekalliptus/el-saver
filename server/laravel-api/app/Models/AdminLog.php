<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class AdminLog extends Model
{
    public $timestamps = false;

    protected $fillable = [
        'ts',
        'action',
        'detail',
    ];

    protected function casts(): array
    {
        return [
            'ts' => 'immutable_datetime',
        ];
    }
}
