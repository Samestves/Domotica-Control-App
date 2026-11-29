import 'package:control_domotica/core/demo_link.dart';
import 'package:control_domotica/models/device.dart';
import 'package:control_domotica/models/pins.dart';
import 'package:control_domotica/state/app_state.dart';
import 'package:control_domotica/voice/robot_voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Lo que se manda al robot por una frase.
  List<String> lines(String phrase) {
    final r = parseRobotCommand(phrase);
    expect(r.problem, isNull, reason: phrase);
    return r.command!.steps.map((s) => s.line).toList();
  }

  group('Lo que pidió el grupo: adelante, atrás, derecha e izquierda', () {
    test('cada una es un paso medido que termina solo', () {
      expect(lines('rueda hacia adelante'), ['MOVER:100'], reason: '10 cm si no se dice cuánto');
      expect(lines('rueda hacia atrás'), ['MOVER:-100']);
      expect(lines('gira a la derecha'), ['GIRAR:-90'], reason: 'a la derecha es negativo (la placa gira + a la izquierda)');
      expect(lines('gira hacia la izquierda'), ['GIRAR:90']);
    });

    test('con otras palabras', () {
      for (final f in ['adelante', 'avanza', 'sigue derecho', 've para adelante', 'Robot, avanza']) {
        expect(lines(f), ['MOVER:100'], reason: f);
      }
      for (final f in ['atrás', 'retrocede', 'reversa', 'regresa']) {
        expect(lines(f), ['MOVER:-100'], reason: f);
      }
      expect(lines('dobla a la derecha'), ['GIRAR:-90']);
      expect(lines('voltea a la izquierda'), ['GIRAR:90']);
    });

    test('«derecho» es seguir recto, «derecha» es girar', () {
      expect(lines('sigue derecho'), ['MOVER:100']);
      expect(lines('a la derecha'), ['GIRAR:-90']);
    });
  });

  group('Cuánto', () {
    test('distancias en centímetros (o metros), en cifras o en palabras', () {
      expect(lines('avanza 20 centímetros'), ['MOVER:200']);
      expect(lines('adelante 20'), ['MOVER:200'], reason: 'sin unidad: centímetros');
      expect(lines('avanza diez centímetros'), ['MOVER:100']);
      expect(lines('retrocede 5 cm'), ['MOVER:-50']);
      expect(lines('avanza un metro'), ['MOVER:1000']);
      expect(lines('avanza medio metro'), ['MOVER:500']);
      expect(lines('adelante un poco'), ['MOVER:50']);
      expect(parseRobotCommand('avanza 3 metros').command, isNull, reason: 'hasta un metro por vez');
    });

    test('giros en grados', () {
      expect(lines('gira 45 grados a la izquierda'), ['GIRAR:45']);
      expect(lines('gira a la derecha noventa grados'), ['GIRAR:-90']);
      expect(lines('gira un poco a la derecha'), ['GIRAR:-30'], reason: '«un» de «un poco» no es un grado');
      expect(lines('da media vuelta'), ['GIRAR:180']);
      expect(lines('da la vuelta'), ['GIRAR:180']);
      expect(lines('da una vuelta completa'), ['GIRAR:360']);
    });
  });

  group('Parar, el lápiz y escribir', () {
    test('parar: varias formas, y va sola', () {
      for (final f in ['para', 'alto', 'detente', 'frena', 'stop', 'quieto', 'para ya']) {
        expect(lines(f), ['PARAR'], reason: f);
      }
      expect(lines('para adelante'), ['MOVER:100'], reason: '«para adelante» es avanzar');
      expect(lines('adelante y para'), ['PARAR'], reason: 'si en la frase hay un «para», solo se para');
    });

    test('el lápiz', () {
      expect(lines('baja el lápiz'), ['V28:1']);
      expect(lines('sube el marcador'), ['V28:0']);
      expect(lines('lápiz abajo'), ['V28:1']);
    });

    test('escribir: lo que sigue a «escribe», como lo dibuja el robot', () {
      expect(lines('escribe hola'), ['ESCRIBIR:HOLA']);
      expect(lines('Escribe niño'), ['ESCRIBIR:NIÑO'], reason: 'con su Ñ');
      expect(lines('escribe hola mundo'), ['ESCRIBIR:HOLA MUNDO'], reason: 'el «y» o los espacios no parten el texto');
      expect(parseRobotCommand('escribe').command, isNull);
    });
  });

  test('varias en una frase: una después de la otra', () {
    expect(lines('adelante 20 y gira a la derecha'), ['MOVER:200', 'GIRAR:-90']);
    expect(lines('baja el lápiz, avanza 10, gira a la izquierda y avanza 10'), ['V28:1', 'MOVER:100', 'GIRAR:90', 'MOVER:100']);
    expect(parseRobotCommand('adelante 20 y gira a la derecha').command!.done, 'Avanzo 20 centímetros y giro a la derecha');
  });

  test('lo que no entiende no manda nada y explica qué sí entiende', () {
    for (final f in ['baila', 'gira', 'adelante y baila']) {
      final r = parseRobotCommand(f);
      expect(r.command, isNull, reason: f);
      expect(r.problem, contains('Puedo avanzar, retroceder, girar'), reason: f);
    }
    expect(parseRobotCommand('').problem, 'No escuché nada.');
  });

  group('Con el robot (el de la demo, igual que carro-0.8)', () {
    Future<Session> robot() async {
      final s = Session(SavedDevice(id: 'r', name: 'Robot', profile: Profile.carro, transport: Transport.demo),
          linkFor: (_) => DemoLink('carro', letterTime: const Duration(milliseconds: 100)));
      await s.connect();
      for (var i = 0; i < 40 && !(s.connected && s.values.containsKey(CarPins.paper)); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(s.connected, isTrue);
      addTearDown(() async {
        await s.disconnect();
        s.dispose();
      });
      return s;
    }

    test('«adelante 6» avanza 6 cm, y «gira a la izquierda» espera a que termine el paso anterior', () async {
      final s = await robot();
      s.sendRaw('CERO');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final order = parseRobotCommand('adelante 6 y gira a la izquierda').command!;
      expect(await order.run(s), isNull, reason: 'el robot confirmó cada paso');
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(s.values[CarPins.pose], '60,0,90', reason: 'avanzó 60 mm y después giró 90°');
    });

    test('si el robot no puede (se saldría de la hoja), la voz dice por qué', () async {
      final s = await robot();
      s.sendRaw('CERO');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final problem = await parseRobotCommand('retrocede 10').command!.run(s);
      expect(problem, 'Ese movimiento saca al robot de la hoja');
    });

    test('un robot con carro-0.7 no tiene pasos medidos: se pide actualizarlo', () async {
      final s = Session(SavedDevice(id: 'v', name: 'Robot', profile: Profile.carro, transport: Transport.ble, firmware: 'carro-0.7'),
          linkFor: (_) => DemoLink('carro'));
      await s.connect();
      for (var i = 0; i < 40 && !s.connected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(await parseRobotCommand('adelante').command!.run(s), 'Para moverlo con la voz, actualiza el robot a carro-0.8.');
      expect(await parseRobotCommand('para').command!.run(s), isNull, reason: 'parar sí funciona');
      await s.disconnect();
      s.dispose();
    });
  });
}
