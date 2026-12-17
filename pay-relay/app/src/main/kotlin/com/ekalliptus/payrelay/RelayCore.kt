package com.ekalliptus.payrelay

import android.content.Context
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import java.net.HttpURLConnection
import java.net.URL
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Shared webhook logic used by both the listener service and the test UI. */
object RelayCore {
    private val secureRandom = SecureRandom()

    private fun generateNonce(): String {
        val bytes = ByteArray(16)
        secureRandom.nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it) }
    }

    fun log(context: Context, line: String) {
        val prefs = context.getSharedPreferences("relay", Context.MODE_PRIVATE)
        val stamp = SimpleDateFormat("MM-dd HH:mm:ss", Locale.US).format(Date())
        val log = prefs.getString("log", "") ?: ""
        prefs.edit()
            .putString("log", "[$stamp] $line\n" + log.take(4000))
            .apply()
    }

    /** Dedup guard for re-posted/summarized notifications of the same amount. */
    fun isDuplicate(context: Context, amount: Long): Boolean {
        val prefs = context.getSharedPreferences("relay", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        val lastAt = prefs.getLong("amt_${amount}_at", 0L)
        if (now - lastAt < 10 * 60 * 1000L) return true
        prefs.edit().putLong("amt_${amount}_at", now).apply()
        return false
    }

    /** Who hears about money-in: each server matches only its own waiting payments. */
    private class Target(val name: String, val url: String, val secret: String)

    private val targets = listOf(
        Target("EL-Saver", BuildConfig.WEBHOOK_URL, BuildConfig.WEBHOOK_SECRET),
        Target("ERP", BuildConfig.ERP_WEBHOOK_URL, BuildConfig.ERP_WEBHOOK_SECRET),
    )

    /** "EL-Saver ✓, ERP ✗": which targets were built with a secret. */
    fun secretsSummary(): String =
        targets.joinToString(", ") { "${it.name} ${if (it.secret.isEmpty()) "✗" else "✓"}" }

    /** Reports [amount] to every target that has a secret; a target that fails does not stop the rest. */
    fun postWebhook(context: Context, amount: Long) {
        for (target in targets) {
            if (target.secret.isEmpty()) {
                log(context, "${target.name}: secret kosong, dilewati")
                continue
            }
            postTo(context, target, amount)
        }
    }

    private fun postTo(context: Context, target: Target, amount: Long) {
        val secret = target.secret
        val ts = System.currentTimeMillis() / 1000
        val status = "settlement"
        val nonce = generateNonce()
        // Server contract (v2): HMAC-SHA256 over "order_id|gross_amount|status|timestamp|nonce".
        val msg = "|$amount|$status|$ts|$nonce"
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(secret.toByteArray(), "HmacSHA256"))
        val sig = mac.doFinal(msg.toByteArray()).joinToString("") { "%02x".format(it) }
        val body =
            """{"gross_amount":"$amount","status":"$status","timestamp":$ts,"nonce":"$nonce","signature":"$sig"}"""
        val result = try {
            val conn = URL(target.url).openConnection() as HttpURLConnection
            conn.requestMethod = "POST"
            conn.connectTimeout = 10000
            conn.readTimeout = 15000
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            // Cloudflare bot rules block generic client UAs; set our own.
            conn.setRequestProperty("User-Agent", "EL-Saver-PayRelay/1.0")
            conn.outputStream.use { it.write(body.toByteArray()) }
            val code = conn.responseCode
            val resp = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.use { it.readText() } ?: ""
            code to resp.take(200)
        } catch (e: Exception) {
            0 to (e.message ?: "network error")
        }
        log(context, "${target.name} Rp$amount -> ${result.first} ${result.second}")
    }
}
