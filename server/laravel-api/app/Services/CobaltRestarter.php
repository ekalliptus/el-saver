<?php

namespace App\Services;

interface CobaltRestarter
{
    public function restart(): bool;
}
