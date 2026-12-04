import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'api.dart';

/// Stato di Jarvis mostrato dall'orbita: cambia colore e movimento.
enum StatoHud { inattivo, ascolto, pensiero, parla, errore }

const Map<StatoHud, Color> _coloriStato = {
  StatoHud.inattivo: Color(0xFF2AD4FF),
  StatoHud.ascolto: Color(0xFF3DFFA0),
  StatoHud.pensiero: Color(0xFFFFA43A),
  StatoHud.parla: Color(0xFF5ABEFF),
  StatoHud.errore: Color(0xFFFF4A5A),
};

const Map<StatoHud, String> etichetteStato = {
  StatoHud.inattivo: 'IN ATTESA',
  StatoHud.ascolto: 'ASCOLTO',
  StatoHud.pensiero: 'ELABORAZIONE',
  StatoHud.parla: 'RISPOSTA',
  StatoHud.errore: 'ERRORE',
};

/// L'orbita animata del film: anelli che ruotano, nucleo che pulsa, colore secondo lo stato.
class OrbitaHud extends StatefulWidget {
  const OrbitaHud({super.key, required this.stato, this.dimensione = 220});
  final StatoHud stato;
  final double dimensione;

  @override
  State<OrbitaHud> createState() => _OrbitaHudState();
}

class _OrbitaHudState extends State<OrbitaHud> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 1000))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colore = _coloriStato[widget.stato]!;
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: colore),
      duration: const Duration(milliseconds: 400),
      builder: (context, c, _) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.dimensione),
          painter: _OrbitaPainter(c ?? colore, _c.value * 1000, widget.stato),
        ),
      ),
    );
  }
}

class _OrbitaPainter extends CustomPainter {
  _OrbitaPainter(this.colore, this.t, this.stato);
  final Color colore;
  final double t; // secondi
  final StatoHud stato;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final m = Offset(w / 2, w / 2);
    final ritmo = stato == StatoHud.pensiero ? 3.0 : (stato == StatoHud.ascolto ? 1.6 : 1.0);
    final pulsa = stato == StatoHud.parla
        ? 1 + .12 * sin(t * 11)
        : (stato == StatoHud.ascolto ? 1 + .06 * sin(t * 4) : 1 + .03 * sin(t * 1.4));

    final raggio = w * .22 * pulsa;
    final nucleo = Paint()
      ..shader = RadialGradient(
        colors: [Colors.white.withOpacity(.95), colore.withOpacity(.9), colore.withOpacity(0)],
        stops: const [0, .3, 1],
      ).createShader(Rect.fromCircle(center: m, radius: raggio));
    canvas.drawCircle(m, raggio, nucleo);

    const anelli = [
      [.26, 1.0, 0.0, 4.6],
      [.33, -.7, 1.1, 3.6],
      [.40, .5, 2.2, 4.2],
      [.46, -.3, 3.3, 6.28],
    ];
    for (var i = 0; i < anelli.length; i++) {
      final a = anelli[i];
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * .006 + 1
        ..strokeCap = StrokeCap.round
        ..color = colore.withOpacity(.8 - i * .14);
      final inizio = t * a[1] * ritmo + a[2];
      canvas.drawArc(Rect.fromCircle(center: m, radius: w * a[0]), inizio, a[3], false, p);
    }

    final tacca = Paint()
      ..color = colore.withOpacity(.5)
      ..strokeWidth = 1.5;
    for (var k = 0; k < 72; k++) {
      final an = k / 72 * 2 * pi + t / 8;
      final r1 = w * .475;
      final r2 = w * (k % 6 == 0 ? .495 : .483);
      canvas.drawLine(m + Offset(cos(an), sin(an)) * r1, m + Offset(cos(an), sin(an)) * r2, tacca);
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitaPainter old) => true;
}

/// Disegna uno schema di collegamento elettronico (blocchi e fili) e sotto i passi da seguire.
class SchemaHud extends StatelessWidget {
  const SchemaHud({super.key, required this.schema});
  final Map<String, dynamic> schema;

  List<Map<String, dynamic>> _lista(String chiave) =>
      ((schema[chiave] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  @override
  Widget build(BuildContext context) {
    final blocchi = _lista('blocchi');
    final fili = _lista('collegamenti');
    final passi = ((schema['passi'] as List?) ?? const []).map((e) => '$e').toList();
    final righe = max(1, (blocchi.length / 2).ceil());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${schema['titolo'] ?? 'Schema'}'.toUpperCase(),
            style: const TextStyle(color: Color(0xFF2AD4FF), letterSpacing: 3, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          height: righe * 105.0,
          child: CustomPaint(painter: _SchemaPainter(blocchi, fili)),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < passi.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text('${i + 1}. ${passi[i]}'),
          ),
        const SizedBox(height: 8),
        Text('${schema['avvertenza'] ?? ''}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
      ],
    );
  }
}

class _SchemaPainter extends CustomPainter {
  _SchemaPainter(this.blocchi, this.fili);
  final List<Map<String, dynamic>> blocchi;
  final List<Map<String, dynamic>> fili;

