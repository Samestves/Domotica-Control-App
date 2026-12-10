import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../models/controls.dart';
import '../state/app_state.dart';
import 'voice_commands.dart';
import 'voice_system.dart';

enum VoiceStatus {
  idle,

  /// Abriendo el micrófono: todavía no conviene hablar.
  starting,
  listening,

  /// Orden enviada; esperando que la placa la confirme.
  working,

  /// La placa confirmó.
  done,

  /// No se escuchó nada, o no se entendió la frase.
  unclear,

  /// La placa no respondió, o respondió con un error.
  failed,
}

/// Qué se le puede ofrecer a la persona cuando la voz falla.
enum VoiceFix {
  none,

  /// Sin internet (o sin el español descargado): descargar el español para usar la voz sin conexión, o escribir.
  spanish,
}

/// Escucha una frase con el reconocimiento de voz del teléfono (el mismo de Google),
/// la convierte en una orden para la placa, espera su confirmación y la dice en voz alta.
/// Qué frases entiende lo decide [understand]: las de la casa si no se dice otra cosa.
class VoiceController extends ChangeNotifier {
  /// Convierte una frase en una orden para la placa de [Session] (o dice por qué no se entendió).
  final VoiceParse Function(Session s, String phrase) understand;

  /// Si el teléfono tiene internet (las pruebas lo reemplazan).
  final Future<bool> Function() online;

  VoiceController({VoiceParse Function(Session s, String phrase)? understand, Future<bool> Function()? online})
      : understand = understand ?? _casa,
        online = online ?? VoiceSystem.online;

  static VoiceParse _casa(Session s, String phrase) => parseCasaCommand(phrase, isEnabled: (c) => c.isEnabledOn(s.device));

  /// Los idiomas que se prueban, en orden, cuando Android dice que le falta uno: el español del teléfono
  /// (es-VE, es-CO…), después los dos que Google deja descargar para usar sin internet (Estados Unidos y España)
  /// y al final el idioma del teléfono sin pedir ninguno (null). [available] son los que ofrece el reconocedor.
  @visibleForTesting
  static List<String?> spanishCandidates(String? system, List<String> available) {
    String norm(String id) => id.replaceAll('_', '-').toLowerCase();
    bool spanish(String id) => norm(id).startsWith('es');
    final out = <String?>[];
    void add(String? id) {
      if (!out.contains(id)) out.add(id);
    }

    if (system != null && spanish(system)) add(system);
    for (final want in const ['es-us', 'es-es', 'es-419', 'es-mx']) {
      for (final id in available) {
        if (norm(id) == want) add(id);
      }
    }
    if (out.isEmpty) {
      final any = available.where(spanish);
      if (any.isNotEmpty) add(any.first);
    }
    add(null);
    return out;
  }

  /// El reconocedor es uno solo para toda la app (el plugin siempre devuelve el mismo).
  /// Por eso cada pantalla le conecta sus avisos al abrir y se los quita al cerrar.
  final _stt = SpeechToText();
  final _tts = FlutterTts();
  bool _ready = false;
  bool _ttsReady = false;
  bool _disposed = false;
  Future<bool>? _initializing;

  /// Ver [spanishCandidates]. Se avanza al siguiente cuando Android dice que le falta el idioma, y se queda en
  /// el que funcionó.
  List<String?> _locales = const [null];
  int _localeAt = 0;
  String? get _locale => _locales[_localeAt];

  /// El reconocedor ofrece algún español (si no, hay que agregarlo en los ajustes de voz de Google).
  bool _hasSpanish = true;

  /// Qué se puede ofrecer después de un fallo (ver [VoiceFix]).
  VoiceFix fix = VoiceFix.none;

  /// Por qué no se pudo usar el reconocimiento de voz, para explicarlo.
  String _initProblem = 'No puedo usar el micrófono. Revisa el permiso en Ajustes.';

  /// Cuándo empezó la escucha actual: los avisos que llegan justo después son del turno anterior.
  DateTime _listenStarted = DateTime(0);
  static const _staleWindow = Duration(milliseconds: 300);

