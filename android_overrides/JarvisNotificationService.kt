package com.jarvis.jarvis_app

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Legge SOLO le notifiche di pagamento dell'app Intesa Sanpaolo e le manda al server Jarvis, che ne ricava
 * negozio, importo e data. Tutte le altre notifiche vengono scartate subito e non vengono mai lette.
 * Se il server non risponde la notifica resta in coda sul telefono e si riprova alla successiva.
 */
class JarvisNotificationService : NotificationListenerService() {
    private val esecutore = Executors.newSingleThreadExecutor()

    override fun onListenerConnected() {
        esecutore.execute { svuotaCoda() }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (!eIntesa(sbn.packageName)) return
        val extras = sbn.notification.extras
        val titolo = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val testo = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: ""
        if (!testo.contains("Hai pagato", ignoreCase = true)) return
        val voce = JSONObject().put("titolo", titolo).put("testo", testo).put("quando_ms", sbn.postTime)
        esecutore.execute {
            accoda(voce)
            svuotaCoda()
        }
    }

    private fun eIntesa(pacchetto: String): Boolean {
        if (pacchetto.contains("intesa", ignoreCase = true)) return true
        return try {
            val info = packageManager.getApplicationInfo(pacchetto, 0)
            packageManager.getApplicationLabel(info).toString().contains("intesa sanpaolo", ignoreCase = true)
        } catch (e: Exception) {
            false
        }
    }

    private fun prefs() = getSharedPreferences("jarvis_notifiche", Context.MODE_PRIVATE)

    @Synchronized
    private fun accoda(voce: JSONObject) {
        val coda = JSONArray(prefs().getString("coda", "[]"))
        coda.put(voce)
        while (coda.length() > 50) coda.remove(0)
        prefs().edit().putString("coda", coda.toString()).apply()
    }

    /** Le impostazioni dell'app Flutter stanno in "FlutterSharedPreferences" (chiavi con prefisso "flutter."). */
    private fun indirizzi(): Pair<List<String>, String> {
        val p = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val basi = listOf(p.getString("flutter.serverUrl", "") ?: "", p.getString("flutter.serverUrlFuori", "") ?: "")
            .map { it.trim().trimEnd('/') }.filter { it.isNotEmpty() }
        return Pair(basi, p.getString("flutter.token", "") ?: "")
    }

    @Synchronized
    private fun svuotaCoda() {
        val coda = JSONArray(prefs().getString("coda", "[]"))
        if (coda.length() == 0) return
        val (basi, token) = indirizzi()
        if (basi.isEmpty() || token.isEmpty()) return
        val rimaste = JSONArray()
        for (i in 0 until coda.length()) {
            val voce = coda.getJSONObject(i)
            if (!invia(basi, token, voce)) rimaste.put(voce)
        }
        prefs().edit().putString("coda", rimaste.toString()).apply()
    }

    /** true = il server ha risposto (anche con "ignorata" o "gia salvato"): non serve riprovare. */
    private fun invia(basi: List<String>, token: String, voce: JSONObject): Boolean {
        for (base in basi) {
            try {
                val c = URL("$base/spese/notifica").openConnection() as HttpURLConnection
                c.connectTimeout = 5000
                c.readTimeout = 10000
                c.requestMethod = "POST"
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json")
                c.setRequestProperty("X-Token", token)
                c.outputStream.use { it.write(voce.toString().toByteArray(Charsets.UTF_8)) }
                val codice = c.responseCode
                c.disconnect()
                if (codice in 200..299) return true
                if (codice == 422) return true // notifica che il server non sa leggere: inutile riprovarla
            } catch (e: Exception) {
                // server non raggiungibile da questo indirizzo: provo l'altro
            }
        }
        return false
    }
}
