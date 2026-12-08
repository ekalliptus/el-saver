<?php

namespace App\Services;

use InvalidArgumentException;

class QrisService
{
    /** @var list<string> */
    private const array MANAGED_TAGS = ['54', '55', '56', '57', '63'];

    /** @var list<string> */
    private const array REQUIRED_TAGS = ['00', '01', '52', '53', '58', '59', '60', '63'];

    /**
     * Compute CRC-16/CCITT-FALSE as required by EMVCo QRIS (tag 63).
     * Operates over raw UTF-8 bytes per EMVCo specification.
     */
    public function crc16(string $payload): string
    {
        $crc = 0xFFFF;
        $len = strlen($payload);
        for ($i = 0; $i < $len; $i++) {
            $crc ^= ord($payload[$i]) << 8;
            for ($bit = 0; $bit < 8; $bit++) {
                $crc = ($crc & 0x8000) !== 0 ? (($crc << 1) ^ 0x1021) : ($crc << 1);
                $crc &= 0xFFFF;
            }
        }

        return strtoupper(sprintf('%04X', $crc));
    }

    /**
     * Parse an EMVCo QRIS TLV string on raw UTF-8 byte boundaries.
     *
     * @return list<array{0: string, 1: string}>
     */
    public function tlvParse(string $qris, bool $strict = true): array
    {
        ['elements' => $out, 'consumed' => $consumed] = $this->tlvParseConsuming($qris);
        $total = strlen($qris);

        if ($strict && $consumed !== $total) {
            throw new InvalidArgumentException('Malformed QRIS payload');
        }

        return $out;
    }

    /**
     * @param  list<array{0: string, 1: string}>  $entries
     */
    public function tlvBuild(array $entries): string
    {
        $buf = '';
        foreach ($entries as [$tag, $value]) {
            if (! is_string($tag) || strlen($tag) !== 2 || ! ctype_digit($tag)) {
                throw new InvalidArgumentException("Invalid TLV tag: {$tag}");
            }
            $valueStr = (string) $value;
            $byteLength = strlen($valueStr);
            if ($byteLength > 99) {
                throw new InvalidArgumentException(
                    "Tag {$tag} value is {$byteLength} bytes, exceeds the 99-byte TLV length limit"
                );
            }
            $buf .= $tag.str_pad((string) $byteLength, 2, '0', STR_PAD_LEFT).$valueStr;
        }

        return $buf;
    }

    /**
     * Validate a QRIS string against EMVCo / ASPI QRIS structural and CRC rules
     * matching @nurafandito/qris-static-dynamic-core.
     *
     * @return array{valid: bool, errors: list<string>}
     */
    public function validateQris(string $qris): array
    {
        $errors = [];
        $str = trim($qris);

        if ($str === '') {
            return ['valid' => false, 'errors' => ['QRIS string is empty']];
        }

        if (! str_starts_with($str, '000201')) {
            $errors[] = 'QRIS must start with Payload Format Indicator "000201"';
        }

        if (strlen($str) < 20) {
            $errors[] = 'QRIS string is too short';

            return ['valid' => false, 'errors' => $errors];
        }

        $dataWithoutCrc = substr($str, 0, -4);
        $declaredCrc = strtoupper(substr($str, -4));
        $calculatedCrc = $this->crc16($dataWithoutCrc);
        if ($declaredCrc !== $calculatedCrc) {
            $errors[] = "CRC mismatch: expected {$calculatedCrc}, got {$declaredCrc}";
        }

        try {
            $elements = $this->tlvParse($str, strict: true);
        } catch (InvalidArgumentException $e) {
            $errors[] = $e->getMessage();

            return ['valid' => false, 'errors' => $errors];
        }

        if ($elements === []) {
            $errors[] = 'Failed to parse any TLV elements';

            return ['valid' => false, 'errors' => $errors];
        }

        $tagMap = [];
        foreach ($elements as [$tag, $value]) {
            $tagMap[$tag] ??= $value;
        }

        foreach (self::REQUIRED_TAGS as $reqTag) {
            if (! array_key_exists($reqTag, $tagMap)) {
                $errors[] = "Missing required tag {$reqTag}";
            }
        }

        if (isset($tagMap['52']) && preg_match('/^\d{4}$/', $tagMap['52']) !== 1) {
            $errors[] = "Invalid Merchant Category Code: \"{$tagMap['52']}\" (must be 4 digits)";
        }

        if (isset($tagMap['01']) && ! in_array($tagMap['01'], ['11', '12'], true)) {
            $errors[] = "Invalid Point of Initiation Method: \"{$tagMap['01']}\" (must be \"11\" or \"12\")";
        }

        $hasMerchant = false;
        foreach ($elements as [$tag, $_]) {
            $num = (int) $tag;
            if ($num >= 26 && $num <= 51) {
                $hasMerchant = true;
                break;
            }
        }
        if (! $hasMerchant) {
            $errors[] = 'No Merchant Account Information found (tags 26-51)';
        }

        return ['valid' => $errors === [], 'errors' => $errors];
    }

