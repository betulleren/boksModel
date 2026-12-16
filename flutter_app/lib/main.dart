// BoksTakip - Flutter taslak uygulamasi (tek dosya)
// Kartla WebSocket uzerinden konusur. Mesajlar: PROTOKOL.md
//
// Kart:       ws://192.168.4.1:81   (telefon "BoksTakip" Wi-Fi agina bagli olmali)
// Simulator:  ws://<bilgisayar IP>:81, Android emulator: ws://10.0.2.2:81
// Adresi uygulamada sag ustteki ayar dugmesinden degistirebilirsin.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BoksApp());
}

class BoksApp extends StatelessWidget {
  const BoksApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BoksTakip',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.deepOrange,
        brightness: Brightness.dark,
      ),
      home: const AnaEkran(),
    );
  }
}

// ============================================================ veri

class Hareket {
  final int no;
  final String ad;
  final double guven;
  final double guc;
  final double t;

  Hareket.json(Map<String, dynamic> m)
      : no = (m['no'] as num?)?.toInt() ?? 0,
        ad = (m['hareket'] ?? m['ad'] ?? 'belirsiz').toString(),
        guven = (m['guven'] as num?)?.toDouble() ?? 0.0,
        guc = (m['guc'] as num?)?.toDouble() ?? 0.0,
        t = (m['t'] as num?)?.toDouble() ?? 0.0;

  int get guvenYuzde => (guven > 1 ? guven : guven * 100).round();
}

/// Kartla baglanti ve antrenman durumu.
class Cihaz extends ChangeNotifier {
  String adres = 'ws://192.168.4.1:81';

  WebSocketChannel? _kanal;
  StreamSubscription? _abone;
  Timer? _yenidenBaglan;
  bool _kapatildi = false;

  bool bagli = false;
  bool baglaniyor = false;
  bool durumGeldi = false;
  String? hata;

  bool sensor = false;
  bool calisiyor = false;
  List<String> siniflar = [];
  int sure = 60;
  DateTime? baslangic;
  final List<Hareket> hareketler = [];
  Map<String, dynamic>? ozet;

  bool hamAcik = false;
  double? hamA;

  Map<String, int> get sayilar {
    final s = <String, int>{for (final c in siniflar) c: 0};
    for (final h in hareketler) {
      s[h.ad] = (s[h.ad] ?? 0) + 1;
    }
    return s;
  }

  double get gecen {
    if (!calisiyor || baslangic == null) return 0;
    return DateTime.now().difference(baslangic!).inMilliseconds / 1000.0;
  }

  static String formatAdres(String input) {
    var s = input.trim();
    if (s.isEmpty) return s;
    if (!s.startsWith('ws://') && !s.startsWith('wss://')) {
      s = 'ws://$s';
    }
    try {
      final uri = Uri.parse(s);
      if (!uri.hasPort && uri.host.isNotEmpty) {
        final scheme = uri.scheme;
        final host = uri.host;
        final path = uri.path;
        s = '$scheme://$host:81$path';
      }
    } catch (_) {}
    return s;
  }

  void baglan([String? yeniAdres]) {
    if (yeniAdres != null) {
      adres = formatAdres(yeniAdres);
    } else {
      adres = formatAdres(adres);
    }
    _kapatildi = false;
    _yenidenBaglan?.cancel();
    _kanaliKapat();
    bagli = false;
    baglaniyor = true;
    durumGeldi = false;
    hata = null;
    notifyListeners();

    try {
      final uri = Uri.parse(adres);
      final kanal = WebSocketChannel.connect(uri);
      _kanal = kanal;
      kanal.ready.then((_) {
        if (_kanal != kanal) return;
        bagli = true;
        baglaniyor = false;
        hata = null;
        gonder({'komut': 'durum'});
        if (hamAcik) gonder({'komut': 'ham', 'acik': true});
        notifyListeners();
      }).catchError((e) {
        if (_kanal == kanal) _koptu('Baglanilamadi');
      });
      _abone = kanal.stream.listen(
        _mesajGeldi,
        onError: (e) {
          if (_kanal == kanal) _koptu('Baglanti hatasi');
        },
        onDone: () {
          if (_kanal == kanal) _koptu('Baglanti koptu');
        },
      );
    } catch (e) {
      _koptu('Gecersiz adres: $adres');
    }
  }

