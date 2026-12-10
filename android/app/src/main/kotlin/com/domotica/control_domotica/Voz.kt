package com.domotica.control_domotica

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.provider.Settings
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer

/**
 * Lo que la voz de la app necesita de Android (ver lib/voice/voice_system.dart).
 *
 * El reconocimiento de voz es el de Google: con internet entiende el español siempre; sin internet, solo si el
 * teléfono tiene el español descargado. Si no lo tiene, Android contesta «falta el idioma».
 */
object Voz {
    /**
     * true si el teléfono tiene internet de verdad. Se mira la red de todo el teléfono, que es la que usa la app
     * de Google, y no la red de la placa a la que esta app se ata para hablar con el ESP32 (esa no tiene internet).
     */
    fun hayInternet(context: Context): Boolean {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return false
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    /**
     * Pide descargar [idioma] («es-US») para reconocer sin internet. Android 13 o más nuevo lo hace con su propio
     * aviso; en los anteriores (o si falla) se abren los ajustes de voz para descargarlo a mano.
     */
    fun descargar(activity: Activity, idioma: String, handler: Handler) {
        if (Build.VERSION.SDK_INT >= 33 && SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
            try {
                val reconocedor = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
                val pedido = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, idioma)
                reconocedor.triggerModelDownload(pedido)
                // Se cierra después: si se cierra enseguida, el pedido puede no llegar a la app de Google.
                handler.postDelayed({ reconocedor.destroy() }, 15_000)
                return
            } catch (_: Exception) {
            }
        }
        for (i in listOf(Intent(Settings.ACTION_VOICE_INPUT_SETTINGS), Intent(Settings.ACTION_SETTINGS))) {
            try {
                activity.startActivity(i)
                return
            } catch (_: ActivityNotFoundException) {
            }
        }
    }
}
