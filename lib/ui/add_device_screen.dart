import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/board_finder.dart';
import '../core/wifi_net.dart';
import '../main.dart';
import '../models/device.dart';
import '../state/pairing.dart';
import 'home_screen.dart';
import 'theme.dart';
import 'widgets/kit.dart';
import 'widgets/search_trace.dart';

/// Agregar una placa sin elegir nada: la pantalla busca sola por Bluetooth y Wi-Fi, muestra la casa o el robot
/// que encontró, lo conecta con un toque y abre su panel. El nombre, el panel y la forma de conectar salen solos.
///
/// Sin la placa a mano: «Probar la demo». Una placa en otra red Wi-Fi: «Escribir la dirección IP».
class AddDeviceScreen extends StatefulWidget {
  /// Las pruebas pasan un radar falso; si no, el Bluetooth y el Wi-Fi del teléfono.
  final Radar? radar;
  const AddDeviceScreen({super.key, this.radar});

  @override
  State<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends State<AddDeviceScreen> {
  late final _finder = BoardFinder(radar: widget.radar)..addListener(_refresh);
  Pairing? _pairing;

  /// Tiempo para ver el visto antes de abrir el panel.
  static const _celebrate = Duration(milliseconds: 1100);

  @override
  void initState() {
    super.initState();
    _finder.start();
  }

  @override
  void dispose() {
    _finder.dispose();
    _pairing?.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _connect(FoundBoard b, Transport via) {
    final app = AppScope.read(context);
    _pair(b.toDevice(via: via, name: app.freeName(b.profile.label)));
  }

  void _pair(SavedDevice d) {
    _finder.stop();
    _pairing?.dispose();
    final p = Pairing(AppScope.read(context), d)..addListener(_onPairing);
    setState(() => _pairing = p);
    p.start();
  }

  void _onPairing() {
    final p = _pairing;
    if (p == null || !mounted) return;
    setState(() {});
    if (p.step == PairStep.ready) {
      HapticFeedback.mediumImpact();
      Timer(_celebrate, () {
        if (mounted && _pairing == p) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => HomeScreen.panelFor(p.device)));
        }
      });
    }
  }

  void _searchAgain({bool askWifi = false}) {
    _pairing?.dispose();
    setState(() => _pairing = null);
    _finder.start(askWifi: askWifi);
  }

  Future<void> _demo() async {
    final profile = await showAppSheet<Profile>(context, (_) => const _DemoSheet());
    if (profile == null || !mounted) return;
    final name = AppScope.read(context).freeName('${profile == Profile.casa ? 'Casa' : 'Auto Robot'} (demo)');
    _pair(SavedDevice(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name, profile: profile, transport: Transport.demo));
  }

  Future<void> _manual() async {
    final d = await showAppSheet<SavedDevice>(context, (_) => const _ManualSheet());
    if (d == null || !mounted) return;
    d.name = AppScope.read(context).freeName(d.name);
    _pair(d);
  }

  // ---------- Lo que se muestra en cada momento ----------

  TraceMode get _mode => switch (_pairing?.step) {
        PairStep.connecting => TraceMode.connect,
        PairStep.ready => TraceMode.done,
        PairStep.failed => TraceMode.rest,
        null => _finder.searching || _finder.boards.isNotEmpty ? TraceMode.search : TraceMode.rest,
      };

  (String, String) get _heading {
    final p = _pairing;
    if (p != null) {
      final name = p.device.name;
      return switch (p.step) {
        PairStep.connecting => (
            'Conectando',
            switch (p.device.transport) {
              Transport.wifi when p.device.ssid != null =>
                'Android va a preguntar si te unes a la red «${p.device.ssid}». Toca «Conectar».',
              Transport.wifi => 'Con $name, por Wi-Fi.',
              Transport.ble => 'Con $name, por Bluetooth.',
              Transport.demo => 'Con $name, una placa simulada en el teléfono.',
            }
          ),
        PairStep.ready => ('¡Lista!', 'Abriendo $name…'),
        PairStep.failed => ('No se pudo conectar', p.problem ?? 'La placa no contestó.'),
      };
    }
    final f = _finder;
    final n = f.boards.length;
    if (n > 0) return n == 1 ? ('La encontré', 'Conéctala con un toque.') : ('Encontré $n placas', 'Toca «Conectar» en la que quieras usar.');
    if (f.searching) return ('Buscando…', 'Enciende la casa o el robot y déjalo cerca del teléfono.');
    if (f.problem != null) return ('No puedo buscar', f.problem!.message);
    return ('No encontré ninguna placa', 'Revisa esto y busca otra vez:');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final (title, detail) = _heading;
    final searching = _pairing == null;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: RoundButton(icon: Ic.back, tooltip: 'Volver', onTap: () => Navigator.maybePop(context)),
            ),
            const SizedBox(height: 28),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(position: Tween(begin: const Offset(0, .08), end: Offset.zero).animate(a), child: child),
              ),
              layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
              child: Column(
                key: ValueKey(title),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: T.display),
                  const SizedBox(height: 10),
                  Text(detail, style: T.body.copyWith(color: c.text2)),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => Center(child: SearchTrace(mode: _mode, size: (box.maxHeight * .8).clamp(120.0, 260.0))),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: searching ? _searchActions(c) : _pairActions(),
            ),
            if (searching && _finder.boards.isEmpty) ...[const SizedBox(height: 18), _Footer(onDemo: _demo, onManual: _manual)],
          ]),
        ),
      ),
    );
  }

  Widget _searchActions(Palette c) {
    final f = _finder;
    if (f.boards.isNotEmpty) {
      return Column(children: [
        for (final b in f.boards.take(3))
          Padding(
            key: ValueKey(b.bleId ?? b.name),
            padding: const EdgeInsets.only(top: 10),
            child: _Appear(child: _FoundCard(board: b, onConnect: (via) => _connect(b, via))),
          ),
      ]);
    }
    if (f.searching) return const SizedBox(width: double.infinity);
    final p = f.problem;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (p == null) const _Tips(),
      const SizedBox(height: 16),
      if (p?.fix == RadarFix.location || p?.fix == RadarFix.appSettings) ...[
        PillButton(
          p!.fix == RadarFix.location ? 'Activar ubicación' : 'Abrir los permisos',
          expand: true,
          kind: PillKind.secondary,
          onTap: p.fix == RadarFix.location ? WifiNet.openLocationSettings : WifiNet.openAppSettings,
        ),
        const SizedBox(height: 10),
      ],
      PillButton('Buscar otra vez', expand: true, icon: Ic.sync, onTap: _searchAgain),
      if (p == null && !f.lookedAtWifi) ...[
        const SizedBox(height: 10),
        PillButton('Buscar también por Wi-Fi', expand: true, kind: PillKind.secondary, icon: Ic.wifi,
            onTap: () => _searchAgain(askWifi: true)),
      ],
    ]);
  }

  Widget _pairActions() {
    final p = _pairing!;
    if (p.step != PairStep.failed) return const SizedBox(width: double.infinity, height: 46);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PillButton('Intentar otra vez', expand: true, icon: Ic.sync, onTap: p.start),
      const SizedBox(height: 10),
      PillButton('Volver a buscar', expand: true, kind: PillKind.secondary, onTap: _searchAgain),
    ]);
  }
}