  /// Se llama justo antes de mandar una orden que se entendió. El panel del robot la usa para soltar el joystick y
  /// el acelerador: si el acelerador quedaba puesto, la app lo seguía repitiendo y el robot volvía a andar apenas la
  /// voz lo paraba (o al terminar un «adelante»).
  VoidCallback? onOrder;

  VoiceStatus status = VoiceStatus.idle;

  /// Lo que va entendiendo mientras hablas.
  String heard = '';

  /// Volumen del micrófono de 0 a 1, para que las barritas se muevan con la voz.
  double level = 0;

  /// Resultado para mostrar: «Puerta principal abierta», «La casa no respondió»...
  String message = '';

  Session? _session;
  Timer? _clear;

  /// Cada toque del micrófono es un turno. Los avisos del reconocedor de un turno anterior se ignoran.
  int _turn = 0;
  bool _handled = false;
  bool _retried = false;

  /// Cuánto esperar el resultado final después de que el reconocedor deja de escuchar.
  static const _finalWait = Duration(milliseconds: 700);

  // El fin de la frase lo decide Android (deja de escuchar ~1 s después de que te callas).
  // No se usa «pauseFor»: el plugin lo cuenta desde que se abre el micrófono, y si tardabas
  // en empezar a hablar, cerraba el micrófono sin haberte escuchado.

  /// Si lo escuchado ya es una orden completa y no cambia en este tiempo, se ejecuta sin esperar el silencio.
  static const _stableFor = Duration(milliseconds: 850);
  Timer? _stable;

  /// Último error del reconocedor en este turno (para explicar bien por qué no entendió).
  String? _lastError;

  /// Cronómetro de cada orden, para medir dónde se va el tiempo (sale en el registro del teléfono).
  final _clock = Stopwatch();
  void _mark(String what) => debugPrint('[voz] +${_clock.elapsedMilliseconds} ms  $what');

  bool get listening => status == VoiceStatus.listening || status == VoiceStatus.starting;

  /// Prepara el reconocimiento una sola vez a la vez (si se toca el micrófono mientras se prepara, se espera).
  Future<bool> _init() {
    if (_ready) {
      _attach();
      return Future.value(true);
    }
    return _initializing ??= _initNow().whenComplete(() => _initializing = null);
  }

  Future<bool> _initNow() async {
    try {
      _ready = await _stt.initialize(onStatus: _onStatus, onError: _onError);
    } on PlatformException catch (e) {
      _ready = false;
      _initProblem = e.code == 'recognizerNotAvailable'
          ? 'Este teléfono no tiene reconocimiento de voz. Instala o activa la app de Google.'
          : 'No pude iniciar el reconocimiento de voz (${e.code}).';
      return false;
    } catch (e) {
      _ready = false;
      _initProblem = 'No pude iniciar el reconocimiento de voz.';
      return false;
    }
    if (!_ready) {
      var allowed = true;
      try {
        allowed = await _stt.hasPermission;
      } catch (_) {}
      _initProblem = allowed
          ? 'No pude iniciar el reconocimiento de voz. Revisa que la app de Google esté activada.'
          : 'Necesito permiso para usar el micrófono. Actívalo en Ajustes → Apps → Control Domótica → Permisos.';
      return false;
    }
    _attach();
    try {
      final available = [for (final l in await _stt.locales()) l.localeId];
      final system = (await _stt.systemLocale())?.localeId;
      _locales = spanishCandidates(system, available);
      _hasSpanish = _locales.first != null;
    } catch (_) {
      _locales = const [null]; // se usa el idioma del teléfono
    }
    _localeAt = 0;
    return true;
  }

  /// Pide descargar el español para entender sin internet (ver [VoiceSystem.downloadSpanish]).
  Future<void> downloadSpanish() {
    final offline = _locales.firstWhere((l) => l != null && RegExp(r'^es[-_](US|ES)$', caseSensitive: false).hasMatch(l),
        orElse: () => 'es-US');
    return VoiceSystem.downloadSpanish(offline!.replaceAll('_', '-'));
  }

  /// Conecta los avisos del reconocedor a esta pantalla (otra pantalla pudo haberlos tenido antes).
  void _attach() {
    _stt.statusListener = _onStatus;
    _stt.errorListener = _onError;
  }

