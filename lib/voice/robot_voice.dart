import 'dart:async';

import '../core/firmware.dart';
import '../core/protocol.dart';
import '../models/device.dart';
import '../models/letras.dart';
import '../state/app_state.dart';
import 'voice_commands.dart';

/// Órdenes de voz para el robot que escribe (desde carro-0.8). Cada movimiento es un paso medido que termina
/// solo: «adelante» avanza 10 cm, «adelante 20» avanza 20, «gira a la derecha» gira 90°. Así no hace falta
/// alcanzar a decir «para» (entre hablar y que el robot lo reciba pasa un segundo o dos), y la cerca de la hoja
/// lo sigue cuidando. Varias órdenes en una frase se hacen una después de la otra.

/// Un paso de una orden: la línea que se manda, qué se dice al hacerlo y qué respuesta del robot lo confirma.
class RobotStep {
  final String line;
  final String said;

  /// Tarda en hacerse (avanzar, girar): si viene otro paso después, se espera a que termine (OK:LLEGO).
  final bool moves;
  final bool Function(Msg m) confirms;
  const RobotStep(this.line, this.said, this.confirms, {this.moves = false});
}

/// Una orden de voz para el robot: uno o varios pasos.
class RobotOrder implements VoiceOrder {
  final List<RobotStep> steps;
  const RobotOrder(this.steps);

  @override
  String get done {
    final parts = steps.map((s) => s.said).toList();
    final text = parts.length == 1 ? parts.single : '${parts.sublist(0, parts.length - 1).join(', ')} y ${parts.last}';
    return text[0].toUpperCase() + text.substring(1);
  }

  /// Cuánto puede esperar cada paso a que el robot diga que empezó, y a que termine (un metro tarda unos 35 s).
  static const startTimeout = Duration(milliseconds: 2500), arriveTimeout = Duration(seconds: 60);

  @override
  Future<String?> run(Session s) async {
    if (!s.connected) return 'El robot no está conectado.';
    if (steps.any((st) => st.moves) && !takesSteps(s)) return 'Para moverlo con la voz, actualiza el robot a carro-0.8.';
    for (var i = 0; i < steps.length; i++) {
      final problem = await _run(s, steps[i], waitArrival: steps[i].moves && i < steps.length - 1);
      if (problem != null) return problem;
    }
    return null;
  }

  /// Manda un paso y espera que el robot lo empiece (y que lo termine, si [waitArrival]).
  static Future<String?> _run(Session s, RobotStep step, {required bool waitArrival}) async {
    final started = Completer<String?>(), arrived = Completer<String?>();
    void end(Completer<String?> c, String? problem) {
      if (!c.isCompleted) c.complete(problem);
    }

    // Primero se escucha y después se manda: una respuesta rápida no se pierde.
    final sub = s.messages.listen((m) {
      if (!started.isCompleted) {
        if (step.confirms(m)) end(started, null);
        if (m.kind == 'ERR') end(started, _capital(m.value));
        if (m.kind == 'AUTH') end(started, 'El robot pide la clave.');
        return;
      }
      if (m.kind == 'OK' && m.value == 'LLEGO') end(arrived, null);
      if ((m.kind == 'OK' || m.kind == 'ERR') && m.value.startsWith('camino cancelado')) end(arrived, 'Se detuvo antes de terminar.');
    });
    try {
      s.sendRaw(step.line);
      final problem = await started.future.timeout(startTimeout, onTimeout: () => 'El robot no respondió.');
      if (problem != null || !waitArrival) return problem;
      return await arrived.future.timeout(arriveTimeout, onTimeout: () => 'El robot no terminó de moverse.');
    } finally {
      await sub.cancel();
    }
  }

  /// MOVER y GIRAR existen desde carro-0.8 (la demo los tiene).
  static bool takesSteps(Session s) {
    final fw = s.device.firmware;
    return s.device.transport == Transport.demo || (fw != null && !Firmware.isNewer('carro-0.8', fw));
  }
}

const _help = 'Puedo avanzar, retroceder, girar, parar, subir o bajar el lápiz y escribir. '
    'Por ejemplo: «adelante 20» o «gira a la derecha».';

const _stopWords = {'detente', 'detenlo', 'detenerse', 'alto', 'frena', 'frenar', 'frenalo', 'stop', 'quieto', 'quieta', 'parar', 'paralo', 'parate', 'basta'};
const _forwardWords = {'adelante', 'avanza', 'avanzar', 'avance', 'avanzas', 'sigue', 'seguir', 'recto', 'derecho', 'frente', 'adelantate'};
const _backWords = {'atras', 'retrocede', 'retroceder', 'retrocedes', 'reversa', 'regresa', 'regresar', 'retrocedele'};
const _penWords = {'lapiz', 'marcador', 'plumon', 'pluma', 'boligrafo'};
const _penDown = {'baja', 'bajar', 'bajalo', 'abajo', 'pon', 'apoya', 'apoyalo'};
const _penUp = {'sube', 'subir', 'subelo', 'arriba', 'levanta', 'levantalo', 'quita', 'quitalo'};

const _numberWords = {
  'uno': 1, 'una': 1, 'un': 1, 'dos': 2, 'tres': 3, 'cuatro': 4, 'cinco': 5, 'seis': 6, 'siete': 7, 'ocho': 8, 'nueve': 9,
  'diez': 10, 'once': 11, 'doce': 12, 'trece': 13, 'catorce': 14, 'quince': 15, 'veinte': 20, 'veinticinco': 25,
  'treinta': 30, 'cuarenta': 40, 'cuarentaicinco': 45, 'cincuenta': 50, 'sesenta': 60, 'setenta': 70, 'ochenta': 80,
  'noventa': 90, 'cien': 100, 'ciento': 100,
};
const _units = {'metro', 'metros', 'centimetro', 'centimetros', 'cm', 'milimetro', 'milimetros', 'mm', 'grado', 'grados'};