/// Una placa encontrada: qué es, cómo se ve y el botón para conectarla.
class _FoundCard extends StatelessWidget {
  final FoundBoard board;
  final void Function(Transport via) onConnect;
  const _FoundCard({required this.board, required this.onConnect});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ways = [if (board.viaBle) 'Bluetooth', if (board.viaWifi) 'Wi-Fi'].join(' y ');
    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(shape: BoxShape.circle, color: c.surface2, border: Border.all(color: c.line2)),
            child: Icon(board.profile == Profile.casa ? Ic.house : Ic.car, size: 26, color: c.text),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(board.profile.label, style: T.heading),
              const SizedBox(height: 4),
              Row(children: [
                SignalBars(board.bars),
                const SizedBox(width: 8),
                Flexible(child: Text(ways, style: T.small.copyWith(color: c.text2))),
              ]),
            ]),
          ),
          const SizedBox(width: 10),
          PillButton('Conectar', small: true, onTap: () => onConnect(board.bestWay)),
        ]),
        if (board.viaBle && board.viaWifi)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _TextLink('o conectar por Wi-Fi', onTap: () => onConnect(Transport.wifi)),
            ),
          ),
      ]),
    );
  }
}

/// Qué revisar cuando no aparece ninguna placa.
class _Tips extends StatelessWidget {
  const _Tips();

  static const _all = [
    (Ic.lightOn, 'Que esté encendida', 'La lucecita del ESP32 prendida, con su cable o su batería.'),
    (Ic.distance, 'Que esté cerca', 'A uno o dos metros del teléfono.'),
    (Ic.board, 'Que tenga nuestro programa', 'Si es nueva, cárgalo desde el instalador web.'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(children: [
      for (final (icon, title, detail) in _all)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 22, color: c.text2),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: T.callout),
                const SizedBox(height: 2),
                Text(detail, style: T.small.copyWith(color: c.text2)),
              ]),
            ),
          ]),
        ),
    ]);
  }
}

