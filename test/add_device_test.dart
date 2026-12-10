import 'package:control_domotica/core/board_finder.dart';
import 'package:control_domotica/core/link.dart';
import 'package:control_domotica/core/wifi_net.dart';
import 'package:control_domotica/main.dart';
import 'package:control_domotica/models/device.dart';
import 'package:control_domotica/state/app_state.dart';
import 'package:control_domotica/ui/add_device_screen.dart';
import 'package:control_domotica/ui/casa_panel.dart';
import 'package:control_domotica/voice/voice_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Lo que se encuentra', () {
    test('una placa que se ve por Bluetooth y por su Wi-Fi es una sola, y se conecta por Bluetooth', () {
      final boards = FoundBoard.merge(
        const [
          Sighting('AA', 'Carrito 4x4', rssi: -70, ours: true),
          Sighting('BB', 'Reloj de alguien', rssi: -40, ours: false),
        ],
        const [WifiNetwork('Carrito 4x4', level: -50), WifiNetwork('Colegio', level: -30)],
      );
      expect(boards, hasLength(1));
      final robot = boards.single;
      expect(robot.profile, Profile.carro);
      expect(robot.viaBle && robot.viaWifi, isTrue);
      expect(robot.bestWay, Transport.ble, reason: 'por Bluetooth el teléfono no deja su internet');
      expect(robot.bars, 3, reason: 'la mejor señal de las dos');

      final wifi = robot.toDevice(via: Transport.wifi, name: 'Auto Robot');
      expect(wifi.ssid, 'Carrito 4x4');
      expect(wifi.wifiPass, 'carrito4x4');
      expect(wifi.address, WifiNet.boardIp);
      expect(robot.toDevice(via: Transport.ble, name: 'Auto Robot').address, 'AA');
    });

    test('la casa vista solo por su red Wi-Fi se conecta por Wi-Fi', () {
      final casa = FoundBoard.merge(const [], const [WifiNetwork('Casa Domotica', level: -60)]).single;
      expect(casa.profile, Profile.casa);
      expect(casa.bestWay, Transport.wifi);
    });

    test('el nombre se repite con un número', () async {
      SharedPreferences.setMockInitialValues({});
      final app = AppState();
      await app.load();
      expect(app.freeName('Casa Domótica'), 'Casa Domótica');
      await app.add(SavedDevice(id: '1', name: 'Casa Domótica', profile: Profile.casa, transport: Transport.demo));
      expect(app.freeName('Casa Domótica'), 'Casa Domótica 2');
    });
  });

  group('La voz sin internet', () {
    test('prueba el español del teléfono, después los que se descargan y al final el idioma del teléfono', () {
      expect(VoiceController.spanishCandidates('es-VE', ['en-US', 'es-ES', 'es-US', 'es-VE']), ['es-VE', 'es-US', 'es-ES', null]);
      expect(VoiceController.spanishCandidates('es_US', ['es_US', 'es_ES']), ['es_US', 'es_ES', null], reason: 'con guion bajo también');
      expect(VoiceController.spanishCandidates('en-US', ['en-US', 'es-AR']), ['es-AR', null]);
      expect(VoiceController.spanishCandidates(null, []), [null]);
    });
  });

  group('Agregar dispositivo', () {
    Future<AppState> open(WidgetTester t, Radar radar, {DeviceLink Function()? link}) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(420, 900);
      addTearDown(t.view.reset);
      // El Wi-Fi de Android no existe en las pruebas: unirse y soltar la red contestan enseguida.
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('control_domotica/red'), (_) async => null);
      SharedPreferences.setMockInitialValues({});
      final app = AppState(linkFor: (_) => (link ?? _Board.new)());
      await app.load();
      await t.pumpWidget(ControlApp(state: app, home: AddDeviceScreen(radar: radar)));
      await t.pump();
      return app;
    }

    Future<void> wait(WidgetTester t, [int ms = 600]) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('busca sola, encuentra la casa, la conecta con un toque y abre su panel', (t) async {
      final radar = _Radar(found: const [
        Sighting('AA:BB', 'Casa Domotica', rssi: -55, ours: true),
        Sighting('XX', 'Audífonos', rssi: -40, ours: false),
      ]);
      final app = await open(t, radar);
      expect(find.text('Buscando…'), findsOneWidget, reason: 'empieza a buscar apenas se abre');
      expect(find.text('Probar la demo'), findsOneWidget);

      await wait(t);
      expect(find.text('La encontré'), findsOneWidget);
      expect(find.text('Casa Domótica'), findsOneWidget);
      expect(find.text('Bluetooth'), findsOneWidget);
      expect(find.text('Audífonos'), findsNothing, reason: 'lo que no es nuestra placa no se muestra');

      final before = app.devices.length;
      await t.tap(find.bySemanticsLabel('Conectar'));
      await wait(t);
      expect(find.text('¡Lista!'), findsOneWidget);
      final d = app.devices.last;
      expect(app.devices.length, before + 1);
      expect((d.name, d.profile, d.transport, d.address), ('Casa Domótica', Profile.casa, Transport.ble, 'AA:BB'));
      expect(app.session(d).connected, isTrue, reason: 'el panel recibe la conexión ya abierta');

      await wait(t, 1800);
      expect(find.byType(CasaPanel), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await app.session(d).disconnect();
      await wait(t, 1000);
    });

    testWidgets('el robot visto por los dos caminos se puede conectar por Wi-Fi', (t) async {
      final radar = _Radar(
        found: const [Sighting('CC', 'Carrito 4x4', rssi: -80, ours: true)],
        nets: const [WifiNetwork('Carrito 4x4', level: -50)],
      );
      final app = await open(t, radar);
      await wait(t);
      expect(find.text('Auto Robot'), findsOneWidget);
      expect(find.text('Bluetooth y Wi-Fi'), findsOneWidget);

      await t.tap(find.text('o conectar por Wi-Fi'));
      await wait(t);
      final d = app.devices.last;
      expect((d.profile, d.transport, d.ssid, d.address), (Profile.carro, Transport.wifi, 'Carrito 4x4', WifiNet.boardIp));
      await t.pumpWidget(const SizedBox());
      await app.session(d).disconnect();
      await wait(t, 2000);
    });

    testWidgets('si no encuentra nada, dice qué revisar y deja buscar otra vez (también por Wi-Fi)', (t) async {
      final radar = _Radar(found: const [Sighting('XX', 'Audífonos', rssi: -40, ours: false)]);
      await open(t, radar);
      await wait(t, 1600);
      expect(find.text('No encontré ninguna placa'), findsOneWidget);
      expect(find.text('Que esté encendida'), findsOneWidget);

      await t.tap(find.bySemanticsLabel('Buscar también por Wi-Fi'));
      await t.pump();
      expect(radar.searches, 2);
      expect(radar.askedWifi, isTrue, reason: 'el permiso del Wi-Fi se pide solo cuando la persona lo elige');
      expect(find.text('Buscando…'), findsOneWidget);
      await wait(t, 1600);
    });

    testWidgets('si la placa no contesta, no guarda nada y deja intentar otra vez', (t) async {
      final radar = _Radar(found: const [Sighting('AA', 'Casa Domotica', rssi: -55, ours: true)]);
      final app = await open(t, radar, link: _Dead.new);
      final before = app.devices.length;
      await wait(t);
      await t.tap(find.bySemanticsLabel('Conectar'));
      await wait(t);
      expect(find.text('No se pudo conectar'), findsOneWidget);
      expect(find.text('no responde'), findsOneWidget);
      expect(app.devices.length, before, reason: 'una placa que no contestó no queda guardada');
      expect(find.bySemanticsLabel('Intentar otra vez'), findsOneWidget);

      await t.tap(find.bySemanticsLabel('Volver a buscar'));
      await t.pump();
      expect(find.text('Buscando…'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await wait(t, 3000);
    });

    testWidgets('sin la placa a mano, la demo se agrega y abre', (t) async {
      final app = await open(t, _Radar(found: const []));
      await t.tap(find.text('Probar la demo'));
      await wait(t);
      await t.tap(find.text('La casa'));
      await wait(t);
      expect(app.devices.last.transport, Transport.demo);
      expect(app.devices.last.name, 'Casa (demo) 2', reason: 'la app ya trae una «Casa (demo)»');
      await wait(t, 1800);
      expect(find.byType(CasaPanel), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await app.session(app.devices.last).disconnect();
      await wait(t, 1000);
    });
  });
}

/// Un Bluetooth y un Wi-Fi falsos: ven [found] a los 200 ms y terminan de buscar al segundo.
class _Radar implements Radar {
  final List<Sighting> found;

  /// Redes Wi-Fi a la vista; null = la app no tiene el permiso del Wi-Fi.
  final List<WifiNetwork>? nets;
  int searches = 0;
  bool askedWifi = false;
  _Radar({required this.found, this.nets});

  @override
  Stream<List<Sighting>> bluetooth(Duration time) async* {
    searches++;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    yield found;
    await Future<void>.delayed(const Duration(milliseconds: 800));
  }

  @override
  Future<List<WifiNetwork>?> wifi({bool ask = false}) async {
    askedWifi |= ask;
    return ask ? (nets ?? const []) : nets;
  }
}

/// Una placa que contesta y no pide clave.
class _Board extends DeviceLink {
  @override
  Future<void> connect() async => setState(LinkState.connected);

  @override
  Future<void> disconnect() async => setState(LinkState.disconnected);

  @override
  Future<void> sendLine(String line) async {
    if (line == 'PING') emitLine('PONG');
    if (line.startsWith('AUTH')) emitLine('AUTH:OK');
  }
}

/// Una placa apagada.
class _Dead extends DeviceLink {
  @override
  Future<void> connect() async => setState(LinkState.error, 'no responde');

  @override
  Future<void> disconnect() async => setState(LinkState.disconnected);

  @override
  Future<void> sendLine(String line) async {}
}