/// Entiende una frase para el robot. Si alguna parte no se entiende, no se manda nada.
VoiceParse<RobotOrder> parseRobotCommand(String heard) {
  // «Escribe …»: lo que sigue es el texto tal cual (con su Ñ), como lo dibuja el robot.
  final write = RegExp(r'^\s*(?:robot\s*,?\s*)?(?:escribe|escribi|escribir|escribeme)\s*(.*)$', caseSensitive: false).firstMatch(heard);
  if (write != null) {
    final text = Letras.normalizar(write.group(1)!);
    if (text.isEmpty) return const VoiceParse.fail('¿Qué escribo? Di «escribe» y la palabra.');
    return VoiceParse.ok(RobotOrder([
      RobotStep('ESCRIBIR:$text', 'escribo «$text»', (m) => m.kind == 'OK' && m.value.startsWith('ESCRIBIENDO')),
    ]));
  }

  final text = normalize(heard).replaceFirst(RegExp(r'^(?:robot|oye|hey|ok) '), '');
  if (text.isEmpty) return const VoiceParse.fail('No escuché nada.');
  final steps = <RobotStep>[];
  for (final clause in splitClauses(text)) {
    final step = _step(clause.split(' '));
    if (step == null) return VoiceParse.fail(steps.isEmpty && splitClauses(text).length == 1 ? _help : 'No entendí «$clause». $_help');
    if (step.line == 'PARAR') return VoiceParse.ok(RobotOrder([step])); // parar va solo y primero: no se hace nada más
    steps.add(step);
  }
  if (steps.isEmpty) return const VoiceParse.fail(_help);
  return VoiceParse.ok(RobotOrder(steps));
}

RobotStep? _step(List<String> words) {
  bool has(Set<String> set) => words.any(set.contains);
  final turnRight = words.contains('derecha'), turnLeft = words.contains('izquierda');
  final moving = has(_forwardWords) || has(_backWords) || turnRight || turnLeft || words.contains('vuelta');

  // Parar: una palabra de parar, o «para» al principio sin un movimiento («para adelante» es avanzar).
  if (has(_stopWords) || (words.first == 'para' && !moving && !has(_penWords))) {
    return RobotStep('PARAR', 'me detengo', (m) => m.kind == 'OK' && m.value == 'PARADO');
  }

  if (has(_penWords)) {
    if (has(_penDown)) return RobotStep('V28:1', 'bajo el lápiz', (m) => m.pin == 28 && m.value == '1');
    if (has(_penUp)) return RobotStep('V28:0', 'subo el lápiz', (m) => m.pin == 28 && m.value == '0');
    return null;
  }

  final small = words.contains('poco') || words.contains('poquito') || words.contains('poquitico');
  final amount = _number(words);

  if (words.contains('vuelta') && !turnRight && !turnLeft) {
    final full = words.contains('completa') || (words.contains('una') && !words.contains('media'));
    final deg = words.contains('media') || !full ? 180 : 360;
    return _turn(deg, deg == 180 ? 'doy media vuelta' : 'doy una vuelta completa');
  }
  if (turnRight || turnLeft) {
    if (turnRight && turnLeft) return null;
    final deg = small ? 30 : (amount ?? 90);
    if (deg <= 0 || deg > 360) return null;
    final side = turnRight ? 'la derecha' : 'la izquierda';
    return _turn(turnRight ? -deg : deg, deg == 90 ? 'giro a $side' : 'giro $deg grados a $side');
  }

  final back = has(_backWords);
  if (back || has(_forwardWords)) {
    if (back && has(_forwardWords.difference({'derecho', 'recto'}))) return null; // «adelante y atrás» en la misma parte
    final mm = small ? 50 : _millimeters(words, amount) ?? 100;
    if (mm <= 0 || mm > 1000) return null;
    final cm = mm % 10 == 0 ? '${mm ~/ 10}' : (mm / 10).toStringAsFixed(1).replaceAll('.', ',');
    return RobotStep(
      'MOVER:${back ? -mm : mm}',
      '${back ? 'retrocedo' : 'avanzo'} $cm ${cm == '1' ? 'centímetro' : 'centímetros'}',
      (m) => m.kind == 'OK' && m.value.startsWith('MOVER'),
      moves: true,
    );
  }
  return null;
}

RobotStep _turn(int deg, String said) => RobotStep('GIRAR:$deg', said, (m) => m.kind == 'OK' && m.value.startsWith('GIRAR'), moves: true);

/// El primer número de la frase: en cifras o en palabras («veinte»). «Un» y «una» solo cuentan antes de una
/// unidad («un metro»): en «gira un poco» no son un número.
int? _number(List<String> words) {
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    final digits = int.tryParse(w);
    if (digits != null) return digits;
    final n = _numberWords[w];
    if (n == null) continue;
    if (n == 1 && w != 'uno' && !(i + 1 < words.length && _units.contains(words[i + 1]))) continue;
    return n;
  }
  return null;
}

/// La distancia en mm: centímetros si no se dice otra unidad (o «medio metro»).
int? _millimeters(List<String> words, int? amount) {
  if (words.contains('medio') && words.contains('metro')) return 500;
  if (amount == null) return null;
  if (words.contains('metro') || words.contains('metros')) return amount * 1000;
  if (words.contains('milimetro') || words.contains('milimetros') || words.contains('mm')) return amount;
  return amount * 10;
}

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