/// Abajo, mientras busca: los caminos para quien no tiene la placa a mano o la tiene en otra red.
class _Footer extends StatelessWidget {
  final VoidCallback onDemo, onManual;
  const _Footer({required this.onDemo, required this.onManual});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(children: [
      Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('¿No tienes la placa a mano? ', style: T.small.copyWith(color: c.text2)),
        _TextLink('Probar la demo', onTap: onDemo),
      ]),
      const SizedBox(height: 10),
      _TextLink('Escribir la dirección IP', onTap: onManual, quiet: true),
    ]);
  }
}

class _TextLink extends StatelessWidget {
  final String text;
  final VoidCallback onTap;
  final bool quiet;
  const _TextLink(this.text, {required this.onTap, this.quiet = false});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Semantics(
      button: true,
      child: Tap(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Text(text, style: (quiet ? T.small : T.callout).copyWith(color: quiet ? c.text2 : c.text)),
        ),
      ),
    );
  }
}

/// Entra subiendo y apareciendo (una placa recién encontrada).
class _Appear extends StatelessWidget {
  final Widget child;
  const _Appear({required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        builder: (context, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 18 * (1 - v)), child: child)),
        child: child,
      );
}

/// De 1 a 3 rayitas de señal.
class SignalBars extends StatelessWidget {
  final int level;
  const SignalBars(this.level, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (var i = 1; i <= 3; i++)
        Container(
          margin: const EdgeInsets.only(left: 2),
          width: 3,
          height: 5.0 + i * 3,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(1.5), color: i <= level ? c.text : c.line2),
        ),
    ]);
  }
}

/// «Probar la demo»: la casa o el robot, simulados dentro del teléfono.
class _DemoSheet extends StatelessWidget {
  const _DemoSheet();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget option(Profile p, IconData icon, String title, String detail) => Expanded(
          child: Tap(
            onTap: () => Navigator.pop(context, p),
            child: Panel(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 28, color: c.text),
                const SizedBox(height: 14),
                Text(title, style: T.heading),
                const SizedBox(height: 4),
                Text(detail, style: T.small.copyWith(color: c.text2)),
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: SheetHeader(title: 'Probar la demo', detail: 'Una placa simulada dentro del teléfono: todo funciona igual, sin hardware.'),
        ),
        const SizedBox(height: 18),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            option(Profile.casa, Ic.house, 'La casa', 'Luces, puertas y alarma'),
            const SizedBox(width: 10),
            option(Profile.carro, Ic.car, 'El robot', 'Manejar y escribir'),
          ]),
        ),
      ]),
    );
  }
}

/// «Escribir la dirección IP»: una placa que se unió a otra red Wi-Fi (la de la casa o del colegio).
class _ManualSheet extends StatefulWidget {
  const _ManualSheet();

  @override
  State<_ManualSheet> createState() => _ManualSheetState();
}

class _ManualSheetState extends State<_ManualSheet> {
  final _ip = TextEditingController();
  final _port = TextEditingController(text: '${WifiNet.boardPort}');
  Profile _profile = Profile.casa;

  bool get _valid => RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(_ip.text.trim()) && int.tryParse(_port.text) != null;

  @override
  void dispose() {
    _ip.dispose();
    _port.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(
        context,
        SavedDevice(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          name: _profile.label,
          profile: _profile,
          transport: Transport.wifi,
          address: _ip.text.trim(),
          port: int.parse(_port.text),
        ),
      );

  Widget _field(String label, TextEditingController ctrl, String hint) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          SizedBox(width: 80, child: Text(label, style: T.body)),
          Expanded(
            child: TextField(
              controller: ctrl,
              textAlign: TextAlign.right,
              style: T.body.copyWith(color: context.c.text2),
              decoration: InputDecoration(hintText: hint),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: SheetHeader(
            title: 'Dirección IP',
            detail: 'Para una placa unida a otra red Wi-Fi. Su IP sale en el Monitor Serie; el teléfono debe estar en esa misma red.',
          ),
        ),
        const SizedBox(height: 18),
        Segmented<Profile>(
          value: _profile,
          items: const {Profile.casa: 'Casa', Profile.carro: 'Auto Robot'},
          icons: const {Profile.casa: Ic.house, Profile.carro: Ic.car},
          onChanged: (v) => setState(() => _profile = v),
        ),
        const SizedBox(height: 12),
        RowGroup(children: [_field('IP', _ip, '192.168.1.50'), _field('Puerto', _port, '3333')]),
        const SizedBox(height: 18),
        PillButton('Conectar', expand: true, onTap: _valid ? _done : null),
      ]),
    );
  }
}
