import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/protocol.dart';
import '../../models/pins.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'kit.dart';

/// Calibrar el robot paso a paso, en el piso: que avance hacia adelante, que gire hacia el lado pedido, que vaya
/// derecho (el recto, desde carro-0.9), que dé la vuelta justa (el eje) y que el marcador toque el papel (su tiempo).
/// En cada paso el robot hace algo, quien mira dice qué hizo y la app corrige el ajuste que corresponde. Todo queda
/// guardado en el robot.
///
/// Por qué hace falta: el robot no tiene sensores, cuenta los pasos de cada rueda. Si una rueda gira al revés, si
/// el eje medido no es el de verdad o si una rueda avanza un poco más que la otra, se va curveado, gira de más o de
/// menos y las letras salen torcidas (una O puede salir como una V).
Future<void> showRobotCalibration(BuildContext context, Session session) =>
    showAppSheet<void>(context, (_) => RobotCalibration(session: session));

/// Lo que se calibra, en orden.
enum CalStep { forward, turn, straight, spin, pen }

class RobotCalibration extends StatefulWidget {
  final Session session;
  const RobotCalibration({super.key, required this.session});

  @override
  State<RobotCalibration> createState() => _RobotCalibrationState();
}

/// Una respuesta posible: lo que dice el botón y qué hacer.
class _Answer {
  final String label;
  final VoidCallback onTap;
  final bool good;
  const _Answer(this.label, this.onTap, {this.good = false});
}

class _RobotCalibrationState extends State<RobotCalibration> {
  Session get _s => widget.session;

  /// Desde carro-0.9 el robot tiene recto, puede cambiar sus ruedas de lado y corregir dónde quedó el marcador.
  bool get _new => _s.values.containsKey(CarPins.straight);

  List<CalStep> get _steps => [
    for (final st in CalStep.values)
      if (st != CalStep.straight || _new) st,
  ];

  int _at = 0;
  bool _done = false;

  /// Lo que se le pidió al robot y todavía no terminó (el botón queda ocupado).
  bool _moving = false;

  /// Ya hizo la prueba de este paso: se puede responder qué pasó.
  bool _tried = false;

  /// La última acción del marcador: true = bajar, false = subir.
  bool? _penAction;

  /// Lo que cambió con la última respuesta, o lo que dijo el robot si no pudo.
  String? _note;
  bool _noteBad = false;

  /// Cuánto se corrige el recto (milésimos) y el eje (mm) en cada respuesta: se achica a la mitad cuando la
  /// respuesta cambia de lado, así se llega al valor justo en pocas pruebas.
  int _straightStep = 10, _lastStraight = 0;
  int _spinStep = 4, _lastSpin = 0;

