<?php

namespace App\Services;

use App\Exceptions\ApiException;
use App\Models\License;
use App\Models\Order;
use Carbon\CarbonImmutable;
use Illuminate\Support\Facades\DB;

class LicenseService
{
    public const LICENSE_RE = '/^ELS-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$/';
    public const DEVICE_RE = '/^[a-f0-9]{8,64}$/';
    public const TRIAL_TAG = 'trial';

    public function validateDeviceId(string $raw): string
    {
        $deviceId = strtolower(trim($raw));
        if (preg_match(self::DEVICE_RE, $deviceId) !== 1) {
            throw new ApiException(400, 'device_id tidak valid');
        }

        return $deviceId;
    }

    public function sanitizeLegacyDeviceId(?string $raw): string
    {
        $legacy = strtolower(trim((string) $raw));
        if ($legacy !== '' && preg_match(self::DEVICE_RE, $legacy) !== 1) {
            return '';
        }

        return $legacy;
    }

    public function generateUniqueKey(): string
    {
        while (true) {
            $hex = strtoupper(bin2hex(random_bytes(6)));
            $key = 'ELS-'.implode('-', str_split($hex, 4));
            if (! License::query()->where('license_key', $key)->exists()) {
                return $key;
            }
        }
    }

    public function redeem(string $rawKey, string $rawDeviceId, ?string $rawLegacyId = null): array
    {
        $key = strtoupper(trim($rawKey));
        $deviceId = $this->validateDeviceId($rawDeviceId);
        $legacyId = $this->sanitizeLegacyDeviceId($rawLegacyId);

        if (preg_match(self::LICENSE_RE, $key) !== 1) {
            throw new ApiException(400, 'Format kunci tidak valid (ELS-XXXX-XXXX-XXXX)');
        }

        return DB::transaction(function () use ($key, $deviceId, $legacyId) {
            /** @var License|null $entry */
            $entry = License::query()->where('license_key', $key)->lockForUpdate()->first();
            if ($entry === null) {
                throw new ApiException(404, 'Kunci tidak dikenal');
            }

            if ($entry->source === 'order' && $entry->device_id === null) {
                $hasPendingOrder = Order::query()
                    ->where('license_key', $entry->license_key)
                    ->where('status', 'pending')
                    ->exists();
                if ($hasPendingOrder) {
                    throw new ApiException(403, 'Lisensi belum aktif karena pembayaran belum selesai');
                }
            }

            if ($entry->device_id && $entry->device_id !== $deviceId && $entry->device_id !== $legacyId) {
                throw new ApiException(409, 'Kunci sudah dipakai di perangkat lain');
            }

            $now = CarbonImmutable::now('UTC');
            if ($entry->expires_at !== null && $entry->expires_at->lessThanOrEqualTo($now)) {
                throw new ApiException(410, 'Kunci lisensi sudah kedaluwarsa');
            }

            $entry->device_id = $deviceId;
            if ($entry->redeemed_at === null) {
                $entry->redeemed_at = $now;
            }
            if ($entry->days && $entry->expires_at === null) {
                $entry->expires_at = $now->startOfSecond()->addDays((int) $entry->days);
            }
            $entry->save();

            return ['status' => 'ok', 'premium' => true];
        });
    }

    public function verify(string $rawDeviceId, ?string $rawLegacyId = null): bool
    {
        $deviceId = $this->validateDeviceId($rawDeviceId);
        $legacyId = $this->sanitizeLegacyDeviceId($rawLegacyId);

        return DB::transaction(function () use ($deviceId, $legacyId) {
            $licenses = License::query()
                ->where('device_id', $deviceId)
                ->get();

            foreach ($licenses as $lic) {
                if ($lic->isActive()) {
                    return true;
                }
            }

            if ($legacyId !== '') {
                $legacyLicenses = License::query()
                    ->where('device_id', $legacyId)
                    ->lockForUpdate()
                    ->get();

                $migrated = false;
                foreach ($legacyLicenses as $lic) {
                    if ($lic->isActive()) {
                        $lic->device_id = $deviceId;
                        $lic->save();
                        $migrated = true;
                    }
                }
                if ($migrated) {
                    return true;
                }
            }

            return false;
        });
    }

    public function trial(string $rawDeviceId, ?string $rawLegacyId = null): array
    {
        $deviceId = $this->validateDeviceId($rawDeviceId);
        $legacyId = $this->sanitizeLegacyDeviceId($rawLegacyId);
        $trialDays = (int) config('elsaver.trial_days', 3);

        return DB::transaction(function () use ($deviceId, $legacyId, $trialDays) {
            /** @var License|null $trial */
            $trial = License::query()
                ->where('tag', self::TRIAL_TAG)
                ->where('device_id', $deviceId)
                ->lockForUpdate()
                ->first();

            if ($trial === null && $legacyId !== '') {
                $trial = License::query()
                    ->where('tag', self::TRIAL_TAG)
                    ->where('device_id', $legacyId)
                    ->lockForUpdate()
                    ->first();
            }

            if ($trial === null) {
                $now = CarbonImmutable::now('UTC');
                $trial = License::query()->create([
                    'license_key' => $this->generateUniqueKey(),
                    'device_id' => $deviceId,
                    'redeemed_at' => $now,
                    'expires_at' => $now->startOfSecond()->addDays($trialDays),
                    'tag' => self::TRIAL_TAG,
                    'source' => 'trial',
                ]);
            } elseif ($trial->device_id !== $deviceId) {
                $trial->device_id = $deviceId;
                $trial->save();
            }

            return [
                'trial_key' => $trial->license_key,
                'status' => $trial->status(),
                'expires_at' => $trial->expires_at?->utc()->toIso8601String(),
            ];
        });
    }

    public function activateForOrder(Order $order, bool $mintIfMissing = false): License
    {
        $pkg = $order->package;
        if ($pkg === null) {
            throw new ApiException(500, 'Paket order tidak dikenal');
        }

        /** @var License|null $entry */
        $entry = $order->license_key
            ? License::query()->where('license_key', $order->license_key)->lockForUpdate()->first()
            : null;

        if ($entry === null) {
            if (! $mintIfMissing) {
                throw new ApiException(500, 'Lisensi order hilang');
            }
            $entry = License::query()->create([
                'license_key' => $this->generateUniqueKey(),
                'device_id' => $order->device_id,
                'days' => $pkg->days,
                'source' => 'order',
            ]);
            $order->license_key = $entry->license_key;
        }

        $now = CarbonImmutable::now('UTC');
        $entry->device_id = $order->device_id;
        $entry->days = $pkg->days;
        $entry->redeemed_at = $now;
        $entry->expires_at = $pkg->days ? $now->startOfSecond()->addDays((int) $pkg->days) : null;
        $entry->save();

        return $entry;
    }
}
