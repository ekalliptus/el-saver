<?php

namespace App\Services;

use App\Exceptions\ApiException;
use App\Models\AdminCredential;
use App\Models\AdminLog;
use App\Models\AdminSession;
use Carbon\CarbonImmutable;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;

class AdminAuthService
{
    public const int MIN_KEY_LENGTH = 16;

    public const int MAX_KEY_LENGTH = 128;

    public const int SESSION_TTL_HOURS = 8;

    public function verifyAdminKey(string $candidate): bool
    {
        $cred = AdminCredential::query()->find(1);
        if ($cred !== null) {
            return $candidate !== '' && Hash::check($candidate, $cred->key_hash);
        }

        $expected = (string) config('elsaver.admin_key', '');
        if ($expected === '' || $expected === 'change-admin-key') {
            throw new ApiException(500, 'ADMIN_KEY must be set to a strong secret in the environment');
        }

        return $candidate !== '' && hash_equals($expected, $candidate);
    }

    /**
     * @return array{token: string, expires_at: string, session: AdminSession}
     */
    public function issueSession(?string $ip = null, ?string $userAgent = null): array
    {
        $now = CarbonImmutable::now('UTC');
        AdminSession::query()->where('expires_at', '<=', $now)->delete();

        $plainToken = bin2hex(random_bytes(32));
        $expiresAt = $now->addHours(self::SESSION_TTL_HOURS);
        $ua = $userAgent !== null ? mb_substr(trim($userAgent), 0, 255) : null;

        $session = AdminSession::query()->create([
            'token_hash' => hash('sha256', $plainToken),
            'ip_address' => $ip !== null ? mb_substr(trim($ip), 0, 64) : null,
            'user_agent' => $ua === '' ? null : $ua,
            'expires_at' => $expiresAt,
            'last_used_at' => $now,
            'created_at' => $now,
        ]);

        return [
            'token' => $plainToken,
            'expires_at' => $expiresAt->utc()->toIso8601String(),
            'session' => $session,
        ];
    }

    public function findActiveSession(string $plainToken): ?AdminSession
    {
        if (preg_match('/^[a-f0-9]{64}$/', $plainToken) !== 1) {
            return null;
        }

        $now = CarbonImmutable::now('UTC');
        $session = AdminSession::query()
            ->where('token_hash', hash('sha256', $plainToken))
            ->where('expires_at', '>', $now)
            ->first();

        if ($session !== null && ($session->last_used_at === null || $session->last_used_at->lt($now->subMinutes(5)))) {
            $session->last_used_at = $now;
            $session->save();
        }

        return $session;
    }

    public function mustRotate(): bool
    {
        $cred = AdminCredential::query()->find(1);

        return $cred !== null && (bool) $cred->must_rotate;
    }

    public function revokeSessionByToken(string $plainToken): bool
    {
        if (preg_match('/^[a-f0-9]{64}$/', $plainToken) !== 1) {
            return false;
        }

        return AdminSession::query()
            ->where('token_hash', hash('sha256', $plainToken))
            ->delete() > 0;
    }

    public function pruneExpiredSessions(): int
    {
        return AdminSession::query()
            ->where('expires_at', '<=', CarbonImmutable::now('UTC'))
            ->delete();
    }

    public function generateStrongKey(): string
    {
        return 'elsadm_'.rtrim(strtr(base64_encode(random_bytes(24)), '+/', '-_'), '=');
    }

    /**
     * Rotate the database-backed admin credential, invalidate all sessions,
     * and record an audit log entry without plaintext secret material.
     *
     * @return array{
     *     key_source: string,
     *     must_rotate: bool,
     *     key_rotated_at: string|null,
     *     active_sessions: int,
     *     token?: string,
     *     expires_at?: string
     * }
     */
    public function setAdminKey(
        string $newKey,
        bool $mustRotate = false,
        bool $reissueSession = false,
        ?string $ip = null,
        ?string $userAgent = null,
        ?string $logDetail = null,
    ): array {
        $trimmed = trim($newKey);
        $len = mb_strlen($trimmed);

        if ($len < self::MIN_KEY_LENGTH || $len > self::MAX_KEY_LENGTH) {
            throw new ApiException(
                400,
                sprintf(
                    'Admin key baru harus %d-%d karakter',
                    self::MIN_KEY_LENGTH,
                    self::MAX_KEY_LENGTH
                )
            );
        }

        if ($trimmed === 'change-admin-key' || preg_match('/[\x00-\x1F\x7F]/', $trimmed) === 1) {
            throw new ApiException(400, 'Format admin key baru tidak valid');
        }

        return DB::transaction(function () use ($trimmed, $mustRotate, $reissueSession, $ip, $userAgent, $logDetail) {
            $now = CarbonImmutable::now('UTC');

            AdminCredential::query()->updateOrCreate(
                ['id' => 1],
                [
                    'key_hash' => Hash::make($trimmed),
                    'must_rotate' => $mustRotate,
                    'rotated_at' => $now,
                ]
            );

            // Invalidate every existing session so prior logins cannot survive key rotation.
            AdminSession::query()->delete();

            $this->appendLog(
                'change-admin-key',
                $logDetail ?? ($mustRotate
                    ? 'Admin key awal dibuat via CLI'
                    : 'Admin key diperbarui dari dasbor')
            );

            $issued = $reissueSession ? $this->issueSession($ip, $userAgent) : null;
            $status = $this->status();

            if ($issued !== null) {
                $status['token'] = $issued['token'];
                $status['expires_at'] = $issued['expires_at'];
            }

            return $status;
        });
    }

    /**
     * @return array{
     *     key_source: string,
     *     must_rotate: bool,
     *     key_rotated_at: string|null,
     *     active_sessions: int
     * }
     */
    public function status(): array
    {
        $cred = AdminCredential::query()->find(1);
        $activeSessions = AdminSession::query()
            ->where('expires_at', '>', CarbonImmutable::now('UTC'))
            ->count();

        return [
            'key_source' => $cred !== null ? 'database' : 'env',
            'must_rotate' => (bool) ($cred?->must_rotate ?? false),
            'key_rotated_at' => $cred?->rotated_at?->utc()->toIso8601String(),
            'active_sessions' => $activeSessions,
        ];
    }

    private function appendLog(string $action, ?string $detail): void
    {
        $maxEntries = max(1, (int) config('elsaver.admin_log_max_entries', 1000));

        AdminLog::query()->create([
            'ts' => CarbonImmutable::now('UTC'),
            'action' => $action,
            'detail' => $detail,
        ]);

        $total = AdminLog::query()->count();
        if ($total > $maxEntries) {
            $excess = $total - $maxEntries;
            $oldIds = AdminLog::query()
                ->orderBy('id')
                ->limit($excess)
                ->pluck('id');
            AdminLog::query()->whereIn('id', $oldIds)->delete();
        }
    }
}
