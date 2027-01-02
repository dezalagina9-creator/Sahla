import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rive/rive.dart' hide LinearGradient;

import 'package:sahla/core/theme/app_theme.dart';

/// حالة المشهد: هادي / بيتحقق (الدراجة تسرّع) / نجاح (الدراجة تنطلق وتظهر علامة صح).
enum SceneMode { idle, working, success }

const String kRivePath = 'assets/animations/sahla_intro.riv';

/// المشهد المتحرك: لو ملف `sahla_intro.riv` موجود في assets بيشتغل بـ Rive، وإلا بيرسم مشهد
/// أيزومتري أخضر (متجر + بيت + دراجة توصيل) بالكود، شغّال فورًا من غير أي ملف خارجي.
class SahlaHeroScene extends StatefulWidget {
  const SahlaHeroScene({super.key, this.mode = SceneMode.idle});
  final SceneMode mode;

  @override
  State<SahlaHeroScene> createState() => _SahlaHeroSceneState();
}

class _SahlaHeroSceneState extends State<SahlaHeroScene> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 9))..repeat();
  late final Future<bool> _hasRive = _checkRive();
  StateMachineController? _sm;
  SMIInput<double>? _modeInput;

  Future<bool> _checkRive() async {
    try {
      final m = await AssetManifest.loadFromAssetBundle(rootBundle);
      return m.listAssets().contains(kRivePath);
    } catch (_) {
      return false;
    }
  }

  @override
  void didUpdateWidget(SahlaHeroScene old) {
    super.didUpdateWidget(old);
    _modeInput?.value = widget.mode.index.toDouble();
  }

  void _onRiveInit(Artboard a) {
    final sm = StateMachineController.fromArtboard(a, 'Main');
    if (sm == null) return;
    a.addController(sm);
    _sm = sm;
    _modeInput = sm.findInput<double>('mode');
    _modeInput?.value = widget.mode.index.toDouble();
  }

  @override
  void dispose() {
    _sm?.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _hasRive,
      builder: (BuildContext _, AsyncSnapshot<bool> snap) {
        if (snap.data == true) {
          return RiveAnimation.asset(kRivePath, fit: BoxFit.cover, onInit: _onRiveInit);
        }
        return RepaintBoundary(
          child: AnimatedBuilder(
            animation: _c,
            builder: (BuildContext _, Widget? __) => CustomPaint(
              painter: SahlaHeroScenePainter(t: _c.value, mode: widget.mode),
              size: Size.infinite,
            ),
          ),
        );
      },
    );
  }
}

/// رسّام المشهد الأيزومتري. كل الإحداثيات بتتحسب نسبةً لحجم اللوحة فيتجاوب مع أي شاشة.
class SahlaHeroScenePainter extends CustomPainter {
  SahlaHeroScenePainter({required this.t, required this.mode});
  final double t;
  final SceneMode mode;

  static const double _k = 0.866; // cos 30°

  // نقطة أيزومترية: a,b على الأرض، z ارتفاع.
  late Offset _o;
  late double _u;
  Offset _p(double a, double b, [double z = 0]) =>
      Offset(_o.dx + (a - b) * _k * _u, _o.dy + (a + b) * 0.5 * _u - z * _u);

  Path _poly(List<Offset> pts) => Path()..addPolygon(pts, true);

  void _box(Canvas c, double a, double b, double w, double d, double h, Color top, Color left, Color right,
      {double z0 = 0}) {
    final z1 = z0 + h;
    c.drawPath(_poly(<Offset>[_p(a, b + d, z0), _p(a + w, b + d, z0), _p(a + w, b + d, z1), _p(a, b + d, z1)]), Paint()..color = left);
    c.drawPath(_poly(<Offset>[_p(a + w, b, z0), _p(a + w, b + d, z0), _p(a + w, b + d, z1), _p(a + w, b, z1)]), Paint()..color = right);
    c.drawPath(_poly(<Offset>[_p(a, b, z1), _p(a + w, b, z1), _p(a + w, b + d, z1), _p(a, b + d, z1)]), Paint()..color = top);
  }

