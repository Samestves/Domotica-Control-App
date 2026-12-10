import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';

enum TraceMode {
  /// Buscando: un trazo que da vueltas en un lazo infinito, como el marcador del robot.
  search,

  /// Conectando: el mismo lazo, más rápido.
  connect,

  /// Listo: el lazo se va y se dibuja un visto.
  done,

  /// No encontró o falló: el lazo queda quieto y tenue.
  rest,
}

/// La animación de «Agregar dispositivo»: un trazo de marcador que dibuja un lazo infinito y termina en un visto.
/// Sale del robot que escribe: la app dibuja con la misma línea que él.
class SearchTrace extends StatefulWidget {
  final TraceMode mode;
  final double size;
  const SearchTrace({super.key, required this.mode, this.size = 220});

  @override
  State<SearchTrace> createState() => _SearchTraceState();
}

class _SearchTraceState extends State<SearchTrace> with TickerProviderStateMixin {
  late final _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  late final _check = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  double _phase = 0, _last = 0;

  @override
  void initState() {
    super.initState();
    _loop.addListener(_advance);
    _apply();
  }

  @override
  void didUpdateWidget(SearchTrace old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode) _apply();
  }

  /// La cabeza del trazo avanza con el tiempo; al conectar, el doble de rápido (sin saltos al cambiar).
  void _advance() {
    final v = _loop.value;
    var d = v - _last;
    if (d < 0) d += 1;
    _last = v;
    _phase = (_phase + d * (widget.mode == TraceMode.connect ? 2.2 : 1)) % 1;
  }

  void _apply() {
    switch (widget.mode) {
      case TraceMode.search || TraceMode.connect:
        _check.reset();
        if (!_loop.isAnimating) _loop.repeat();
      case TraceMode.done:
        _loop.stop();
        _check.forward(from: 0);
      case TraceMode.rest:
        _loop.stop();
        _check.reset();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _check.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: Listenable.merge([_loop, _check]),
        builder: (context, _) => CustomPaint(
          painter: _TracePainter(
            phase: _phase,
            check: Curves.easeOutCubic.transform(_check.value),
            ink: c.text,
            faint: c.line2,
            resting: widget.mode == TraceMode.rest,
          ),
        ),
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  final double phase, check;
  final Color ink, faint;
  final bool resting;
  _TracePainter({required this.phase, required this.check, required this.ink, required this.faint, required this.resting});

  /// Lazo infinito (lemniscata de Bernoulli) de ancho [w], centrado en [o].
  static Offset _at(double t, Offset o, double w) {
    final a = 2 * pi * t;
    final d = 1 + sin(a) * sin(a);
    return o + Offset(w / 2 * cos(a) / d, w / 2 * sin(a) * cos(a) / d);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    final w = size.width * .9;
    final fade = 1 - check; // al dibujarse el visto, el lazo se va

    // El camino completo, tenue: como la marca que deja el marcador en la hoja.
    final full = Path();
    for (var i = 0; i <= 160; i++) {
      final p = _at(i / 160, o, w);
      i == 0 ? full.moveTo(p.dx, p.dy) : full.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(full, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = faint.withValues(alpha: faint.a * fade));

    if (!resting && fade > 0) {
      // La cola del trazo: más gruesa y oscura cerca de la punta.
      const steps = 70, tail = .42;
      for (var i = 0; i < steps; i++) {
        final k = i / steps;
        final a = _at(phase - tail * (1 - k), o, w);
        final b = _at(phase - tail * (1 - (i + 1) / steps), o, w);
        canvas.drawLine(a, b, Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1 + 3.5 * k
          ..color = ink.withValues(alpha: k * k * fade));
      }
      canvas.drawCircle(_at(phase, o, w), 4.5, Paint()..color = ink.withValues(alpha: fade));
    }

    if (check > 0) {
      // El visto, dibujado de un trazo como lo haría el robot.
      final s = size.width * .34;
      final p1 = o + Offset(-s * .5, 0), p2 = o + Offset(-s * .14, s * .36), p3 = o + Offset(s * .56, -s * .42);
      final first = (p2 - p1).distance, total = first + (p3 - p2).distance;
      final drawn = total * check;
      final path = Path()..moveTo(p1.dx, p1.dy);
      if (drawn <= first) {
        final q = Offset.lerp(p1, p2, drawn / first)!;
        path.lineTo(q.dx, q.dy);
      } else {
        final q = Offset.lerp(p2, p3, (drawn - first) / (total - first))!;
        path
          ..lineTo(p2.dx, p2.dy)
          ..lineTo(q.dx, q.dy);
      }
      canvas.drawPath(path, Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 5
        ..color = ink);
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.phase != phase || old.check != check || old.ink != ink || old.resting != resting || old.faint != faint;
}
