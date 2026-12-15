import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../design/celebration_theme.dart';
import '../features/venues/data/venue_catalog_repository.dart';
import '../features/venues/venue_catalog_view_model.dart';
import 'ak37_run.dart';

class Ak37Screen extends StatefulWidget {
  const Ak37Screen({
    super.key,
    required this.load,
    required this.resultSliver,
    this.save = saveSpeedRun,
  });
  final VenueCatalogLoader load;
  final Widget resultSliver;
  final Future<void> Function(DateTime, String, List<SpeedSample>) save;
  @override
  State<Ak37Screen> createState() => _Ak37ScreenState();
}

class _Ak37ScreenState extends State<Ak37Screen> with WidgetsBindingObserver {
  late final model = VenueCatalogViewModel(widget.load);
  final samples = <SpeedSample>[];
  String? network, warning;
  bool checking = false, running = false, saving = false;
  int generation = 0;
  int current = 0;
  late DateTime started;
  late List<SpeedCase> cases;
  int get timely => samples.where((r) => r.timely).length;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    model.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && (checking || running)) _stop();
  }

  void _stop() {
    setState(() {
      generation++;
      checking = running = false;
      samples.clear();
      warning = 'Ölçüm durdu. Yarım tur puanlanmadı.';
    });
  }

  Future<void> _run() async {
    if (network == null ||
        checking ||
        running ||
        saving ||
        model.status == VenueCatalogStatus.loading) {
      return;
    }
    final token = ++generation;
    bool active() => mounted && token == generation;
    setState(() {
      checking = true;
      warning = null;
      samples.clear();
    });
    // Unfiltered preflight is not one of the timed searches.
    await model.load(sort: VenueCatalogSort.recommended);
    if (!active()) return;
    if (model.status != VenueCatalogStatus.ready ||
        model.venues.map((v) => v.id).toSet().length != 10 ||
        model.venues.length != 10) {
      setState(() {
        checking = false;
        warning = model.status == VenueCatalogStatus.ready
            ? 'Katalogda 10 farklı test mekânı olmalı.'
            : 'Katalog yüklenemedi. Bağlantını kontrol et.';
      });
      return;
    }
    started = DateTime.now().toUtc();
    cases = speedCases(started);
    setState(() {
      checking = false;
      running = true;
    });
    for (final (i, plan) in cases.indexed) {
      setState(() => current = i);
      final timer = Stopwatch()..start();
      await model.load(
        filter: plan.filter,
        wantedServices: plan.services,
        sort: plan.sort,
      );
      if (!active()) return;
      // Include the first frame that draws the real catalog sliver or its empty state.
      await WidgetsBinding.instance.endOfFrame;
      timer.stop();
      if (!active()) return;
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) {
        _stop();
        return;
      }
      final result = SpeedSample(
        plan,
        timer.elapsed,
        model.status,
        model.status == VenueCatalogStatus.ready ? model.venues.length : null,
      );
      setState(() => samples.add(result));
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      if (!active()) return;
    }
    running = false;
    await _save();
  }

  Future<void> _save() async {
    setState(() {
      saving = true;
      warning = null;
    });
    try {
      await widget.save(started, network!, List.unmodifiable(samples));
    } catch (_) {
      if (mounted) {
        setState(() => warning = 'Kayıt yazılamadı. Sonuçlar ekranda duruyor.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Arama hızı'),
      actions: const [
        Padding(
          padding: EdgeInsets.only(right: 18),
          child: Text(
            'AK-37',
            style: TextStyle(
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
          constraints: const BoxConstraints(maxWidth: 620),
          child: running
              ? _progress()
              : samples.length == 20
              ? _summary()
              : _intro(),
        ),
      ),
    ),
  );

  Widget _intro() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      const Text('20 aramada hız testi', style: CelebrationTheme.heading),
      const SizedBox(height: 14),
      const Text('Hedef, en az 19 aramada sonucu 3 saniye içinde göstermek.'),
      const SizedBox(height: 16),
      const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.timer_outlined, color: CelebrationTheme.berry),
              SizedBox(height: 10),
              Text(
                '10 test mekânı · İzmit',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 6),
              Text(
                'Hazır filtreler sırayla uygulanır. Boş sonuçlar da ölçülür. Gemini kullanılmaz, rezervasyon yapılmaz.',
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 18),
      Text(
        'Bilgisayarın internet bağlantısı',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final option in ['Wi-Fi', 'Ethernet', 'Mobil', 'Diğer'])
            ChoiceChip(
              label: Text(option),
              selected: network == option,
              onSelected: checking
                  ? null
                  : (_) => setState(() => network = option),
            ),
        ],
      ),
      const SizedBox(height: 12),
      const Text(
        'Ekranı açık tut ve bağlantıyı değiştirme. Sonuçlar emülatöre kaydedilir.',
      ),
      if (warning != null)
        Text(warning!, style: const TextStyle(color: CelebrationTheme.amber)),
      const SizedBox(height: 16),
      ListenableBuilder(
        listenable: model,
        builder: (_, _) => FilledButton.icon(
          onPressed:
              network == null ||
                  checking ||
                  model.status == VenueCatalogStatus.loading
              ? null
              : _run,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(
            checking ? 'Katalog kontrol ediliyor…' : '20 aramayı başlat',
          ),
        ),
      ),
    ],
  );

  Widget _progress() {
    final index = samples.length;
    final showingResult = index > current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Arama ${current + 1} / 20',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: index / 20),
              const SizedBox(height: 10),
              Text(cases[current].label),
              const SizedBox(height: 6),
              Text(
                showingResult
                    ? '${samples.last.outcome} · ${samples.last.time}'
                    : 'Sonuç bekleniyor…',
                style: TextStyle(
                  color: showingResult && !samples.last.timely
                      ? CelebrationTheme.amber
                      : CelebrationTheme.sage,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ChangeNotifierProvider.value(
            value: model,
            child: IgnorePointer(
              child: CustomScrollView(slivers: [widget.resultSliver]),
            ),
          ),
        ),
        TextButton(onPressed: _stop, child: const Text('Ölçümü durdur')),
      ],
    );
  }

  Widget _summary() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      Text('$timely / 20 zamanında', style: CelebrationTheme.heading),
      const SizedBox(height: 8),
      Text(
        timely >= 19
            ? '3 saniye hedefine ulaşıldı.'
            : '3 saniye hedefine ulaşılamadı.',
      ),
      Text(
        '${samples.where((s) => s.count == 0).length} boş sonuç · ${samples.where((s) => s.count == null).length} hata · $network',
      ),
      const SizedBox(height: 8),
      Text(
        warning ?? (saving ? 'Kaydediliyor…' : 'Tur emülatöre kaydedildi.'),
        style: TextStyle(
          color: warning == null
              ? CelebrationTheme.sage
              : CelebrationTheme.amber,
        ),
      ),
      if (warning != null && !saving)
        TextButton(onPressed: _save, child: const Text('Kaydı tekrar dene')),
      const Divider(height: 26),
      for (final (index, sample) in samples.indexed)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${index + 1}. ${sample.outcome} · ${sample.time}'),
          subtitle: Text(sample.plan.label),
          trailing: Icon(
            sample.timely ? Icons.check_circle_outline : Icons.error_outline,
            color: sample.timely
                ? CelebrationTheme.sage
                : CelebrationTheme.amber,
          ),
        ),
    ],
  );
}
