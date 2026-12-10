import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../models/device.dart';
import 'ble_link.dart';
import 'wifi_net.dart';

/// Algo que el Bluetooth vio cerca: su identificador, su nombre, su señal y si es una de nuestras placas.
class Sighting {
  final String id, name;
  final int rssi;
  final bool ours;
  const Sighting(this.id, this.name, {required this.rssi, required this.ours});
}

/// Qué arreglo se le puede ofrecer a la persona cuando no se pudo buscar.
enum RadarFix { none, location, appSettings }

/// Por qué no se pudo buscar, con un mensaje listo para mostrar.
class RadarProblem implements Exception {
  final String message;
  final RadarFix fix;
  const RadarProblem(this.message, {this.fix = RadarFix.none});

  @override
  String toString() => message;
}

/// Los dos «ojos» del teléfono para encontrar placas: el Bluetooth y el Wi-Fi. Las pruebas usan uno falso.
abstract class Radar {
  /// Busca por Bluetooth durante [time]. Cada vez que ve algo, avisa con todo lo visto hasta ahora.
  Stream<List<Sighting>> bluetooth(Duration time);

  /// Las redes Wi-Fi cercanas. Si [ask] es false y falta el permiso, no lo pide y devuelve null (no miró):
  /// al abrir la pantalla basta una ventana de Android (la del Bluetooth), no dos.
  Future<List<WifiNetwork>?> wifi({bool ask = false});
}

/// El Bluetooth y el Wi-Fi de verdad del teléfono.
class PhoneRadar implements Radar {
  @override
  Stream<List<Sighting>> bluetooth(Duration time) {
    StreamSubscription? results;
    late final StreamController<List<Sighting>> out;
    out = StreamController(
      onListen: () async {
        try {
          if (await FlutterBluePlus.isSupported == false) throw const RadarProblem('Este teléfono no tiene Bluetooth.');
          if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
            try {
              await FlutterBluePlus.turnOn();
            } catch (_) {
              throw const RadarProblem('Activa el Bluetooth del teléfono para buscar la placa.');
            }
          }
          results = FlutterBluePlus.onScanResults.listen((r) {
            if (!out.isClosed) out.add([for (final x in r) if (_name(x).isNotEmpty) _sighting(x)]);
          });
          await FlutterBluePlus.startScan(timeout: time);
          await FlutterBluePlus.isScanning.where((on) => !on).first;
        } catch (e) {
          if (!out.isClosed) out.addError(e is RadarProblem ? e : _problem(e));
        }
        await results?.cancel();
        if (!out.isClosed) await out.close();
      },
      onCancel: () async {
        await results?.cancel();
        await FlutterBluePlus.stopScan();
      },
    );
    return out.stream;
  }

  static String _name(ScanResult r) => r.advertisementData.advName.isNotEmpty ? r.advertisementData.advName : r.device.platformName;

  /// Es nuestra si anuncia el servicio de mensajes del programa del ESP32, o si se llama como nuestras placas.
  static Sighting _sighting(ScanResult r) {
    final nus = r.advertisementData.serviceUuids.any((u) => u.str128.toLowerCase() == BleUuids.nus);
    return Sighting(r.device.remoteId.str, _name(r), rssi: r.rssi, ours: nus || WifiNet.isBoardSsid(_name(r)));
  }

  static RadarProblem _problem(Object e) {
    final why = e.toString().toLowerCase();
    if (why.contains('location')) {
      // Android 11 o más viejo: sin la ubicación encendida no deja buscar por Bluetooth.
      return const RadarProblem('Activa la ubicación del teléfono: Android la pide para buscar por Bluetooth.', fix: RadarFix.location);
    }
    if (why.contains('permission')) {
      return const RadarProblem('Falta el permiso de «Dispositivos cercanos». Dalo en los ajustes de la app.', fix: RadarFix.appSettings);
    }
    return const RadarProblem('No se pudo buscar. Activa el Bluetooth y acepta los permisos.');
  }

  @override
  Future<List<WifiNetwork>?> wifi({bool ask = false}) async {
    if (!ask && !await WifiNet.hasPermission()) return null;
    return WifiNet.scan();
  }
}

/// Una placa con nuestro programa que el teléfono encontró: por Bluetooth, por su red Wi-Fi o por las dos.
@immutable
class FoundBoard {
  /// Como se anuncia: «Casa Domotica», «Carrito 4x4».
  final String name;

  /// Identificador Bluetooth y señal, si se vio por Bluetooth.
  final String? bleId;
  final int? rssi;

  /// Su red Wi-Fi propia, si se vio.
  final WifiNetwork? network;

  const FoundBoard(this.name, {this.bleId, this.rssi, this.network});

  /// La casa o el robot, por su nombre: el programa del robot se anuncia como «Carrito 4x4».
  Profile get profile => name.toLowerCase().contains('carrito') ? Profile.carro : Profile.casa;

