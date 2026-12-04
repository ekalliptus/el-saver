<?php

namespace App\Services;

use InvalidArgumentException;

class QrisService
{
    /**
     * Compute CRC-16/CCITT-FALSE as required by EMVCo QRIS (tag 63).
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
     * @return list<array{0: string, 1: string}>
     */
    public function tlvParse(string $qris): array
    {
        $out = [];
        $i = 0;
        $total = strlen($qris);

        while ($i + 4 <= $total) {
            $tag = substr($qris, $i, 2);
            $lenStr = substr($qris, $i + 2, 2);
            if (! ctype_digit($tag) || ! ctype_digit($lenStr)) {
                throw new InvalidArgumentException('Malformed QRIS payload');
            }
            $length = (int) $lenStr;
            if ($i + 4 + $length > $total) {
                throw new InvalidArgumentException('Malformed QRIS payload');
            }
            $out[] = [$tag, substr($qris, $i + 4, $length)];
            $i += 4 + $length;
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
            $buf .= $tag.str_pad((string) strlen($value), 2, '0', STR_PAD_LEFT).$value;
        }

        return $buf;
    }

    /**
     * Convert a static EMVCo QRIS string into a dynamic payload with transaction amount.
     */
    public function toDynamic(string $staticQris, string $amount): string
    {
        if (trim($staticQris) === '') {
            return '';
        }

        $entries = $this->tlvParse($staticQris);
        $out = [];
        $inserted = false;

        foreach ($entries as [$tag, $value]) {
            if ($tag === '63') {
                continue;
            }
            if ($tag === '01') {
                $out[] = ['01', '12'];
            } elseif ($tag === '53') {
                $out[] = [$tag, $value];
                $out[] = ['54', $amount];
                $inserted = true;
            } elseif ($tag === '54') {
                $out[] = ['54', $amount];
                $inserted = true;
            } else {
                $out[] = [$tag, $value];
            }
        }

        if (! $inserted) {
            $insertAt = count($out);
            foreach ($out as $idx => [$tag, $_]) {
                if ($tag === '58') {
                    $insertAt = $idx;
                    break;
                }
            }
            array_splice($out, $insertAt, 0, [['54', $amount]]);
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
}
