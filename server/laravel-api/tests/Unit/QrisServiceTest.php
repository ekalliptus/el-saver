<?php

namespace Tests\Unit;

use App\Services\QrisService;
use InvalidArgumentException;
use PHPUnit\Framework\TestCase;

class QrisServiceTest extends TestCase
{
    private function staticQris(QrisService $qris): string
    {
        return $qris->tlvBuild([['00', '01'], ['01', '11'], ['53', '360'], ['58', 'ID']]);
    }

    public function test_dynamic_qris_injects_amount_and_recomputes_crc(): void
    {
        $qris = new QrisService();
        $dynamic = $qris->toDynamic($this->staticQris($qris), '5000.37');
        $entries = [];
        foreach ($qris->tlvParse($dynamic) as [$tag, $val]) {
            $entries[$tag] = $val;
        }

        $this->assertSame('12', $entries['01']);
        $this->assertSame('5000.37', $entries['54']);
        $this->assertSame('360', $entries['53']);
        $this->assertSame(substr($dynamic, -4), $qris->crc16(substr($dynamic, 0, -4)));
    }

    public function test_malformed_qris_raises_invalid_argument(): void
    {
        $qris = new QrisService();
        $this->expectException(InvalidArgumentException::class);
        $qris->tlvParse('zz99abc');
    }

    public function test_order_unique_suffix_always_between_1_and_99(): void
    {
        $qris = new QrisService();
        for ($seed = 0; $seed < 300; $seed++) {
            $orderId = sprintf('%04xabcdef012345', $seed);
            $suffix = $qris->uniqueSuffix($orderId);
            $this->assertGreaterThanOrEqual(1, $suffix);
            $this->assertLessThanOrEqual(99, $suffix);
        }
    }
}
