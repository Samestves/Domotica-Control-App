import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/link.dart';
import '../models/device.dart';
import 'app_state.dart';

enum PairStep { connecting, ready, failed }

/// Agrega una placa: la conecta y, si contesta, la guarda con su nombre y su panel. La conexión queda abierta,
/// así el panel abre ya conectado. Si no contesta, no se guarda nada.
class Pairing extends ChangeNotifier {
  final AppState app;
  final SavedDevice device;
  late final Session session = app.trialSession(device);

  PairStep step = PairStep.connecting;

  /// Por qué no se pudo (cuando [step] es [PairStep.failed]).
  String? problem;

  /// Si la placa no contesta en este tiempo, se da por fallado (el Bluetooth tarda hasta 10 s; el Wi-Fi espera
  /// además que la persona acepte la red en la ventana de Android).
  static const timeout = Duration(seconds: 30);
  Timer? _timer;
  bool _closed = false;

  Pairing(this.app, this.device);

  Future<void> start() async {
    step = PairStep.connecting;
    problem = null;
    _notify();
    session.removeListener(_check);
    session.addListener(_check);
    _timer?.cancel();
    _timer = Timer(timeout, () => _fail('La placa no contestó. ¿Está encendida y cerca?'));
    await session.connect();
    _check();
  }

  /// Contestó (aunque pida la clave: el panel la pide) o falló. Al primer fallo se avisa, sin los reintentos
  /// de siempre: aquí la persona decide si intenta otra vez.
  void _check() {
    if (_closed || step != PairStep.connecting) return;
    if (session.connected || session.needsClave) {
      _ready();
    } else if (session.state == LinkState.error) {
      _fail(session.error ?? 'No se pudo conectar.');
    }
  }

  Future<void> _ready() async {
    _timer?.cancel();
    step = PairStep.ready;
    session.removeListener(_check);
    await app.add(device, session: session);
    _notify();
  }

  Future<void> _fail(String why) async {
    if (step != PairStep.connecting) return;
    _timer?.cancel();
    step = PairStep.failed;
    problem = why;
    _notify();
    await session.disconnect();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  /// Se cerró la pantalla. Si la placa no quedó guardada, se suelta su conexión.
  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    session.removeListener(_check);
    if (step != PairStep.ready) {
      session.disconnect().whenComplete(session.dispose);
    }
    super.dispose();
  }
}
