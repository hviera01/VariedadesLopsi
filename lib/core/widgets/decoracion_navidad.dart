import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Decoración navideña de temporada (1 de diciembre al 6 de enero). Fuera de
/// esas fechas [esTemporadaNavidad] da false y nada de esto se dibuja, así
/// que no hace falta acordarse de quitarla.
bool get esTemporadaNavidad {
  final hoy = DateTime.now();
  return hoy.month == 12 || (hoy.month == 1 && hoy.day <= 6);
}

class NevadaNavidad extends StatefulWidget {
  final int copos;
  final double opacidad;

  const NevadaNavidad({super.key, this.copos = 46, this.opacidad = 1});

  @override
  State<NevadaNavidad> createState() => _NevadaNavidadState();
}

class _NevadaNavidadState extends State<NevadaNavidad> with SingleTickerProviderStateMixin {
  late final AnimationController _controlador;
  late final List<_Copo> _copos;

  @override
  void initState() {
    super.initState();
    final azar = math.Random(12);
    _copos = List.generate(widget.copos, (_) {
      return _Copo(
        x: azar.nextDouble(),
        inicio: azar.nextDouble(),
        vueltas: 1 + azar.nextInt(3),
        radio: 1.2 + azar.nextDouble() * 2.4,
        opacidad: 0.45 + azar.nextDouble() * 0.5,
        vaiven: 6 + azar.nextDouble() * 18,
        fase: azar.nextDouble() * math.pi * 2,
      );
    });
    _controlador = AnimationController(vsync: this, duration: const Duration(seconds: 24))..repeat();
  }

  @override
  void dispose() {
    _controlador.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _NevadaPainter(_copos, _controlador, widget.opacidad),
        ),
      ),
    );
  }
}

class _Copo {
  final double x;
  final double inicio;
  final int vueltas;
  final double radio;
  final double opacidad;
  final double vaiven;
  final double fase;

  const _Copo({
    required this.x,
    required this.inicio,
    required this.vueltas,
    required this.radio,
    required this.opacidad,
    required this.vaiven,
    required this.fase,
  });
}

class _NevadaPainter extends CustomPainter {
  final List<_Copo> copos;
  final Animation<double> animacion;
  final double opacidad;

  _NevadaPainter(this.copos, this.animacion, this.opacidad) : super(repaint: animacion);

  @override
  void paint(Canvas canvas, Size size) {
    final t = animacion.value;
    final pincel = Paint();
    for (final c in copos) {
      final avance = (c.inicio + t * c.vueltas) % 1.0;
      final y = avance * (size.height + 20) - 10;
      final x = c.x * size.width + math.sin(avance * math.pi * 2 * c.vueltas + c.fase) * c.vaiven;
      pincel.color = Colors.white.withOpacity(c.opacidad * opacidad);
      canvas.drawCircle(Offset(x, y), c.radio, pincel);
    }
  }

  @override
  bool shouldRepaint(covariant _NevadaPainter oldDelegate) => false;
}

/// Gorrito de Santa para ponerle encima a un logo circular de lado [lado].
/// Va en un Stack con clipBehavior: Clip.none, envolviendo al logo.
class GorroNavidadSobreLogo extends StatelessWidget {
  final double lado;
  final Widget logo;

  const GorroNavidadSobreLogo({super.key, required this.lado, required this.logo});