  /// La voz de la app (lo que dice en voz alta), aparte del reconocimiento: así los avisos siempre salen en español.
  Future<void> _initTts() async {
    if (_ttsReady) return;
    try {
      await _tts.setLanguage('es-ES');
      await _tts.setSpeechRate(0.56);
      await _tts.awaitSpeakCompletion(false);
      _ttsReady = true;
    } catch (_) {}
  }

  /// Prepara el reconocimiento y la voz antes del primer toque, para que la primera orden no espere.
  Future<void> warmUp() async {
    await _initTts();
    await _init(); // si falla, al tocar el micrófono se explica el problema
  }

  /// Toca el micrófono: empieza a escuchar. Si ya escuchaba, termina y procesa lo que oyó.
  Future<void> toggle(Session s) async {
    if (_disposed) return;
    if (listening) return _stop();
    // Mientras la placa confirma la orden anterior, el micrófono espera: si no, la confirmación vieja
    // pisaría la orden nueva.
    if (status == VoiceStatus.working) return;
    _session = s;
    _clear?.cancel();
    _stable?.cancel();
    _clock
      ..reset()
      ..start();
    await _initTts();
    // Que el micrófono no escuche a la propia app. Sin voz para hablar (hay teléfonos sin ella) el micrófono
    // igual tiene que abrirse: antes este paso fallaba y la orden nunca llegaba a escucharse.
    try {
      await _tts.stop();
    } catch (_) {}
    if (!await _init()) {
      _show(VoiceStatus.failed, _initProblem);
      return;
    }
    if (_disposed) return;
    _turn++;
    _retried = false;
    _langTries = 0;
    fix = VoiceFix.none;
    heard = '';
    message = '';
    level = 0;
    _lastError = null;
    _handled = false;
    status = VoiceStatus.starting;
    notifyListeners();
    // «Escuchando» aparece cuando llega sonido del micrófono (ahí sí está listo).
    // Por si el teléfono no informa el volumen, se pasa igual a «Escuchando» a los 1,2 s.
    final turn = _turn;
    Timer(const Duration(milliseconds: 1200), () {
      if (turn != _turn || status != VoiceStatus.starting) return;
      _mark('sin datos de volumen: paso a «Escuchando»');
      status = VoiceStatus.listening;
      notifyListeners();
    });
    await _listen();
  }

  /// Volumen del micrófono (dB que da Android, más o menos de −2 a 10).
  void _onLevel(int turn, double db) {
    if (turn != _turn || _disposed) return;
    var changed = false;
    if (status == VoiceStatus.starting) {
      _mark('micrófono listo (llegó sonido)');
      status = VoiceStatus.listening;
      HapticFeedback.lightImpact();
      changed = true; // aunque el primer sonido sea silencio, la barra debe pasar a «Escuchando»
    }
    final v = ((db + 2) / 12).clamp(0.0, 1.0);
    if (!changed && (v - level).abs() < 0.04) return;
    level = v;
    notifyListeners();
  }

  Future<void> _listen() async {
    final turn = _turn;
    _listenStarted = DateTime.now();
    try {
      await _listenNow(turn);
    } catch (e) {
      if (turn != _turn || _disposed) return;
      _turn++;
      _show(VoiceStatus.failed, 'No pude abrir el micrófono. Intenta de nuevo.', speak: false);
    }
  }

  Future<void> _listenNow(int turn) async {
    await _stt.listen(
      onResult: (r) {
        if (turn != _turn) return;
        if (status == VoiceStatus.starting) status = VoiceStatus.listening;
        if (r.recognizedWords.isNotEmpty) {
          if (heard.isEmpty) _mark('primeras palabras');
          heard = r.recognizedWords;
        }
        notifyListeners();
        if (r.finalResult) {
          _mark('resultado final: «$heard»');
          _finish(turn);
        } else {
          _maybeRunEarly(turn);
        }
      },
      listenOptions: SpeechListenOptions(
        localeId: _locale,
        listenFor: const Duration(seconds: 15),
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation, // frases largas con varias órdenes
      ),
      onSoundLevelChange: (db) => _onLevel(turn, db),
    );
    _mark('listen() pedido');
  }

