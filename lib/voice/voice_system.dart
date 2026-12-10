import 'package:flutter/services.dart';

/// Lo que la voz necesita preguntarle a Android (ver Voz.kt).
///
/// El reconocimiento de voz es el de Google. Con internet entiende el español siempre. Sin internet, solo si el
/// teléfono tiene descargado el español «sin conexión»; si no, Android responde que le falta el idioma. Por eso
/// la voz se cortó en la feria: el teléfono se quedó sin internet (por ejemplo, unido a la red de la placa y sin
/// datos móviles) y no tenía el español descargado.
class VoiceSystem {
  static const _ch = MethodChannel('control_domotica/voz');

  /// true si el teléfono tiene internet de verdad. Si no se puede saber (pruebas, otra plataforma), true.
  static Future<bool> online() async {
    try {
      return await _ch.invokeMethod<bool>('hayInternet') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Pide a Android que descargue [locale] para reconocer sin internet. Android 13 o más nuevo lo descarga solo
  /// (necesita internet en ese momento); en los anteriores se abren los ajustes de voz para hacerlo a mano.
  static Future<void> downloadSpanish(String locale) async {
    try {
      await _ch.invokeMethod('descargarIdioma', {'idioma': locale});
    } catch (_) {}
  }
}