  StreamSubscription<Msg>? _sub;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    _sub = _s.messages.listen(_onMessage);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timeout?.cancel();
    super.dispose();
  }

  CalStep get _step => _steps[_at];

  void _onMessage(Msg m) {
    if (!_moving || !mounted) return;
    if (m.kind == 'OK' && (m.value == 'LLEGO' || m.value == 'PARADO')) return _stopped();
    if (m.pin == CarPins.pen && _step == CalStep.pen) return _stopped();
    if (m.kind == 'ERR') {
      setState(() {
        _note = _sentence(m.value);
        _noteBad = true;
      });
      _stopped();
    }
  }

  static String _sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}.';

  void _stopped() {
    _timeout?.cancel();
    if (mounted) setState(() => _moving = false);
  }

  /// Le pide al robot la prueba del paso. El marcador avisa al instante (V28); lo demás, al llegar (OK:LLEGO).
  void _try(String line, {bool? pen}) {
    HapticFeedback.mediumImpact();
    setState(() {
      _moving = true;
      _tried = true;
      _penAction = pen;
      _note = null;
      _noteBad = false;
    });
    if (pen != null) {
      _s.send(CarPins.pen, pen ? 1 : 0);
    } else {
      _s.sendRaw(line);
    }
    _timeout?.cancel();
    _timeout = Timer(Duration(seconds: pen != null ? 6 : 20), _stopped); // por si no avisa
  }

  void _say(String note) => setState(() {
    _note = note;
    _noteBad = false;
    _tried = false;
  });

  void _next() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_at < _steps.length - 1) {
        _at++;
      } else {
        _done = true;
      }
      _tried = false;
      _note = null;
      _penAction = null;
    });
  }

  void _back() => setState(() {
    if (_done) {
      _done = false;
    } else if (_at > 0) {
      _at--;
    }
    _tried = false;
    _note = null;
    _penAction = null;
  });

  // ------------------------------------------------------------------ Los ajustes que se corrigen

  /// Invierte las ruedas [which] (0 = izquierda, 1 = derecha) en V27, dejando el lápiz y las pantallas como están.
  void _flipWheels(List<int> which) {
    final v = _s.values[CarPins.invert] ?? '';
    final bits = (v.length >= 3 ? v : '0001').split('');
    for (final i in which) {
      bits[i] = bits[i] == '1' ? '0' : '1';
    }
    _s.send(CarPins.invert, bits.join());
  }

  List<int> get _measures {
    final m = (_s.values[CarPins.measures] ?? '65,120,30,1000').split(',').map(int.tryParse).toList();
    return m.length == 4 && !m.contains(null) ? m.cast<int>() : [65, 120, 30, 1000];
  }

  void _sendMeasures(List<int> m) => _s.send(CarPins.measures, m.join(','));

  int get _straight => int.tryParse(_s.values[CarPins.straight] ?? '') ?? 0;

  /// Se fue hacia [left] (true = la izquierda): la rueda de ese lado avanza menos, le toca dar más pasos.
  void _fixStraight(bool left) {
    final dir = left ? 1 : -1;
    if (_lastStraight != 0 && dir != _lastStraight) _straightStep = (_straightStep / 2).ceil().clamp(3, 20);
    _lastStraight = dir;
    final v = (_straight + dir * _straightStep).clamp(-80, 80);
    _s.send(CarPins.straight, v);
    _say('Recto: ${_percent(v)}. Vuelve a ponerlo al inicio y prueba otra vez.');
  }

  /// Le faltó ([short]) o se pasó: con el eje más largo, el robot gira más para el mismo ángulo.
  void _fixSpin(bool short) {
    final dir = short ? 1 : -1;
    if (_lastSpin != 0 && dir != _lastSpin) _spinStep = (_spinStep / 2).ceil().clamp(1, 8);
    _lastSpin = dir;
    final m = _measures;
    m[1] = (m[1] + dir * _spinStep).clamp(40, 400);
    _sendMeasures(m);
    _say('Eje: ${m[1]} mm. Prueba otra vez.');
  }

  /// El marcador no alcanza (o se pasa): más (o menos) tiempo de motor, de a un 20 %.
  void _fixPenTime(bool more) {
    final m = _measures;
    m[3] = ((m[3] * (more ? 1.2 : 1 / 1.2)) / 50).round() * 50;
    m[3] = m[3].clamp(100, 5000);
    _sendMeasures(m);
    _say('El marcador ahora anda ${m[3]} ms. Súbelo y bájalo otra vez para ver.');
  }

  static String _percent(int pm) {
    final p = (pm / 10).toStringAsFixed(1).replaceAll('.', ',');
    return pm > 0 ? '+$p %' : '$p %';
  }

  // ------------------------------------------------------------------ Cada paso

  ({String eyebrow, String title, String detail, List<(String, VoidCallback)> actions, List<_Answer> answers})
  _content() {
    switch (_step) {
      case CalStep.forward:
        return (
          eyebrow: 'Dirección',
          title: '¿Avanza hacia adelante?',
          detail: 'Pon el robot en el piso con espacio adelante. Toca «Avanzar» y mira qué hace.',
          actions: [('Avanzar 10 cm', () => _try('MOVER:100'))],
          answers: [
            _Answer('Fue hacia adelante', _next, good: true),
            _Answer('Fue hacia atrás', () {
              _flipWheels([0, 1]);
              _say('Invertí las dos ruedas. Toca «Avanzar» otra vez para confirmar.');
            }),
            _Answer('Giró a la derecha', () {
              _flipWheels([1]);
              _say('La rueda derecha iba al revés: la invertí. Toca «Avanzar» otra vez.');
            }),
            _Answer('Giró a la izquierda', () {
              _flipWheels([0]);
              _say('La rueda izquierda iba al revés: la invertí. Toca «Avanzar» otra vez.');
            }),
            _Answer('No se movió', () {
              setState(() {
                _note =
                    'Revisa que los motores tengan corriente (5 V y al menos 1 A, no del USB) y los cables de las '
                    'placas ULN2003. Si zumban sin girar, les falta fuerza: pilas cargadas o una fuente mejor.';
                _noteBad = true;
                _tried = false;
              });
            }),
          ],
        );
      case CalStep.turn:
        return (
          eyebrow: 'Giros',
          title: '¿Gira hacia el lado pedido?',
          detail: 'Toca «Girar a la izquierda»: tiene que dar un cuarto de vuelta hacia su izquierda (mirando desde atrás del robot).',
          actions: [('Girar a la izquierda', () => _try('GIRAR:90'))],
          answers: [
            _Answer('Giró a la izquierda', _next, good: true),
            _Answer('Giró a la derecha', () {
              if (_new) {
                _s.sendRaw('MOTORES:CAMBIAR');
                _say(
                  'Las ruedas estaban conectadas al revés (la izquierda en la derecha): las cambié. Toca «Girar» otra vez.',
                );
              } else {
                setState(() {
                  _note =
                      'Las ruedas están conectadas al revés. Actualiza el robot a carro-0.9 y se arregla desde aquí, '
                      'o cambia de lugar los cables de las dos placas ULN2003.';
                  _noteBad = true;
                  _tried = false;
                });
              }
            }),
          ],
        );
      case CalStep.straight:
        return (
          eyebrow: 'Recto · ${_percent(_straight)}',
          title: '¿Va derecho?',
          detail: 'Ponlo mirando a lo largo de una línea del piso (o una regla) y toca «Avanzar 40 cm». ¿Se fue hacia un lado?',
          actions: [('Avanzar 40 cm', () => _try('MOVER:400'))],
          answers: [
            _Answer('Fue derecho', _next, good: true),
            _Answer('Se fue a la izquierda', () => _fixStraight(true)),
            _Answer('Se fue a la derecha', () => _fixStraight(false)),
          ],
        );
      case CalStep.spin:
        return (
          eyebrow: 'Eje · ${_measures[1]} mm',
          title: '¿Da la vuelta justa?',
          detail:
              'Ponlo alineado con una línea del piso y toca «Dar una vuelta». Tiene que quedar mirando igual que al '
              'empezar. Esto hace que las letras salgan bien.',
          actions: [('Dar una vuelta', () => _try('GIRAR:360'))],
          answers: [
            _Answer('Quedó igual', _next, good: true),
            _Answer('Le faltó', () => _fixSpin(true)),
            _Answer('Se pasó', () => _fixSpin(false)),
          ],
        );
      case CalStep.pen:
        final down = _penAction == true;
        return (
          eyebrow: 'Marcador · ${_measures[3]} ms',
          title: down
              ? '¿La punta toca el papel?'
              : (_penAction == false ? '¿Quedó arriba, sin tocar?' : '¿Baja y sube bien?'),
          detail: 'Pon una hoja debajo del robot. Toca «Bajar» y mira la punta; después «Subir».',
          actions: [('Bajar', () => _try('', pen: true)), ('Subir', () => _try('', pen: false))],
          answers: _penAction == null
              ? const []
              : down
              ? [
                  _Answer('Toca el papel', () => _say('Bien. Ahora toca «Subir».'), good: true),
                  _Answer('No llega al papel', () => _fixPenTime(true)),
                  _Answer('Aplasta la punta', () => _fixPenTime(false)),
                  if (_new)
                    _Answer('Ya estaba abajo', () {
                      _s.sendRaw('LAPIZ:ES:ABAJO');
                      _say('Listo: ahora el robot sabe que estaba abajo. Toca «Subir».');
                    }),
                ]
              : [
                  _Answer('Quedó arriba', _next, good: true),
                  _Answer('No subió lo suficiente', () => _fixPenTime(true)),
                  if (_new)
                    _Answer('Ya estaba arriba', () {
                      _s.sendRaw('LAPIZ:ES:ARRIBA');
                      _say('Listo: ahora el robot sabe que estaba arriba. Toca «Bajar».');
                    }),
                ],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _s,
      builder: (context, _) {
        final c = context.c;
        final on = _s.connected;
        if (_done) return _finished(c);
        final x = _content();
        // Acostado (el panel del robot) no entra todo en una columna: lo que hace el robot a la izquierda y qué hizo
        // a la derecha, a la vista sin bajar.
        final wide = MediaQuery.sizeOf(context).width > 600;
        final progress = Row(
          children: [
            for (var i = 0; i < _steps.length; i++) ...[
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  height: 3,
                  decoration: BoxDecoration(color: i <= _at ? c.text : c.line2, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              if (i < _steps.length - 1) const SizedBox(width: 6),
            ],
          ],
        );
        final doIt = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: SheetHeader(
                eyebrow: 'Paso ${_at + 1} de ${_steps.length} · ${x.eyebrow}',
                title: x.title,
                detail: x.detail,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                for (final (i, (label, onTap)) in x.actions.indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: PillButton(
                      label,
                      icon: Ic.play,
                      kind: i == 0 || !_tried ? PillKind.primary : PillKind.secondary,
                      state: _moving ? PillState.busy : PillState.idle,
                      expand: true,
                      onTap: on && !_moving ? onTap : null,
                    ),
                  ),
                ],
              ],
            ),
            if (!on)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Conecta el robot para calibrarlo.',
                  style: T.small.copyWith(color: c.text2),
                  textAlign: TextAlign.center,
                ),
              ),
            if (_note != null) ...[
              const SizedBox(height: 12),
              Text(_note!, style: T.small.copyWith(color: _noteBad ? c.amber : c.green)),
            ],
          ],
        );
        final answers = _tried && x.answers.isNotEmpty
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Eyebrow('¿Qué hizo?')),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final a in x.answers)
                        PillButton(
                          a.label,
                          small: true,
                          kind: a.good ? PillKind.primary : PillKind.secondary,
                          icon: a.good ? Ic.check : null,
                          onTap: _moving ? null : a.onTap,
                        ),
                    ],
                  ),
                ],
              )
            : null;
        final nav = Row(
          children: [
            if (_at > 0) PillButton('Atrás', small: true, kind: PillKind.ghost, onTap: _moving ? null : _back),
            const Spacer(),
            PillButton(
              _at == _steps.length - 1 ? 'Terminar' : 'Saltar este paso',
              small: true,
              kind: PillKind.ghost,
              onTap: _moving ? null : _next,
            ),
          ],
        );
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: progress),
              const SizedBox(height: 14),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: doIt),
                    const SizedBox(width: 24),
                    Expanded(
                      flex: 4,
                      child:
                          answers ??
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Cuando el robot termine, aquí dices qué hizo y la app corrige su ajuste.',
                              style: T.small.copyWith(color: c.text3),
                            ),
                          ),
                    ),
                  ],
                )
              else ...[
                doIt,
                if (answers != null) ...[const SizedBox(height: 16), answers],
              ],
              const SizedBox(height: 18),
              nav,
            ],
          ),
        );
      },
    );
  }

  Widget _finished(Palette c) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(
          eyebrow: 'Calibrado',
          title: 'Listo',
          detail:
              'Los ajustes quedaron guardados en el robot. Si cambian una rueda, el marcador o el piso, vuelvan a '
              'calibrar.${_new ? ' Recto ${_percent(_straight)}.' : ''} Eje ${_measures[1]} mm, marcador ${_measures[3]} ms.',
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            PillButton('Atrás', small: true, kind: PillKind.ghost, onTap: _back),
            const Spacer(),
            PillButton('Cerrar', small: true, onTap: () => Navigator.pop(context)),
          ],
        ),
      ],
    ),
  );
}