    /**
     * Parse a QRIS payload into structured metadata plus optional nested sub-tags
     * for Merchant Account Information (26-51) and Additional Data Field (62).
     *
     * @return array{
     *     raw: string,
     *     type: 'static'|'dynamic'|'unknown',
     *     merchantName: string|null,
     *     merchantCity: string|null,
     *     postalCode: string|null,
     *     countryCode: string|null,
     *     currency: string|null,
     *     mcc: string|null,
     *     amount: string|null,
     *     crc: string|null,
     *     isValidCrc: bool,
     *     tags: list<array{tag: string, value: string, subTags?: list<array{tag: string, value: string}>}>
     * }
     */
    public function parseQris(string $qris): array
    {
        $str = trim($qris);
        $entries = $this->tlvParse($str, strict: true);

        $tagMap = [];
        $structuredTags = [];

        foreach ($entries as [$tag, $value]) {
            $tagMap[$tag] ??= $value;
            $item = ['tag' => $tag, 'value' => $value];

            $tagNum = (int) $tag;
            if (($tagNum >= 26 && $tagNum <= 51) || $tag === '62') {
                if ($value !== '') {
                    $nested = $this->tlvParseConsuming($value);
                    if ($nested['consumed'] === strlen($value)) {
                        $item['subTags'] = array_map(
                            static fn (array $sub): array => ['tag' => $sub[0], 'value' => $sub[1]],
                            $nested['elements']
                        );
                    }
                }
            }

            $structuredTags[] = $item;
        }

        $type = match ($tagMap['01'] ?? null) {
            '11' => 'static',
            '12' => 'dynamic',
            default => 'unknown',
        };

        $crc = $tagMap['63'] ?? null;
        $isValidCrc = strlen($str) >= 8
            && $crc !== null
            && strtoupper(substr($str, -4)) === strtoupper($crc)
            && strtoupper(substr($str, -4)) === $this->crc16(substr($str, 0, -4));

        return [
            'raw' => $str,
            'type' => $type,
            'merchantName' => $tagMap['59'] ?? null,
            'merchantCity' => $tagMap['60'] ?? null,
            'postalCode' => $tagMap['61'] ?? null,
            'countryCode' => $tagMap['58'] ?? null,
            'currency' => $tagMap['53'] ?? null,
            'mcc' => $tagMap['52'] ?? null,
            'amount' => $tagMap['54'] ?? null,
            'crc' => $crc,
            'isValidCrc' => $isValidCrc,
            'tags' => $structuredTags,
        ];
    }