  void _koptu(String neden) {
    if (!bagli && !baglaniyor && _yenidenBaglan != null && _yenidenBaglan!.isActive) return;
    _kanaliKapat();
    bagli = false;
    baglaniyor = false;
    durumGeldi = false;
    hata = neden;
    notifyListeners();
    if (!_kapatildi) {
      _yenidenBaglan?.cancel();
      _yenidenBaglan = Timer(const Duration(seconds: 2), () => baglan());
    }
  }

  void _kanaliKapat() {
    _abone?.cancel();
    _abone = null;
    try {
      _kanal?.sink.close();
    } catch (_) {}
    _kanal = null;
  }

  void _mesajGeldi(dynamic metin) {
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(metin as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['tip']) {
      case 'durum':
        durumGeldi = true;
        sensor = m['sensor'] == true;
        siniflar = List<String>.from(m['siniflar'] ?? const []);
        sure = (m['sure'] as num?)?.toInt() ?? sure;
        final kartCalisiyor = m['calisiyor'] == true;
        if (kartCalisiyor && !calisiyor) {
          final g = (m['gecen'] as num?)?.toDouble() ?? 0;
          baslangic = DateTime.now().subtract(Duration(milliseconds: (g * 1000).round()));
        }
        calisiyor = kartCalisiyor;
        break;
      case 'basladi':
        calisiyor = true;
        sure = (m['sure'] as num?)?.toInt() ?? sure;
        baslangic = DateTime.now();
        hareketler.clear();
        ozet = null;
        break;
      case 'hareket':
        hareketler.insert(0, Hareket.json(m));
        break;
      case 'bitti':
        calisiyor = false;
        ozet = m;
        break;
      case 'ham':
        hamA = (m['a'] as num?)?.toDouble();
        break;
      case 'hata':
        hata = 'Kart: ${m['mesaj']}';
        break;
    }
    notifyListeners();
  }

  void gonder(Map<String, dynamic> komut) {
    try {
      _kanal?.sink.add(jsonEncode(komut));
    } catch (_) {}
  }

  void baslat(int sn) => gonder({'komut': 'baslat', 'sure': sn});
  void durdur() => gonder({'komut': 'durdur'});
  void kalibre() => gonder({'komut': 'kalibre'});

  void hamAyarla(bool acik) {
    hamAcik = acik;
    if (!acik) hamA = null;
    gonder({'komut': 'ham', 'acik': acik});
    notifyListeners();
  }

  @override
  void dispose() {
    _kapatildi = true;
    _yenidenBaglan?.cancel();
    _kanaliKapat();
    super.dispose();
  }
}

// ============================================================ ekran

class AnaEkran extends StatefulWidget {
  const AnaEkran({super.key});

  @override
  State<AnaEkran> createState() => _AnaEkranState();
}

class _AnaEkranState extends State<AnaEkran> {
  final cihaz = Cihaz();
  int secilenSure = 60;
  Timer? _saat;