  void _testo(Canvas c, String t, Offset centro, double dim, Color col, {bool grassetto = false, double larghezza = 130, Color? sfondo}) {
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(
          color: col,
          fontSize: dim,
          fontWeight: grassetto ? FontWeight.w600 : FontWeight.normal,
          background: sfondo == null ? null : (Paint()..color = sfondo),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: larghezza);
    tp.paint(c, centro - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final colonne = blocchi.length <= 1 ? 1 : 2;
    final cw = size.width / colonne;
    final pos = <String, Offset>{};
    for (var i = 0; i < blocchi.length; i++) {
      pos['${blocchi[i]['id']}'] = Offset((i % colonne) * cw + cw / 2, (i ~/ colonne) * 105 + 52);
    }
    final coppie = <String, int>{};
    for (final f in fili) {
      final a = pos['${f['da']}'];
      final b = pos['${f['a']}'];
      if (a == null || b == null) continue;
      final chiave = ([ '${f['da']}', '${f['a']}' ]..sort()).join('|');
      final idx = coppie[chiave] = (coppie[chiave] ?? 0) + 1;
      final sc = (idx - 2) * 11.0;
      final verticale = (a.dx - b.dx).abs() < 5;
      final pins = '${f['da_pin']}${f['a_pin']}'.toLowerCase();
      final col = RegExp(r'gnd|massa').hasMatch(pins)
          ? const Color(0xFF7F8DA0)
          : (RegExp(r'vcc|5v|3v|\+').hasMatch(pins) ? const Color(0xFFFF6A6A) : const Color(0xFFFFD24A));
      final p1 = verticale ? Offset(a.dx + sc, a.dy) : Offset(a.dx, a.dy + sc);
      final p2 = verticale ? Offset(b.dx + sc, b.dy) : Offset(b.dx, b.dy + sc);
      canvas.drawLine(p1, p2, Paint()..color = col..strokeWidth = 1.8);
      final etichetta = ['${f['da_pin'] ?? ''}', '${f['a_pin'] ?? ''}'].where((e) => e.isNotEmpty).join('→') +
          ((f['etichetta'] ?? '').toString().isNotEmpty ? ' ${f['etichetta']}' : '');
      if (etichetta.isNotEmpty) {
        _testo(canvas, etichetta, (p1 + p2) / 2, 10, col, sfondo: const Color(0xFF06182C), larghezza: cw - 20);
      }
    }
    final largo = min(cw - 24, 150.0);
    for (final b in blocchi) {
      final c = pos['${b['id']}']!;
      final r = RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: largo, height: 60), const Radius.circular(6));
      canvas.drawRRect(r, Paint()..color = const Color(0xFF082038));
      canvas.drawRRect(r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.3..color = const Color(0xFF2AD4FF));
      _testo(canvas, '${b['nome']}', c - const Offset(0, 11), 12, Colors.white, grassetto: true, larghezza: largo - 8);
      final pin = ((b['pin'] as List?) ?? const []).map((e) => '$e').join(' · ');
      _testo(canvas, pin, c + const Offset(0, 9), 9, const Color(0xFF8AA6C2), larghezza: largo - 8);
    }
  }

  @override
  bool shouldRepaint(covariant _SchemaPainter old) => true;
}

/// Calorie di oggi: totale, elenco dei pasti e stima da foto. È sempre una stima.
class PastiHud extends StatefulWidget {
  const PastiHud({super.key, required this.api});
  final Api api;

  @override
  State<PastiHud> createState() => _PastiHudState();
}

class _PastiHudState extends State<PastiHud> {
  final ImagePicker _picker = ImagePicker();
  Map<String, dynamic>? _oggi;
  bool _occupato = false;
  String? _messaggio;

  @override
  void initState() {
    super.initState();
    _carica();
  }

  Future<void> _carica() async {
    try {
      final o = await widget.api.pastiOggi();
      if (mounted) setState(() => _oggi = o);
    } on ApiErrore catch (e) {
      if (mounted) setState(() => _messaggio = e.messaggio);
    }
  }

  Future<void> _scatta() async {
    final foto = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
    if (foto == null) return;
    setState(() {
      _occupato = true;
      _messaggio = null;
    });
    try {
      final r = await widget.api.pastoFoto(foto.path);
      final p = Map<String, dynamic>.from(r['pasto'] as Map);
      if (!mounted) return;
      setState(() {
        _oggi = Map<String, dynamic>.from(r['oggi'] as Map);
        _messaggio = p['salvato'] == true
            ? '${p['alimento']}: circa ${p['kcal']} kcal${p['incerto'] == true ? ' (stima incerta)' : ''}. Registrato.'
            : 'Non vedo cibo nella foto.';
      });
    } on ApiErrore catch (e) {
      if (mounted) setState(() => _messaggio = e.messaggio);
    } finally {
      if (mounted) setState(() => _occupato = false);
    }
  }

  Future<void> _rimuovi(String id) async {
    try {
      final o = await widget.api.pastoRimuovi(id);
      if (mounted) setState(() => _oggi = o);
    } on ApiErrore catch (e) {
      if (mounted) setState(() => _messaggio = e.messaggio);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pasti = ((_oggi?['pasti'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('CALORIE DI OGGI', style: TextStyle(color: Color(0xFF2AD4FF), letterSpacing: 3, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text('${_oggi?['totale_kcal'] ?? 0} kcal', style: const TextStyle(fontSize: 32, color: Color(0xFF3DFFA0))),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _occupato ? null : _scatta,
          icon: const Icon(Icons.camera_alt),
          label: Text(_occupato ? 'Calcolo…' : 'Stima dalla foto'),
        ),
        if (_messaggio != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_messaggio!)),
        const SizedBox(height: 8),
        for (final p in pasti.reversed.take(8))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${p['alimento']}${p['incerto'] == true ? ' (incerto)' : ''}'),
            subtitle: Text('${p['kcal']} kcal${p['fonte'] == 'foto' ? ' · stima da foto' : ''}'),
            trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => _rimuovi('${p['id']}')),
          ),
        const Text('Da foto il peso non si vede: è una stima.', style: TextStyle(fontSize: 12, color: Colors.white54)),
      ],
    );
  }
}