    /**
     * Convert a static EMVCo QRIS string into a dynamic payload with transaction amount
     * and optional convenience fee, matching @nurafandito/qris-static-dynamic-core.
     *
     * @param  array{type: 'fixed'|'percentage', value: int|float|string}|null  $fee
     */
    public function toDynamic(string $staticQris, string $amount, ?array $fee = null): string
    {
        $trimmed = trim($staticQris);
        if ($trimmed === '') {
            return '';
        }

        $normalizedAmount = trim($amount);
        if (
            preg_match('/^\d+(\.\d+)?$/', $normalizedAmount) !== 1
            || ! is_finite((float) $normalizedAmount)
            || (float) $normalizedAmount <= 0
        ) {
            throw new InvalidArgumentException('Amount must be a positive finite number');
        }

        $entries = $this->tlvParse($trimmed, strict: true);

        $hasTag01 = false;
        foreach ($entries as [$tag, $_]) {
            if ($tag === '01') {
                $hasTag01 = true;
                break;
            }
        }
        if (! $hasTag01) {
            throw new InvalidArgumentException('Missing required tag 01 (Point of Initiation Method)');
        }

        $injected = $this->buildAmountFeeEntries($normalizedAmount, $fee);

        $out = [];
        $inserted = false;

        foreach ($entries as [$tag, $value]) {
            if (in_array($tag, self::MANAGED_TAGS, true)) {
                continue;
            }
            if ($tag === '01') {
                $out[] = ['01', '12'];
                continue;
            }
            if ($tag === '58' && ! $inserted) {
                array_push($out, ...$injected);
                $inserted = true;
            }
            $out[] = [$tag, $value];
        }

        if (! $inserted) {
            array_push($out, ...$injected);
        }

        $crcInput = $this->tlvBuild($out).'6304';

        return $crcInput.$this->crc16($crcInput);
    }

    /**
     * Unique 1..99 whole-rupiah suffix derived from order_id prefix so every
     * pending order has a distinct gross amount.
     */
    public function uniqueSuffix(string $orderId): int
    {
        return ((int) hexdec(substr($orderId, 0, 4)) % 99) + 1;
    }

    /**
     * @return array{elements: list<array{0: string, 1: string}>, consumed: int}
     */
    private function tlvParseConsuming(string $payload): array
    {
        $elements = [];
        $pos = 0;
        $total = strlen($payload);

        while ($pos < $total) {
            if ($pos + 4 > $total) {
                break;
            }

            $tag = substr($payload, $pos, 2);
            $lenStr = substr($payload, $pos + 2, 2);
            if (! ctype_digit($tag) || ! ctype_digit($lenStr)) {
                break;
            }

            $length = (int) $lenStr;
            if ($pos + 4 + $length > $total) {
                break;
            }

            $elements[] = [$tag, substr($payload, $pos + 4, $length)];
            $pos += 4 + $length;
        }

        return ['elements' => $elements, 'consumed' => $pos];
    }

    /**
     * @param  array{type: 'fixed'|'percentage', value: int|float|string}|null  $fee
     * @return list<array{0: string, 1: string}>
     */
    private function buildAmountFeeEntries(string $amount, ?array $fee): array
    {
        $entries = [['54', $amount]];

        if ($fee === null) {
            return $entries;
        }

        $type = $fee['type'] ?? null;
        $feeVal = trim((string) ($fee['value'] ?? ''));

        if (
            ! in_array($type, ['fixed', 'percentage'], true)
            || preg_match('/^\d+(\.\d+)?$/', $feeVal) !== 1
            || ! is_finite((float) $feeVal)
            || (float) $feeVal <= 0
        ) {
            throw new InvalidArgumentException('Invalid fee configuration');
        }

        if ($type === 'fixed') {
            $entries[] = ['55', '02'];
            $entries[] = ['56', $feeVal];
        } else {
            if ((float) $feeVal > 100) {
                throw new InvalidArgumentException('Percentage fee must not exceed 100');
            }
            $entries[] = ['55', '03'];
            $entries[] = ['57', $feeVal];
        }

        return $entries;
    }
}
