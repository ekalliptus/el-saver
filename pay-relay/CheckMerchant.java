// javac -d build/check app/src/main/java/com/ekalliptus/payrelay/Merchant.java CheckMerchant.java && java -ea -cp build/check CheckMerchant
import com.ekalliptus.payrelay.Merchant;

class CheckMerchant {
    public static void main(String[] args) {
        String incoming = "Pembayaran QRIS diterima Rp 199.000,00";
        assert Merchant.accepts("id.dana", incoming, 199000);
        assert Merchant.accepts("id.dana", "QRIS: Dana masuk Rp50.000", 50000);
        assert !Merchant.accepts("id.dana", incoming, 199);
        assert !Merchant.accepts("id.dana", "Pembayaran QRIS berhasil Rp50.000", 50000);
        assert !Merchant.accepts("id.dana", "QRIS masuk Rp50.000, saldo Rp75.000", 50000);
        assert !Merchant.accepts("id.dana", "Dana masuk Rp50.000", 50000);
        assert !Merchant.accepts("id.dana", "QRIS masuk Rp50.000 cashback", 50000);
        assert !Merchant.accepts("id.dana", "QRIS masuk Rp50.000,99", 50000);
        assert !Merchant.accepts("other", incoming, 199000);
    }
}