  @override
  Widget build(BuildContext context) {
    if (!esTemporadaNavidad) return logo;
    final ancho = lado * 0.66;
    return SizedBox(
      width: lado,
      height: lado,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: logo),
          Positioned(
            top: -lado * 0.36,
            right: -lado * 0.16,
            child: IgnorePointer(
              child: Transform.rotate(
                angle: 0.38,
                child: CustomPaint(size: Size(ancho, ancho * 0.86), painter: _GorroPainter()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GorroPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final punta = Offset(w * 0.9, h * 0.14);

    final cuerpo = Path()
      ..moveTo(w * 0.1, h * 0.8)
      ..quadraticBezierTo(w * 0.2, h * 0.06, punta.dx, punta.dy)
      ..quadraticBezierTo(w * 0.86, h * 0.42, w * 0.92, h * 0.8)
      ..close();
    canvas.drawShadow(cuerpo, Colors.black, 3, false);
    canvas.drawPath(
      cuerpo,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEF4444), Color(0xFFB91C1C)],
        ).createShader(Offset.zero & size),
    );

    final piel = Paint()..color = Colors.white;
    final sombraPiel = Paint()..color = const Color(0xFFE5E7EB);
    final banda = RRect.fromRectAndRadius(Rect.fromLTWH(0, h * 0.68, w, h * 0.27), Radius.circular(h * 0.135));
    canvas.drawRRect(banda.shift(Offset(0, h * 0.03)), sombraPiel);
    canvas.drawRRect(banda, piel);

    canvas.drawCircle(punta.translate(0, h * 0.02), w * 0.12, sombraPiel);
    canvas.drawCircle(punta, w * 0.12, piel);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Tira de foquitos que cuelga del borde inferior de una barra. Parpadea
/// despacio (un cambio por segundo, no 60 cuadros por segundo) para no
/// gastar batería ni CPU en equipos viejos.
class GuirnaldaNavidad extends StatefulWidget {
  final List<Color> colores;
  final Color cable;
  final double alto;

  const GuirnaldaNavidad({
    super.key,
    this.colores = const [Color(0xFFEF4444), Color(0xFF22C55E), Color(0xFFFACC15), Color(0xFFF8FAFC)],
    this.cable = const Color(0xFF14532D),
    this.alto = 15,
  });

  @override
  State<GuirnaldaNavidad> createState() => _GuirnaldaNavidadState();
}

class _GuirnaldaNavidadState extends State<GuirnaldaNavidad> {
  Timer? _timer;
  final ValueNotifier<int> _fase = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 1100), (_) => _fase.value++);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          height: widget.alto,
          width: double.infinity,
          child: CustomPaint(painter: _GuirnaldaPainter(widget.colores, widget.cable, _fase)),
        ),
      ),
    );
  }
}

class _GuirnaldaPainter extends CustomPainter {
  final List<Color> colores;
  final Color cable;
  final ValueNotifier<int> fase;

  _GuirnaldaPainter(this.colores, this.cable, this.fase) : super(repaint: fase);

  @override
  void paint(Canvas canvas, Size size) {
    const tramo = 64.0;
    const focosPorTramo = 3;
    final caida = size.height * 0.32;
    final tramos = math.max(1, (size.width / tramo).ceil());
    final anchoTramo = size.width / tramos;

    final pincelCable = Paint()
      ..color = cable
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    final camino = Path()..moveTo(0, 1);
    for (var i = 0; i < tramos; i++) {
      final x0 = i * anchoTramo;
      camino.quadraticBezierTo(x0 + anchoTramo / 2, 1 + caida * 2, x0 + anchoTramo, 1);
    }
    canvas.drawPath(camino, pincelCable);

    final radio = size.height * 0.24;
    final brillo = Paint()..maskFilter = MaskFilter.blur(BlurStyle.normal, radio * 1.3);
    final foco = Paint();
    final casquillo = Paint()..color = const Color(0xFF6B7280);
    var n = 0;
    for (var i = 0; i < tramos; i++) {
      final x0 = i * anchoTramo;
      for (var k = 1; k <= focosPorTramo; k++) {
        final u = k / (focosPorTramo + 1);
        final x = x0 + u * anchoTramo;
        final yCable = 1 + caida * 2 * 2 * u * (1 - u);
        final color = colores[n % colores.length];
        final apagado = (n + fase.value) % 3 == 0;
        final centro = Offset(x, yCable + radio * 1.6);
        canvas.drawRect(Rect.fromCenter(center: Offset(x, yCable + radio * 0.45), width: radio * 0.9, height: radio * 0.8), casquillo);
        if (!apagado) {
          brillo.color = color.withOpacity(0.55);
          canvas.drawCircle(centro, radio * 1.7, brillo);
        }
        foco.color = apagado ? Color.lerp(color, Colors.black, 0.35)! : color;
        canvas.drawOval(Rect.fromCenter(center: centro, width: radio * 1.6, height: radio * 2.1), foco);
        n++;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GuirnaldaPainter oldDelegate) => oldDelegate.colores != colores || oldDelegate.cable != cable;
}
