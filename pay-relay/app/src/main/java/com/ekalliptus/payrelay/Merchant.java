package com.ekalliptus.payrelay;

import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class Merchant {
    private static final Pattern MONEY = Pattern.compile("\\brp\\.?\\s*([0-9.,]+)");
    private static final Pattern CREDIT = Pattern.compile("\\b(masuk|diterima|menerima|received)\\b");
    private static final Pattern EXCLUDE = Pattern.compile("gagal|keluar|kirim|promo|pengembalian|refund|cashback|batal|saldo|pending|menunggu|belum|tidak|transfer");

    // Only a single, unambiguous incoming QRIS amount may confirm an ERP sale.
    public static boolean accepts(String pkg, String text, long amount) {
        String lower = text.toLowerCase(Locale.ROOT);
        if (!"id.dana".equals(pkg) || amount < 1000 || amount % 1000 != 0 || !lower.contains("qris")
                || !CREDIT.matcher(lower).find() || EXCLUDE.matcher(lower).find()) return false;
        Matcher money = MONEY.matcher(lower);
        if (!money.find()) return false;
        String value = money.group(1);
        if (money.find() || !value.matches("(?:[0-9]+|[0-9]{1,3}(?:[.,][0-9]{3})+)(?:[.,]00)?")) return false;
        String digits = value.replaceFirst("[.,]00$", "").replace(".", "").replace(",", "");
        return digits.equals(Long.toString(amount));
    }
}