  @override
  void initState() {
    super.initState();
    cihaz.baglan();
    _saat = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted && cihaz.calisiyor) setState(() {});
    });
  }

  @override
  void dispose() {
    _saat?.cancel();
    cihaz.dispose();
    super.dispose();
  }

  Future<void> _adresDegistir() async {
    final c = TextEditingController(text: cihaz.adres);
    final yeni = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kart adresi'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: c,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'ws://192.168.4.1:81',
              ),
              onSubmitted: (val) => Navigator.pop(ctx, val),
            ),
            const SizedBox(height: 8),
            const Text(
              'Kart: ws://192.168.4.1:81\nSimulator: ws://<PC IP>:81\nAndroid emulator: ws://10.0.2.2:81',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgec')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Baglan')),
        ],
      ),
    );
    c.dispose();
    if (yeni != null && yeni.trim().isNotEmpty) {
      cihaz.baglan(yeni);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: cihaz,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('BoksTakip'),
            actions: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Icon(
                  cihaz.bagli ? Icons.wifi : Icons.wifi_off,
                  color: cihaz.bagli ? Colors.greenAccent : Colors.redAccent,
                ),
              ),
              IconButton(icon: const Icon(Icons.settings), onPressed: _adresDegistir),
            ],
          ),
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _baglantiSatiri(),
                const SizedBox(height: 8),
                _kontrol(),
                const SizedBox(height: 8),
                _sayilar(),
                if (cihaz.ozet != null) _ozetKarti(cihaz.ozet!),
                const SizedBox(height: 4),
                Text('Gelen hareketler (${cihaz.hareketler.length})',
                    style: Theme.of(context).textTheme.titleSmall),
                Expanded(child: _hareketListesi()),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _baglantiSatiri() {
    final String durum;
    if (cihaz.bagli) {
      if (!cihaz.durumGeldi) {
        durum = 'Bagli - durum bekleniyor...';
      } else {
        durum = cihaz.sensor ? 'Bagli - sensor hazir' : 'Bagli - SENSOR YOK (kabloyu kontrol et)';
      }
    } else if (cihaz.baglaniyor) {
      durum = 'Baglaniyor: ${cihaz.adres}';
    } else {
      durum = '${cihaz.hata ?? 'Bagli degil'} - yeniden deneniyor...';
    }
    return Row(
      children: [
        Expanded(child: Text(durum, style: const TextStyle(fontSize: 13))),
        if (cihaz.bagli)
          Row(children: [
            Text(cihaz.hamA != null ? '${cihaz.hamA!.toStringAsFixed(2)} g' : 'canli',
                style: const TextStyle(fontSize: 12)),
            Switch(value: cihaz.hamAcik, onChanged: cihaz.hamAyarla),
          ]),
      ],
    );
  }

  Widget _kontrol() {
    if (cihaz.calisiyor) {
      final kalan = (cihaz.sure - cihaz.gecen).clamp(0, cihaz.sure.toDouble());
      final progress = cihaz.sure > 0 ? (cihaz.gecen / cihaz.sure).clamp(0.0, 1.0) : 0.0;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Text('${kalan.ceil()} sn', style: const TextStyle(fontSize: 40, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: cihaz.durdur,
              icon: const Icon(Icons.stop),
              label: const Text('Durdur'),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
            ),
          ]),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          Wrap(
            spacing: 8,
            children: [15, 30, 60, 120, 180]
                .map((s) => ChoiceChip(
                      label: Text(s < 60 ? '$s sn' : '${s ~/ 60} dk'),
                      selected: secilenSure == s,
                      onSelected: (_) => setState(() => secilenSure = s),
                    ))
                .toList(),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: cihaz.bagli && cihaz.sensor ? () => cihaz.baslat(secilenSure) : null,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Baslat'),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: cihaz.bagli ? cihaz.kalibre : null,
              child: const Text('Kalibre'),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _sayilar() {
    final s = cihaz.sayilar;
    if (s.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: s.entries
          .map((e) => Chip(
                label: Text('${e.key.toUpperCase()}  ${e.value}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ))
          .toList(),
    );
  }

  Widget _ozetKarti(Map<String, dynamic> o) {
    final sayilar = Map<String, dynamic>.from(o['sayilar'] ?? {});
    final guc = Map<String, dynamic>.from(o['ort_guc'] ?? {});
    final toplam = o['toplam'] ?? 0;
    final sure = o['sure'] ?? 0;
    final dakikada = o['dakikada'] ?? 0;
    return Card(
      color: Colors.blueGrey.shade900,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Antrenman bitti: $toplam hareket, $sure sn (dakikada $dakikada)',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          ...sayilar.entries.map((e) {
            final avgGuc = guc[e.key];
            final gucText = avgGuc is num ? '${avgGuc.toStringAsFixed(1)} g' : '-';
            return Text('${e.key.toUpperCase()}: ${e.value}   ort. guc $gucText');
          }),
        ]),
      ),
    );
  }

  Widget _hareketListesi() {
    if (cihaz.hareketler.isEmpty) {
      return Center(
        child: Text(cihaz.calisiyor ? 'Hareket bekleniyor...' : 'Baslat\'a bas ve hareket et',
            style: const TextStyle(color: Colors.grey)),
      );
    }
    return ListView.builder(
      itemCount: cihaz.hareketler.length,
      itemBuilder: (context, i) {
        final h = cihaz.hareketler[i];
        final belirsiz = h.ad == 'belirsiz';
        return ListTile(
          dense: true,
          leading: CircleAvatar(child: Text('${h.no}')),
          title: Text(h.ad.toUpperCase(),
              style: TextStyle(fontWeight: FontWeight.bold, color: belirsiz ? Colors.grey : null)),
          subtitle: Text('${h.t.toStringAsFixed(1)} sn  -  ${h.guc.toStringAsFixed(1)} g'),
          trailing: Text('%${h.guvenYuzde}'),
        );
      },
    );
  }
}