  Future<void> _stop() async {
    final turn = _turn;
    _stable?.cancel();
    await _stt.stop();
    Timer(_finalWait, () => _finish(turn));
  }

  /// Palabras con las que una frase todavía no puede haber terminado («enciende la luz de…»).
  static const _dangling = {
    'de', 'del', 'la', 'el', 'los', 'las', 'y', 'e', 'al', 'a', 'en', 'con', 'por', 'para', 'que', 'un', 'una', 'mi',
    'luego', 'después', 'despues', 'también', 'tambien', 'además', 'ademas', 'todas', 'todos',
    'no', 'menos', 'excepto', 'salvo', // «apaga la de la sala, no…»: lo importante viene después
  };

  /// Si lo que va escuchando ya es una orden completa y deja de cambiar, la ejecuta sin esperar el silencio final.
  void _maybeRunEarly(int turn) {
    _stable?.cancel();
    final s = _session;
    final text = heard.trim();
    if (s == null || text.isEmpty) return;
    final words = text.toLowerCase().split(RegExp(r'\s+'));
    if (_dangling.contains(words.last)) return;
    if (understand(s, text).command == null) return;
    _stable = Timer(_stableFor, () {
      if (turn != _turn || heard.trim() != text || _handled || !listening) return;
      _mark('frase completa: no espero el silencio');
      _stt.stop();
      _finish(turn);
    });
  }

  /// Un aviso que llega justo después de empezar a escuchar es del turno anterior (por ejemplo, el «done» del stop).
  bool get _stale => DateTime.now().difference(_listenStarted) < _staleWindow;

  void _onStatus(String s) {
    if (_disposed) return;
    final turn = _turn;
    _mark('estado: $s');
    if (_stale) return;
    // Ojo: Android dice «listening» apenas se pide, antes de estar listo. Por eso no se usa aquí.
    // Dejó de escuchar: se espera un poco el resultado final antes de decidir.
    if ((s == 'done' || s == 'notListening') && status == VoiceStatus.listening) {
      Timer(_finalWait, () => _finish(turn));
    }
  }

  static const _languageErrors = {'error_language_unavailable', 'error_language_not_supported'};
  static const _networkErrors = {'error_network', 'error_network_timeout', 'error_server', 'error_server_disconnected'};

  /// Idiomas probados en este turno después de que Android dijo que le faltaba uno.
  int _langTries = 0;

  void _onError(SpeechRecognitionError e) {
    if (_disposed) return;
    final turn = _turn;
    final err = e.errorMsg;
    _mark('error: $err');
    final busy = err == 'error_busy' || err == 'error_client';
    // Un error del stop() anterior no cierra este turno. Los del idioma sí cuentan: llegan enseguida.
    if (_stale && !busy && !_languageErrors.contains(err)) return;
    _lastError = err;
    // El reconocedor seguía ocupado con el turno anterior: se reintenta una vez.
    if (busy && !_retried && heard.isEmpty) {
      _retried = true;
      Timer(const Duration(milliseconds: 400), () {
        if (turn == _turn && listening) _listen();
      });
      return;
    }
    // Le falta este idioma (por ejemplo, sin internet solo sirve el español descargado): se prueba el siguiente.
    if (_languageErrors.contains(err) && heard.isEmpty && _langTries < _locales.length - 1) {
      _langTries++;
      final before = _locale;
      _localeAt = (_localeAt + 1) % _locales.length;
      _mark('sin el idioma $before: pruebo ${_locale ?? 'el del teléfono'}');
      Timer(const Duration(milliseconds: 250), () {
        if (turn == _turn && listening) _listen();
      });
      return;
    }
    if (_languageErrors.contains(err) || _networkErrors.contains(err)) {
      _turn++;
      _explainOffline(language: _languageErrors.contains(err));
      return;
    }
    final problem = switch (err) {
      'error_permission' || 'error_insufficient_permissions' =>
        'Necesito permiso para usar el micrófono. Actívalo en Ajustes → Apps → Control Domótica → Permisos.',
      'error_audio_error' => 'Otra app está usando el micrófono. Ciérrala e intenta de nuevo.',
      'error_too_many_requests' => 'El reconocimiento de voz pidió una pausa. Espera unos segundos e intenta de nuevo.',
      _ => null,
    };
    if (problem != null) {
      _turn++;
      _show(VoiceStatus.failed, problem, speak: false);
      return;
    }
    // Silencio o algo que no se reconoció: se usa lo que haya escuchado.
    Timer(const Duration(milliseconds: 300), () => _finish(turn));
  }

