import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../design/celebration_theme.dart';
import '../features/venues/data/gemini_search.dart';
import '../features/venues/data/local_search_draft.dart';
import 'ak36_cases.dart';
import 'paired_cases.dart';
import 'ak36_evaluation.dart';

Future<String?> openAk36(BuildContext context) async {
  final log = () async {
    final dir = await getDatabasesPath();
    return AkLog.open(File('$dir/$pairedSetId.json'), paired: true);
  }();
  return Navigator.of(context).push<String>(
    MaterialPageRoute<String>(
      builder: (_) => FutureBuilder<AkLog>(
        future: log,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return Scaffold(
              appBar: AppBar(),
              body: Center(
                child: snapshot.hasError
                    ? const Text('Ölçüm kaydı açılamadı. Veriler korunuyor.')
                    : const CircularProgressIndicator(),
              ),
            );
          }
          return AkScreen(
            log: snapshot.requireData,
            send: GeminiSearch(Supabase.instance.client).extractWithMetadata,
          );
        },
      ),
    ),
  );
}

class AkScreen extends StatefulWidget {
  const AkScreen({super.key, required this.log, required this.send});
  final AkLog log;
  final Future<({VenueSearchDraft draft, Map data})> Function(String, int) send;
  @override
  State<AkScreen> createState() => _AkScreenState();
}

class _AkScreenState extends State<AkScreen> {
  List<AkCase> get cases => widget.log.cases;
  late int index = _initialIndex();
  int _initialIndex() {
    final pending = cases.indexWhere((c) => widget.log.first(c) == null);
    if (pending >= 0) return pending;
    final missed = cases.indexWhere(
      (c) => widget.log.first(c)!['diff'].isNotEmpty,
    );
    return missed < 0 ? 0 : missed;
  }

  bool busy = false, slow = false;
  String? warning;
  Completer<void>? stop;
  final scroll = ScrollController();
  Timer? quotaTimer;
  int? remainingToday;
  int waitSeconds = 0;
  bool daily = false;
  bool waitingForCapacity = false;
  int nextDelay = 15;