  bool get viaBle => bleId != null;
  bool get viaWifi => network != null;

  /// Si no se elige otra cosa, se conecta por Bluetooth: así el teléfono no deja su Wi-Fi ni su internet
  /// (que la voz necesita).
  Transport get bestWay => viaBle ? Transport.ble : Transport.wifi;

  /// De 1 a 3 rayitas: la mejor señal de las dos.
  int get bars {
    final ble = rssi == null ? 0 : (rssi! > -60 ? 3 : (rssi! > -75 ? 2 : 1));
    return ble > (network?.bars ?? 0) ? ble : network!.bars;
  }

  FoundBoard withNetwork(WifiNetwork n) => FoundBoard(name, bleId: bleId, rssi: rssi, network: n);

  /// La placa guardada que sale de conectarla por [via].
  SavedDevice toDevice({required Transport via, required String name}) => SavedDevice(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: name,
        profile: profile,
        transport: via,
        address: via == Transport.ble ? bleId! : WifiNet.boardIp,
        port: WifiNet.boardPort,
        ssid: via == Transport.wifi ? network!.ssid : null,
        wifiPass: via == Transport.wifi ? WifiNet.defaultPass(network!.ssid) : null,
      );

  /// Junta lo que vio el Bluetooth y lo que vio el Wi-Fi: una placa que se ve por los dos (mismo nombre) es una sola.
  static List<FoundBoard> merge(List<Sighting> ble, List<WifiNetwork> nets) {
    final boards = [for (final s in ble) if (s.ours) FoundBoard(s.name, bleId: s.id, rssi: s.rssi)];
    for (final n in nets.where((n) => n.isBoard)) {
      final i = boards.indexWhere((b) => b.network == null && b.name.toLowerCase() == n.ssid.toLowerCase());
      if (i >= 0) {
        boards[i] = boards[i].withNetwork(n);
      } else {
        boards.add(FoundBoard(n.ssid, network: n));
      }
    }
    boards.sort((a, b) => b.bars.compareTo(a.bars));
    return boards;
  }
}

/// Busca placas por Bluetooth y por Wi-Fi a la vez, apenas se abre «Agregar dispositivo».
class BoardFinder extends ChangeNotifier {
  final Radar radar;
  BoardFinder({Radar? radar}) : radar = radar ?? PhoneRadar();

  /// Cuánto dura cada búsqueda.
  static const searchTime = Duration(seconds: 12);

  List<FoundBoard> boards = const [];
  bool searching = false;

  /// Por qué no se pudo buscar por Bluetooth (si igual se encontró algo por Wi-Fi, se muestra lo encontrado).
  RadarProblem? problem;

  /// La última búsqueda miró también las redes Wi-Fi.
  bool lookedAtWifi = false;

  List<Sighting> _ble = const [];
  List<WifiNetwork> _nets = const [];
  StreamSubscription? _sub;
  Completer<void>? _bleDone;
  int _run = 0;
  bool _disposed = false;

  /// Busca de nuevo desde cero. [askWifi]: pedir el permiso del Wi-Fi si falta (cuando la persona lo eligió).
  Future<void> start({bool askWifi = false}) async {
    final run = ++_run;
    _cancel();
    _ble = const [];
    _nets = const [];
    boards = const [];
    problem = null;
    searching = true;
    lookedAtWifi = false;
    _notify();

    final wifi = radar.wifi(ask: askWifi).then((n) {
      if (run != _run) return;
      _nets = n ?? const [];
      lookedAtWifi = n != null;
      _update();
    }).catchError((Object e) {
      // Sin Wi-Fi no es grave: la placa se encuentra por Bluetooth. Solo se explica si la persona lo pidió.
      if (run == _run && askWifi) problem = RadarProblem(e.toString(), fix: RadarFix.appSettings);
    });
    final bleDone = _bleDone = Completer<void>();
    _sub = radar.bluetooth(searchTime).listen(
      (s) {
        if (run != _run) return;
        _ble = s;
        _update();
      },
      onError: (Object e) {
        if (run == _run) problem = e is RadarProblem ? e : RadarProblem(e.toString());
      },
      onDone: () {
        if (!bleDone.isCompleted) bleDone.complete();
      },
    );
    await Future.wait([bleDone.future, wifi]);
    if (run != _run) return;
    searching = false;
    _notify();
  }

  /// Deja de buscar (se eligió una placa o se cerró la pantalla).
  void stop() {
    _run++;
    _cancel();
    searching = false;
    _notify();
  }

  /// Suelta la búsqueda por Bluetooth en curso, sin esperarla: la nueva empieza enseguida.
  void _cancel() {
    _sub?.cancel();
    _sub = null;
    final done = _bleDone;
    if (done != null && !done.isCompleted) done.complete();
  }

  void _update() {
    boards = FoundBoard.merge(_ble, _nets);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _run++;
    _sub?.cancel();
    super.dispose();
  }
}