  /// La voz no puede entender: le falta el idioma o el internet. Explica cuál de las dos y ofrece el arreglo.
  Future<void> _explainOffline({required bool language}) async {
    _localeAt = 0; // el próximo toque vuelve a empezar por el mejor idioma
    final turn = _turn;
    final hasInternet = await online();
    if (_disposed || turn != _turn) return; // ya empezó otro turno: no se pisa
    final text = !hasInternet
        ? 'Sin internet, la voz necesita el español descargado en el teléfono. Conéctate a internet o descárgalo.'
        : language
            ? 'Al reconocimiento de voz le falta el español. Descárgalo y vuelve a intentar.'
            : 'El reconocimiento de voz no contestó. Revisa el internet e intenta de nuevo.';
    _show(VoiceStatus.failed, text, speak: false, fix: VoiceFix.spanish);
  }

  /// Termina el turno una sola vez y procesa la frase.
  void _finish(int turn) {
    if (turn != _turn || _handled || !listening) return;
    _handled = true;
    _stable?.cancel();
    final s = _session;
    if (heard.trim().isEmpty) {
      final noMatch = _lastError == 'error_no_match';
      _show(
        VoiceStatus.unclear,
        !_hasSpanish
            ? 'Tu teléfono no tiene el español para el reconocimiento de voz. Agrégalo en los ajustes de voz de Google.'
            : noMatch
                ? 'Te escuché, pero no entendí las palabras. Habla un poco más cerca del teléfono.'
                : 'No te escuché. Toca el micrófono y habla cuando diga «Escuchando».',
        speak: false,
      );
    } else if (s != null) {
      handle(s, heard);
    }
  }

  /// Interpreta una frase y la ejecuta. Público para poder escribir la orden en vez de decirla.
  Future<void> handle(Session s, String phrase) async {
    heard = phrase;
    final parsed = understand(s, phrase);
    final cmd = parsed.command;
    if (cmd == null) {
      _show(VoiceStatus.unclear, parsed.problem!);
      return;
    }
    onOrder?.call();
    final turn = _turn;
    status = VoiceStatus.working;
    message = cmd.done;
    notifyListeners();
    _mark('orden enviada');
    final problem = await cmd.run(s);
    _mark(problem == null ? 'la placa confirmó' : 'sin confirmar: $problem');
    if (_disposed || turn != _turn) return; // se salió de la pantalla o empezó otra orden: no hablar encima
    problem == null ? _show(VoiceStatus.done, cmd.done) : _show(VoiceStatus.failed, problem);
  }

  void _show(VoiceStatus st, String text, {bool speak = true, VoiceFix fix = VoiceFix.none}) {
    if (_disposed) return;
    status = st;
    message = text;
    this.fix = fix;
    notifyListeners();
    if (speak) _tts.speak(text).ignore();
    _clear?.cancel();
    // Con un arreglo para ofrecer, el aviso se queda más: hay que leerlo y tocar el botón.
    _clear = Timer(Duration(seconds: fix == VoiceFix.none ? 8 : 30), () {
      if (listening || status == VoiceStatus.working) return;
      status = VoiceStatus.idle;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _turn++;
    _clear?.cancel();
    _stable?.cancel();
    // Se sueltan los avisos antes de cancelar: el «notListening» del cancel ya no llega aquí.
    if (_stt.statusListener == _onStatus) _stt.statusListener = null;
    if (_stt.errorListener == _onError) _stt.errorListener = null;
    _stt.cancel().ignore();
    _tts.stop().ignore();
    super.dispose();
  }
}