  void updateQuota(PilotQuota? quota, {bool overloaded = false}) {
    if (!mounted) return;
    quotaTimer?.cancel();
    remainingToday = quota?.remainingToday;
    waitSeconds = quota?.waitSeconds ?? 0;
    daily = quota?.daily ?? false;
    // A pause applies to the entire round, even if the user changes examples.
    // A new round requires explicit consent. A successful draft resets the delay.
    waitingForCapacity = overloaded && !daily && waitSeconds < nextDelay;
    if (waitingForCapacity) waitSeconds = nextDelay;
    if (overloaded) nextDelay = (nextDelay * 2).clamp(15, 60);
    if (waitSeconds == 0) return;
    final total = waitSeconds;
    if (daily) {
      quotaTimer = Timer(Duration(seconds: total), () {
        if (mounted) {
          setState(() {
            waitSeconds = 0;
            remainingToday = null;
          });
        }
      });
      return;
    }
    quotaTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (timer.tick >= total) timer.cancel();
      if (mounted) {
        setState(() => waitSeconds = (total - timer.tick).clamp(0, total));
      }
    });
  }

  @override
  void dispose() {
    quotaTimer?.cancel();
    scroll.dispose();
    super.dispose();
  }

  void move(int step) {
    scroll.jumpTo(0);
    setState(() {
      index += step;
      warning = null;
    });
  }

  bool running = false;
  bool stopRequested = false;
  bool retryable = false;
  int countdown = 0;

  Future<void> runRemaining() async {
    if (busy || running || waitSeconds > 0 || warning != null) return;
    final pending = cases.where((c) => widget.log.first(c) == null).toList();
    if (pending.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        scrollable: true,
        title: const Text('Kalan örnekleri sırayla ölç'),
        content: Text(
          'Eksik ${pending.length} kurgusal cümle tek tek Google Gemini’ye gönderilir. Ücretsiz hizmette metinler model geliştirmede kullanılabilir. Sonuçlar cihazda saklanır.\n\nSonuçsuz örnekler için en fazla 12 ek istek yapılabilir. Tamamlananlar tekrar gönderilmez. İstediğin an durdurabilirsin.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('18 yaşını doldurdum, başlat'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || busy || running) return;
    setState(() {
      running = true;
      stopRequested = false;
    });
    final limit = pending.length + 12;
    try {
      for (var i = 0; i < pending.length && i < limit; i++) {
        if (!mounted || stopRequested || warning != null) break;
        final item = pending[i];
        if (widget.log.first(item) != null) continue;
        final idx = cases.indexOf(item);
        if (scroll.hasClients) scroll.jumpTo(0);
        setState(() => index = idx);
        await measure(item, inQueue: true);
        if (!mounted ||
            stopRequested ||
            warning != null ||
            remainingToday == 0 ||
            daily) {
          break;
        }
        if (widget.log.first(item) == null) {
          if (!retryable) break;
          if (pending.where((x) => x == item).length < 3) pending.add(item);
        }
        if (i + 1 == pending.length || i + 1 == limit) break;
        // Leave at least 13 s after a reply, even when the server has no cooldown.
        for (int left = 13; left > 0 || waitSeconds > 0; left--) {
          if (!mounted || stopRequested) return;
          setState(() => countdown = left > waitSeconds ? left : waitSeconds);
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        if (mounted) setState(() => countdown = 0);
      }
    } finally {
      if (mounted) {
        setState(() {
          running = false;
          countdown = 0;
        });
      }
    }
  }

  Future<void> measure(AkCase c, {bool inQueue = false}) async {
    if (busy || waitSeconds > 0 || widget.log.first(c) != null) return;
    final ok =
        inQueue ||
        (await showDialog<bool>(
              context: context,
              builder: (d) => AlertDialog(
                title: Text('${c.id} örneğini gönder'),
                content: const Text(
                  'Yalnızca bu kurgusal cümle Google Gemini’ye gönderilir. Ücretsiz hizmette metin model geliştirmede kullanılabilir. Ölçüm bu cihazda saklanır.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(d, false),
                    child: const Text('Vazgeç'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(d, true),
                    child: const Text('18 yaşını doldurdum, gönder'),
                  ),
                ],
              ),
            ) ==
            true);
    if (!mounted || !ok || busy || widget.log.first(c) != null) return;
    retryable = false;
    final cancel = Completer<void>();
    setState(() {
      busy = true;
      slow = false;
      warning = null;
      stop = cancel;
    });
    final timer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => slow = true);
    });
    final watch = Stopwatch()..start();
    Fields? actual;
    DateTime? reference;
    String? failure;
    try {
      final reply = await Future.any([
        widget.send(c.text, index + 1),
        cancel.future.then(
          (_) => throw const SearchIssue(
            'Bekleme bırakıldı. Geç yanıt puanlanmaz.',
          ),
        ),
      ]).timeout(const Duration(seconds: 30));
      watch.stop();
      if (watch.elapsed >= const Duration(seconds: 30)) {
        throw TimeoutException('timeout');
      }
      nextDelay = 15;
      updateQuota(PilotQuota.read(reply.data['quota']));
      reference = akReference(
        reply.data,
        v2: widget.log.v2,
        paired: widget.log.paired,
      );
      final check = reply.data['validation'] as Map;
      actual = akFields(
        reply.draft,
        (check['notes'] as List).cast<String>(),
        check['state'] as String,
      );
    } on SearchIssue catch (e) {
      updateQuota(e.quota, overloaded: e.overloaded);
      retryable = e.overloaded || e.quota?.daily == false || e.invalidDraft;
      failure = e.message;
    } on TimeoutException {
      failure = '30 saniyede yanıt alınamadı.';
    } on FormatException {
      failure = 'Yanıt ya da sürüm doğrulanamadı.';
    } catch (_) {
      failure = 'Bağlantı veya yanıt hatası.';
    } finally {
      watch.stop();
      timer.cancel();
    }
    if (mounted) {
      setState(() {
        slow = false;
        stop = null;
      });
    }
    try {
      await widget.log.add(
        c,
        watch.elapsedMilliseconds,
        actual: actual,
        reference: reference,
        failure: failure,
      );
    } catch (_) {
      warning =
          'Sonuç kaydedilemedi. Yeniden göndermeden önce kaydı kontrol et.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> correct(AkCase c) async {
    setState(() => busy = true);
    try {
      await widget.log.correctToLabel(c);
    } catch (_) {
      warning = 'Düzeltme kaydedilemedi.';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final log = widget.log;
    final c = cases[index];
    final first = log.first(c);
    final errors = log.events.where((e) => e['kind'] == 'error');
    final lastError = errors.where((e) => e['id'] == c.id).lastOrNull;
    final complete = log.completed == cases.length;
    return PopScope(
      canPop: !busy && !running,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Arama ölçümü'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 18),
              child: Text(
                log.paired
                    ? '100 · v3'
                    : widget.log.v2
                    ? 'AK-36 v2'
                    : 'AK-36',
                style: const TextStyle(
                  color: CelebrationTheme.berry,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      controller: scroll,
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
                      children: [
                        Text(
                          '${log.completed} / ${cases.length} tamamlandı',
                          style: CelebrationTheme.heading.copyWith(
                            fontSize: 26,
                          ),
                        ),
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: log.completed / cases.length,
                          borderRadius: BorderRadius.circular(6),
                          minHeight: 6,
                          backgroundColor: CelebrationTheme.peach,
                        ),
                        const SizedBox(height: 10),
                        if (log.paired) ...[
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  log.completed == 0
                                      ? 'Gemini  —'
                                      : 'Gemini  ${log.correct}/${log.completed}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: CelebrationTheme.berry,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  log.completed == 0
                                      ? 'Cihazda  —'
                                      : 'Cihazda  ${log.localCorrect}/${log.completed}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: CelebrationTheme.sage,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            'Tam doğru / eşleşen örnek  ·  ${errors.length} sonuçsuz deneme',
                            style: const TextStyle(
                              color: CelebrationTheme.muted,
                            ),
                          ),
                          if (log.completed == 0)
                            const Text(
                              '30 geliştirici cümlesi ve 70 yapay zekâ örneği aynı 11 alanda karşılaştırılır.',
                            ),
                        ] else ...[
                          Text(
                            '${log.correct} tam doğru  ·  ${errors.length} sonuçsuz deneme',
                            style: const TextStyle(
                              color: CelebrationTheme.muted,
                            ),
                          ),
                          Text(
                            complete
                                ? (log.correct >= 18
                                      ? '18 doğru hedefine ulaşıldı.'
                                      : '18 doğru hedefine ulaşılamadı.')
                                : 'Hedef en az 18 tam doğru.',
                          ),
                        ],
                        if (complete &&
                            first != null &&
                            first['diff'].isNotEmpty) ...[
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: busy || waitSeconds > 0
                                ? null
                                : () => Navigator.pop(context, c.text),
                            icon: const Icon(Icons.manage_search_rounded),
                            label: Text('${c.id} metnini aramada aç'),
                          ),
                          const Text(
                            'Yeniden denemek ilk puanı değiştirmez.',
                            style: TextStyle(color: CelebrationTheme.muted),
                          ),
                        ],
                        if (log.paired && !complete && !running)
                          OutlinedButton.icon(
                            onPressed:
                                busy || waitSeconds > 0 || warning != null
                                ? null
                                : runRemaining,
                            icon: const Icon(Icons.playlist_play),
                            label: Text(
                              'Kalan ${cases.length - log.completed} örneği sırayla ölç',
                            ),
                          ),
                        if (running) ...[
                          if (countdown > 0)
                            Text('Sıradaki gönderim için $countdown sn'),
                          OutlinedButton(
                            onPressed: stopRequested
                                ? null
                                : () => setState(() => stopRequested = true),
                            child: Text(
                              stopRequested
                                  ? 'Sıra durduruluyor…'
                                  : 'Sırayı durdur',
                            ),
                          ),
                        ],
                        if (remainingToday != null)
                          Text(
                            'Son kontrolde bugün için $remainingToday istek kaldı.',
                            style: const TextStyle(
                              color: CelebrationTheme.sage,
                            ),
                          ),
                        if (waitSeconds > 0)
                          Text(
                            daily
                                ? 'Günlük sınır doldu. Türkiye saatiyle 00.00’da yenilenir.'
                                : waitingForCapacity
                                ? 'Gemini yoğun. $waitSeconds saniye sonra yeniden deneyebilirsin.'
                                : 'Dakikalık sınır doldu. $waitSeconds saniye sonra tekrar deneyebilirsin.',
                            style: const TextStyle(
                              color: CelebrationTheme.amber,
                            ),
                          ),
                        const SizedBox(height: 18),
                        Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  '${c.id}   ·   ${c.group}${c is PairedCase && c.source == "developer" ? " · Geliştirici" : ""}',
                                  style: const TextStyle(
                                    color: CelebrationTheme.berry,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  c.text,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (warning != null)
                          Text(
                            warning!,
                            style: const TextStyle(
                              color: CelebrationTheme.berry,
                            ),
                          ),
                        if (first == null) ...[
                          if (lastError != null && waitSeconds == 0 && !busy)
                            Text(
                              'Önceki deneme · ${lastError['reason']} (${lastError['ms']} ms)',
                              style: const TextStyle(
                                color: CelebrationTheme.berry,
                              ),
                            ),
                          if (busy) ...[
                            const LinearProgressIndicator(),
                            Text(
                              slow
                                  ? 'Yanıt gecikti. Bekleyebilir veya ölçümü bırakabilirsin.'
                                  : 'İlk taslak bekleniyor…',
                            ),
                            if (slow)
                              TextButton(
                                onPressed: () {
                                  if (stop?.isCompleted == false) {
                                    stop!.complete();
                                  }
                                },
                                child: const Text('Beklemeyi bırak'),
                              ),
                          ] else ...[
                            FilledButton.icon(
                              onPressed:
                                  !running &&
                                      warning == null &&
                                      waitSeconds == 0
                                  ? () => measure(c)
                                  : null,
                              icon: const Icon(
                                Icons.auto_awesome_rounded,
                                size: 18,
                              ),
                              label: Text('${c.id} örneğini ölç'),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Tek seferde bir cümle gönderilir. Dakikada en fazla 5 istek. İlk kullanılabilir taslak puanlanır.',
                              style: TextStyle(
                                color: CelebrationTheme.muted,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ] else ...[
                          if (log.paired) ...[
                            if (!complete && !running)
                              FilledButton.icon(
                                onPressed: busy
                                    ? null
                                    : () => move(
                                        cases.indexWhere(
                                              (x) => log.first(x) == null,
                                            ) -
                                            index,
                                      ),
                                icon: const Icon(Icons.arrow_forward),
                                label: const Text('Sıradaki ölçülmemiş örnek'),
                              ),
                            const SizedBox(height: 12),
                            const Text('Gemini'),
                            _Comparison(first),
                            const Divider(height: 28),
                            const Text('Cihazda · kural tabanlı'),
                            _Comparison({
                              ...first['local'] as Fields,
                              'expected': first['expected'],
                            }),
                          ] else
                            _Comparison(first),
                          if (!log.paired && first['diff'].isNotEmpty)
                            if (log.correction(c) != null)
                              const Text(
                                'Düzeltme ayrıca kaydedildi. İlk puan korundu.',
                              )
                            else
                              OutlinedButton(
                                onPressed: busy ? null : () => correct(c),
                                child: const Text(
                                  'Bekleneni düzeltme olarak kaydet',
                                ),
                              ),
                        ],
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        tooltip: 'Önceki örnek',
                        onPressed: busy || running || index == 0
                            ? null
                            : () => move(-1),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      Text('Örnek ${index + 1} / ${cases.length}'),
                      IconButton(
                        tooltip: 'Sonraki örnek',
                        onPressed: busy || running || index + 1 == cases.length
                            ? null
                            : () => move(1),
                        icon: const Icon(Icons.arrow_forward_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison(this.record);
  final Fields record;
  static const labels = {
    'date': 'Tarih',
    'hour': 'Başlangıç',
    'hours': 'Süre',
    'people': 'Kişi',
    'min': 'Alt bütçe',
    'max': 'Üst bütçe',
    'services': 'Hizmetler',
    'flags': 'Uyarı',
    'extras': 'Ek istek',
    'state': 'İşlem',
    'outside': 'İzmit dışında',
    'timeReview': 'Saat kontrolü',
    'budgetReview': 'Bütçe kontrolü',
  };
  static const names = {
    'decoration': 'Süsleme',
    'photography': 'Fotoğraf',
    'food': 'Yemek',
    'extra': 'Ek istek',
    'event': 'Etkinlik',
    'time': 'Saat',
    'budget': 'Bütçe',
    'people': 'Kişi',
    'date': 'Tarih',
    'unclear': 'Belirsiz',
    'cake': 'Pasta',
    'sound': 'Ses sistemi',
    'other': 'Diğer',
    'NEEDS_INPUT': 'Bilgi iste',
    'NEEDS_ACKNOWLEDGEMENT': 'Uyarı göster',
    'REVIEW_REQUIRED': 'İncele',
  };
  String show(String k, dynamic value) {
    if (value == null) return '—';
    if (value is List) {
      return value.isEmpty ? '—' : value.map((v) => names[v] ?? v).join(', ');
    }
    if (value is bool) return value ? 'Evet' : 'Hayır';
    if (k == 'date') return value.split('-').reversed.join('.');
    if (k == 'hour') return '${value.toString().padLeft(2, '0')}:00';
    if (k == 'hours') return '$value saat';
    if (k == 'min' || k == 'max') {
      return '${(value / 100).toStringAsFixed(2).replaceAll('.', ',')} TL';
    }
    return names[value] ?? value.toString();
  }

  @override
  Widget build(BuildContext context) {
    final diff = record['diff'] as List;
    final ms = record['ms'] as int;
    final tone = diff.isEmpty ? CelebrationTheme.sage : CelebrationTheme.berry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${diff.isEmpty ? "Tam doğru" : "${diff.length} fark"} · $ms ms',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: tone,
            fontSize: 18,
          ),
        ),
        if (ms > 5000) const Text('5 saniye hedefi aşıldı.'),
        const SizedBox(height: 12),
        Table(
          columnWidths: const {
            0: FlexColumnWidth(1),
            1: FlexColumnWidth(1.2),
            2: FlexColumnWidth(1.2),
          },
          children: [
            const TableRow(
              children: [Text('Alan'), Text('Beklenen'), Text('İlk taslak')],
            ),
            for (final k in [
              ...diff.cast<String>(),
              ...labels.keys.where(
                (k) => record['expected'].containsKey(k) && !diff.contains(k),
              ),
            ])
              if (diff.contains(k) ||
                  !record['expected'].containsKey('flags') ||
                  !['outside', 'timeReview', 'budgetReview'].contains(k) ||
                  record['actual'][k] == true)
                TableRow(
                  children: [
                    for (final item in [
                      labels[k]!,
                      show(k, record['expected'][k]),
                      show(k, record['actual'][k]),
                    ])
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 7, 4, 7),
                        child: Text(
                          item,
                          style: TextStyle(
                            color: diff.contains(k)
                                ? tone
                                : CelebrationTheme.ink,
                            fontWeight: diff.contains(k)
                                ? FontWeight.bold
                                : FontWeight.normal,
                            fontSize: 13,
                          ),
                        ),
                      ),
                  ],
                ),
          ],
        ),
      ],
    );
  }
}
