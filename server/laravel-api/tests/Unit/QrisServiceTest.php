<?php

namespace Tests\Unit;

use App\Services\QrisService;
use InvalidArgumentException;
use PHPUnit\Framework\TestCase;

class QrisServiceTest extends TestCase
{
    private function buildValidStaticQris(QrisService $qris, array $extraTags = []): string
    {
        $entries = [
            ['00', '01'],
            ['01', '11'],
            ['26', $qris->tlvBuild([['00', 'ID.CO.QRIS.WWW'], ['01', '936009990000000001'], ['03', 'UMI']])],
            ['51', $qris->tlvBuild([['00', 'ID.CO.QRIS.WWW'], ['02', 'ID1000000000001'], ['03', 'UMI']])],
            ['52', '8999'],
            ['53', '360'],
            ...$extraTags,
            ['58', 'ID'],
            ['59', 'Test Merchant'],
            ['60', 'Jakarta'],
            ['61', '10110'],
        ];

        $withoutCrc = $qris->tlvBuild($entries).'6304';

        return $withoutCrc.$qris->crc16($withoutCrc);
    }

    public function test_dynamic_qris_injects_amount_and_recomputes_crc(): void
    {
        $qris = new QrisService();
        $dynamic = $qris->toDynamic($this->buildValidStaticQris($qris), '5000.37');
        $entries = $qris->tlvParse($dynamic);
        $tags = array_column($entries, 0);

        $this->assertSame(1, count(array_keys($tags, '54', true)));
        $map = array_column($entries, 1, 0);

        $this->assertSame('12', $map['01']);
        $this->assertSame('5000.37', $map['54']);
        $this->assertSame('360', $map['53']);
        $this->assertSame(substr($dynamic, -4), $qris->crc16(substr($dynamic, 0, -4)));
        $this->assertTrue($qris->validateQris($dynamic)['valid']);
    }

    public function test_to_dynamic_strips_preexisting_tag_54_without_duplication_and_supports_fees(): void
    {
        $qris = new QrisService();
        $staticWithExisting54 = $this->buildValidStaticQris($qris, [
            ['54', '1000'],
            ['55', '02'],
            ['56', '250'],
        ]);

        $dynamicFixed = $qris->toDynamic($staticWithExisting54, '25000', ['type' => 'fixed', 'value' => 1000]);
        $entries = $qris->tlvParse($dynamicFixed);
        $tags = array_column($entries, 0);

        $this->assertSame(1, count(array_keys($tags, '54', true)));
        $this->assertSame(1, count(array_keys($tags, '55', true)));
        $this->assertSame(1, count(array_keys($tags, '56', true)));
        $this->assertTrue($qris->validateQris($dynamicFixed)['valid']);

        $parsed = $qris->parseQris($dynamicFixed);
        $this->assertSame('dynamic', $parsed['type']);
        $this->assertSame('25000', $parsed['amount']);
        $this->assertSame('Test Merchant', $parsed['merchantName']);
        $this->assertSame('Jakarta', $parsed['merchantCity']);
        $this->assertTrue($parsed['isValidCrc']);

        $dynamicPct = $qris->toDynamic($staticWithExisting54, '25000', ['type' => 'percentage', 'value' => 1.5]);
        $pctMap = array_column($qris->tlvParse($dynamicPct), 1, 0);
        $this->assertSame('03', $pctMap['55']);
        $this->assertSame('1.5', $pctMap['57']);
        $this->assertArrayNotHasKey('56', $pctMap);
        $this->assertTrue($qris->validateQris($dynamicPct)['valid']);
    }

    public function test_validate_and_parse_qris_enforces_emvco_rules(): void
    {
        $qris = new QrisService();
        $valid = $this->buildValidStaticQris($qris);

        $res = $qris->validateQris($valid);
        $this->assertTrue($res['valid']);
        $this->assertSame([], $res['errors']);

        // Bad CRC rejected
        $badCrc = substr($valid, 0, -4).'0000';
        $this->assertFalse($qris->validateQris($badCrc)['valid']);

        // Empty rejected
        $this->assertFalse($qris->validateQris('')['valid']);

        // Missing required merchant / MCC / name tags rejected
        $incompleteNoCrc = $qris->tlvBuild([['00', '01'], ['01', '11'], ['53', '360'], ['58', 'ID']]).'6304';
        $incomplete = $incompleteNoCrc.$qris->crc16($incompleteNoCrc);
        $this->assertFalse($qris->validateQris($incomplete)['valid']);

        // Nested sub-tags extracted for MAI 26-51
        $parsed = $qris->parseQris($valid);
        $this->assertSame('static', $parsed['type']);
        $tag26 = array_values(array_filter($parsed['tags'], static fn (array $t): bool => $t['tag'] === '26'))[0];
        $this->assertArrayHasKey('subTags', $tag26);
        $this->assertSame('ID.CO.QRIS.WWW', $tag26['subTags'][0]['value']);
    }

    public function test_malformed_inputs_and_tlv_byte_limits_raise_invalid_argument(): void
    {
        $qris = new QrisService();

        try {
            $qris->tlvParse('zz99abc');
            $this->fail('Expected InvalidArgumentException for malformed tag');
        } catch (InvalidArgumentException) {
            $this->addToAssertionCount(1);
        }

        // Strict TLV parsing must reject trailing 1-3 garbage bytes
        try {
            $qris->tlvParse('000201XY');
            $this->fail('Expected InvalidArgumentException for trailing bytes');
        } catch (InvalidArgumentException) {
            $this->addToAssertionCount(1);
        }

        // > 99-byte tag value must be rejected
        try {
            $qris->tlvBuild([['59', str_repeat('A', 100)]]);
            $this->fail('Expected InvalidArgumentException for >99-byte TLV value');
        } catch (InvalidArgumentException) {
            $this->addToAssertionCount(1);
        }

        // Non-positive or invalid amount rejected
        $valid = $this->buildValidStaticQris($qris);
        $this->expectException(InvalidArgumentException::class);
        $qris->toDynamic($valid, '0');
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