  void _tree(Canvas c, double a, double b, double s) {
    _box(c, a, b, .2 * s, .2 * s, .7 * s, const Color(0xFF7A5A3A), const Color(0xFF6A4C30), const Color(0xFF5B4127));
    final cp = _p(a + .1 * s, b + .1 * s, .7 * s);
    c.drawCircle(cp, .62 * s * _u, Paint()..color = const Color(0xFF2FB36B));
    c.drawCircle(cp.translate(-.18 * s * _u, -.2 * s * _u), .42 * s * _u, Paint()..color = const Color(0xFF45C67E));
  }

  @override
  void paint(Canvas canvas, Size size) {
    // خلفية سماء خضراء متدرجة
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF0E5B34), Color(0xFF1F9D55), Color(0xFF6FCF97)],
        ).createShader(Offset.zero & size),
    );

    _u = math.min(size.width / 12.5, size.height / 9.5);
    _o = Offset(size.width / 2, size.height * .20);

    // الأرض (لوح أيزومتري)
    const g = 10.0;
    canvas.drawPath(
      _poly(<Offset>[_p(0, 0), _p(g, 0), _p(g, g), _p(0, g)]),
      Paint()..color = const Color(0xFFBDE8CF),
    );
    // الشارع (b = 6..8) على طول a
    canvas.drawPath(
      _poly(<Offset>[_p(0, 6), _p(g, 6), _p(g, 8), _p(0, 8)]),
      Paint()..color = const Color(0xFF3B4A42),
    );
    final dash = Paint()
      ..color = Colors.white.withValues(alpha: .85)
      ..strokeWidth = math.max(1.5, _u * .06)
      ..strokeCap = StrokeCap.round;
    for (var a = .4; a < g; a += 1.2) {
      canvas.drawLine(_p(a, 7), _p(a + .6, 7), dash);
    }

    // المتجر (يسار) — شريط مظلّة أصفر/أبيض ولافتة خضراء
    _box(canvas, 1, 1.2, 3.4, 3, 2.1, const Color(0xFFF2FBF6), const Color(0xFFE2F3EA), const Color(0xFFCFE8DA));
    for (var i = 0; i < 7; i++) {
      final a0 = 1 + i * (3.4 / 7);
      canvas.drawPath(
        _poly(<Offset>[_p(a0, 4.2, 1.5), _p(a0 + 3.4 / 7, 4.2, 1.5), _p(a0 + 3.4 / 7, 4.9, 1.3), _p(a0, 4.9, 1.3)]),
        Paint()..color = i.isEven ? SahlaColors.yellow : Colors.white,
      );
    }
    canvas.drawPath(
      _poly(<Offset>[_p(1.2, 4.21, 1.95), _p(4.2, 4.21, 1.95), _p(4.2, 4.21, 1.62), _p(1.2, 4.21, 1.62)]),
      Paint()..color = SahlaColors.greenDeep,
    );
    canvas.drawPath(
      _poly(<Offset>[_p(1.6, 4.2, 1.2), _p(2.5, 4.2, 1.2), _p(2.5, 4.2, 0), _p(1.6, 4.2, 0)]),
      Paint()..color = const Color(0xFF14231B),
    );
    canvas.drawPath(
      _poly(<Offset>[_p(2.9, 4.2, 1.15), _p(4.0, 4.2, 1.15), _p(4.0, 4.2, .5), _p(2.9, 4.2, .5)]),
      Paint()..color = const Color(0xFFA9E1C3),
    );

    // البيت (يمين) — سقف أخضر
    _box(canvas, 6.2, 1.4, 3, 2.6, 1.6, const Color(0xFFFFF6E0), const Color(0xFFF6E7BF), const Color(0xFFE9D69E));
    final r1 = _p(6.2, 4.0, 1.6), r2 = _p(9.2, 4.0, 1.6), r3 = _p(9.2, 4.0, 2.7), r4 = _p(6.2, 4.0, 2.7);
    canvas.drawPath(_poly(<Offset>[r1, r2, _p(9.2, 2.7, 2.7), _p(6.2, 2.7, 2.7)]), Paint()..color = SahlaColors.green);
    canvas.drawPath(_poly(<Offset>[r1, _p(6.2, 2.7, 2.7), r4]), Paint()..color = SahlaColors.greenDeep);
    canvas.drawPath(_poly(<Offset>[r2, _p(9.2, 2.7, 2.7), r3]), Paint()..color = const Color(0xFF17814A));
    canvas.drawPath(
      _poly(<Offset>[_p(7.3, 4.01, 1.1), _p(8.0, 4.01, 1.1), _p(8.0, 4.01, 0), _p(7.3, 4.01, 0)]),
      Paint()..color = const Color(0xFF8A5A2B),
    );

    _tree(canvas, .3, 5.2, 1.0);
    _tree(canvas, 9.3, 5.0, 1.1);
    _tree(canvas, 5.0, 9.0, 1.1);
    _tree(canvas, 1.0, 9.0, 1.0);

    // الدراجة: بتمشي من المتجر للبيت (a: 0.8 → 8.0) وترجع. وضع النجاح/التحقق بيسرّعها.
    final speed = switch (mode) { SceneMode.idle => 1.0, SceneMode.working => 2.4, SceneMode.success => 3.2 };
    final tt = (t * speed) % 1.0;
    final goingOut = tt < .5;
    final f = Curves.easeInOut.transform(goingOut ? tt * 2 : (tt - .5) * 2);
    final a = goingOut ? .8 + f * 7.2 : 8.0 - f * 7.2;
    _scooter(canvas, a, goingOut ? 6.55 : 7.45, goingOut);

    if (mode == SceneMode.success) {
      final c0 = Offset(size.width / 2, size.height * .5);
      final r = _u * .9;
      canvas.drawCircle(c0, r, Paint()..color = Colors.white);
      final ck = Path()
        ..moveTo(c0.dx - r * .42, c0.dy)
        ..lineTo(c0.dx - r * .1, c0.dy + r * .32)
        ..lineTo(c0.dx + r * .48, c0.dy - r * .3);
      canvas.drawPath(
        ck,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * .18
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = SahlaColors.green,
      );
    }
  }

  void _scooter(Canvas c, double a, double b, bool right) {
    final base = _p(a, b);
    final s = _u * .5;
    final dir = right ? 1.0 : -1.0;
    c.save();
    c.translate(base.dx, base.dy);
    c.scale(dir, 1);
    // ظل
    c.drawOval(Rect.fromCenter(center: Offset(0, s * .1), width: s * 3.2, height: s * .5),
        Paint()..color = Colors.black.withValues(alpha: .18));
    // العجلات
    final wheel = Paint()..color = const Color(0xFF14231B);
    final rim = Paint()..color = const Color(0xFFCFE8DA);
    for (final x in <double>[-s * 1.0, s * 1.0]) {
      c.drawCircle(Offset(x, -s * .35), s * .42, wheel);
      c.drawCircle(Offset(x, -s * .35), s * .18, rim);
    }
    // الجسم الأصفر
    final body = Path()
      ..moveTo(-s * 1.2, -s * .55)
      ..quadraticBezierTo(-s * .2, -s * 1.15, s * .9, -s * .75)
      ..lineTo(s * 1.15, -s * .35)
      ..lineTo(-s * 1.1, -s * .35)
      ..close();
    c.drawPath(body, Paint()..color = SahlaColors.yellow);
    // الصندوق الأسود بحرف «س»
    final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(-s * 1.5, -s * 1.75, s * 1.25, s * 1.05), Radius.circular(s * .12));
    c.drawRRect(box, Paint()..color = const Color(0xFF14231B));
    c.drawCircle(box.center, s * .26, Paint()..color = SahlaColors.green);
    // السواق
    c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(-s * .15, -s * 1.8, s * .55, s * .9), Radius.circular(s * .2)),
        Paint()..color = SahlaColors.greenDeep);
    c.drawCircle(Offset(s * .15, -s * 2.0), s * .27, Paint()..color = const Color(0xFFF3C9A0));
    c.drawArc(Rect.fromCircle(center: Offset(s * .15, -s * 2.0), radius: s * .3), math.pi, math.pi, true,
        Paint()..color = SahlaColors.yellow);
    c.restore();
  }

  @override
  bool shouldRepaint(SahlaHeroScenePainter old) => old.t != t || old.mode != mode;
}
