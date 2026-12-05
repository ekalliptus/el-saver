<?php

namespace App\Console\Commands;

use App\Services\AdminAuthService;
use Illuminate\Console\Command;

class SetAdminKeyCommand extends Command
{
    protected $signature = 'elsaver:set-admin-key
        {--generate : Generate a strong random admin key}
        {--key= : Explicit admin key (min 16 characters)}
        {--must-rotate : Require rotation in the dashboard after first login}';

    protected $description = 'Set or generate the database-backed EL-Saver admin key';

    public function handle(AdminAuthService $auth): int
    {
        $generate = (bool) $this->option('generate');
        $explicitKey = $this->option('key');
        $hasExplicit = is_string($explicitKey) && trim($explicitKey) !== '';

        if ($generate === $hasExplicit) {
            $this->error('Pilih tepat satu opsi: --generate atau --key=...');

            return self::FAILURE;
        }

        $key = $generate ? $auth->generateStrongKey() : trim((string) $explicitKey);
        $mustRotate = (bool) $this->option('must-rotate');

        $result = $auth->setAdminKey(
            newKey: $key,
            mustRotate: $mustRotate,
            reissueSession: false,
            logDetail: $mustRotate
                ? 'Admin key awal dibuat via CLI'
                : 'Admin key diperbarui via CLI'
        );

        if ($generate) {
            $this->line('ADMIN_KEY='.$key);
        } else {
            $this->info('Admin key diperbarui.');
        }

        $this->line('KEY_SOURCE='.$result['key_source']);
        $this->line('MUST_ROTATE='.($result['must_rotate'] ? 'true' : 'false'));
        $this->line('SESSIONS_REVOKED=all');

        return self::SUCCESS;
    }
}
