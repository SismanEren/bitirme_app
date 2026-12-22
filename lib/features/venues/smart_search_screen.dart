import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/celebration_theme.dart';
import '../../dev/ak36_screen.dart';
import '../auth/auth_session_controller.dart';
import '../auth/session_panel.dart';
import 'data/local_search_draft.dart';
import 'data/gemini_search.dart';
import 'venue_catalog_view_model.dart';
import 'venue_format.dart';

export 'data/local_search_draft.dart' show VenueSearchDraft;

typedef _Transfer = ({VenueSearchDraft draft, String text});

/// Only the explicit transfer action can
/// return a draft, and the normal filter form still owns the search.
Future<VenueSearchDraft?> showSmartSearch(BuildContext context) async {
  final model = context.read<VenueCatalogViewModel>();
  final initialText = model.lastTransferredSearchText;
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  final transfer = await Navigator.of(context).push<_Transfer>(
    PageRouteBuilder<_Transfer>(
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 350),
      reverseTransitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 230),
      pageBuilder: (_, _, _) =>
          _SmartSearchScreen(initialText: initialText, extract: model.extract),
      transitionsBuilder: (_, animation, _, page) {
        final progress = animation.drive(
          CurveTween(curve: Curves.easeOutCubic),
        );
        return FadeTransition(
          opacity: progress,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, .08),
              end: Offset.zero,
            ).animate(progress),
            child: page,
          ),
        );
      },
    ),
  );
  if (transfer == null || !context.mounted) return null;
  model.lastTransferredSearchText = transfer.text;
  return transfer.draft;
}

class SmartSearchEntry extends StatelessWidget {
  const SmartSearchEntry({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: CelebrationTheme.peach,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(
              Icons.auto_awesome_rounded,
              color: CelebrationTheme.berry,
              size: 20,
            ),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Yapay zekâ ile ara',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: CelebrationTheme.berry,
                ),
              ),
            ),
            Icon(
              Icons.arrow_forward_rounded,
              size: 19,
              color: CelebrationTheme.berry,
            ),
          ],
        ),
      ),
    ),
  );
}

enum _Plan {
  celebration('Kutlama'),
  evening('Akşam'),
  meeting('Toplantı'),
  outside('İzmit dışı'),
  overnight('Gece'),
  extras('Ek istekler');

  const _Plan(this.label);
  final String label;

  String get request => switch (this) {
    celebration => 'Cumartesi İzmit’te 20 kişilik bir kutlama için 14.00–16.00 arası yer arıyorum. Süsleme ve fotoğraf dahil bütçem 3.500 TL.',
    evening => 'Yarın akşam İzmit’te 12 kişilik bir doğum günü için üç saatliğine bir yer arıyorum. Süsleme istiyorum. Kişi başı bütçem 500 TL.',
    meeting => 'Cumartesi İzmit’te iki saatlik bir ekip toplantımız var. Yemek servisi olan bir yer arıyorum.',
    overnight => 'Cumartesi İzmit’te 12 kişilik bir doğum günü için 22.00’den ertesi gün 02.00’ye kadar yer arıyorum.',
    extras => 'Cumartesi İzmit’te 16 kişilik bir doğum günü için 14.00–16.00 arası yer arıyorum. Süsleme, pasta ve ses sistemi istiyorum.',
    outside =>
      'Cumartesi Gebze’de 30 kişilik bir etkinlik için salon arıyorum.',
  };
}

class _SmartSearchScreen extends StatefulWidget {
  const _SmartSearchScreen({required this.initialText, required this.extract});
  final DraftExtractor? extract;
  final String initialText;

  @override
  State<_SmartSearchScreen> createState() => _SmartSearchScreenState();
}

class _SmartSearchScreenState extends State<_SmartSearchScreen> {
  late final _input = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initialText,
      selection: TextSelection.collapsed(offset: widget.initialText.length),
    ),
  );
  final _scroll = ScrollController();
  VenueSearchDraft? _draft;
  bool _busy = false;
  late bool _cloud = widget.extract != null;
  bool _slow = false;
  int _version = 0;
  String? _error;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _openMeasurement() async {
    final text = await openAk36(context);
    if (!mounted || text == null) return;
    setState(() {
      _cloud = true;
      _error = null;
    });
    _fillPlan(text);
  }

  void _fillPlan(String text) {
    FocusScope.of(context).unfocus();
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _scroll.jumpTo(0);
  }

  Future<void> _analyze({bool simulateOutage = false}) async {
    if (_busy || _input.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    final text = _input.text;
    final version = ++_version;
    final animate = !MediaQuery.disableAnimationsOf(context);
    _scroll.jumpTo(0);
    setState(() {
      _busy = true;
      _error = null;
      _slow = false;
    });
    try {
      final VenueSearchDraft result;
      if (_cloud) {
        // Exercise the same recovery path without presenting consent or sending text.
        if (kDebugMode && simulateOutage) {
          throw const SearchIssue(
            'Kesinti denemesi · Gemini’ye ulaşılamıyor. Metnin gönderilmedi.',
          );
        }
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: const Text('Gemini ile taslak hazırla'),
            content: const Text(
              'Plan metnin Google Gemini’ye gönderilecek. Ücretsiz hizmette metin model geliştirmede kullanılabilir. Bu özellik 18 yaş ve üzeri içindir. Yalnızca kurgusal, kişisel bilgi içermeyen bir plan gönder.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Vazgeç'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('18 yaşını doldurdum, gönder'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        _timer = Timer(const Duration(seconds: 5), () {
          if (mounted && version == _version) {
            setState(() => _slow = true);
          }
        });
        result = await widget.extract!(text, version).timeout(
          const Duration(seconds: 30),
        );
      } else {
        result = parseLocalSearch(text, now: DateTime.now());
        if (animate) {
          await Future<void>.delayed(const Duration(milliseconds: 720));
        }
      }
      if (mounted && version == _version && _input.text == text) {
        setState(() => _draft = result);
      }
    } catch (error) {
      if (mounted && version == _version) {
        setState(
          () => _error = switch (error) {
            SearchIssue issue => issue.message,
            TimeoutException() => 'Yanıt gecikti. Planın korunuyor.',
            _ => 'Taslak hazırlanamadı. Planın korunuyor.',
          },
        );
      }
    } finally {
      if (mounted && version == _version) {
        _timer?.cancel();
        setState(() => _busy = false);
      }
    }
  }

  void _local() {
    _timer?.cancel();
    setState(() {
      _version++;
      _cloud = false;
      _busy = false;
      _error = null;
    });
  }

  Future<void> _transfer(VenueSearchDraft draft) async {
    if (draft.outsideIzmit) return;
    if (draft.unfilteredRequests.isNotEmpty) {
      final accepted = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: CelebrationTheme.cream,
        builder: (_) => _TransferReview(draft: draft),
      );
      if (!mounted || accepted != true || _draft != draft) return;
    }
    Navigator.pop<_Transfer>(context, (draft: draft, text: _input.text));
  }

  void _edit() {
    setState(() => _draft = null);
    _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final editing = draft == null;
    final session = context.watch<AuthSessionController?>();
    final needsLogin =
        _cloud && session != null && session.signedInUserId == null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      appBar: AppBar(
        leading: !editing ? BackButton(onPressed: _edit) : null,
        titleSpacing: 0,
        title: const Text('Akıllı arama'),
        actions: [
          if (kDebugMode &&
              const bool.fromEnvironment('AK36') &&
              widget.extract != null &&
              editing &&
              !_busy)
            TextButton(onPressed: _openMeasurement, child: const Text('Ölçüm')),
          Container(
            margin: const EdgeInsets.only(right: 16),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: CelebrationTheme.peach,
              borderRadius: BorderRadius.circular(32),
            ),
            child: Text(
              _cloud ? 'Gemini' : 'Cihazda',
              style: const TextStyle(
                color: CelebrationTheme.berry,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    controller: _scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (editing) ...[
                          const _SearchHeading(),
                          const SizedBox(height: 10),
                          const Text(
                            'Planını kendi cümlelerinle anlat. İzmit’teki mekânlar için filtreleri birlikte hazırlayalım.',
                            style: TextStyle(
                              color: CelebrationTheme.muted,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (widget.extract != null && !_busy) ...[
                            SegmentedButton<bool>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: false,
                                  icon: Icon(
                                    Icons.phone_android_outlined,
                                    size: 17,
                                  ),
                                  label: Text('Cihazda'),
                                ),
                                ButtonSegment(
                                  value: true,
                                  icon: Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 17,
                                  ),
                                  label: Text('Gemini'),
                                ),
                              ],
                              selected: {_cloud},
                              onSelectionChanged: (values) => setState(() {
                                _cloud = values.single;
                                _error = null;
                              }),
                            ),
                            const SizedBox(height: 14),
                          ],
                          _Composer(controller: _input, busy: _busy),
                          if (kDebugMode &&
                              const bool.fromEnvironment('AK36') &&
                              _cloud &&
                              !_busy &&
                              _error == null)
                            ValueListenableBuilder(
                              valueListenable: _input,
                              builder: (_, value, _) => TextButton.icon(
                                onPressed: value.text.trim().isEmpty
                                    ? null
                                    : () => _analyze(simulateOutage: true),
                                icon: const Icon(
                                  Icons.cloud_off_outlined,
                                  size: 18,
                                ),
                                label: const Text('Göndermeden kesintiyi dene'),
                              ),
                            ),
                          if (_error case final message? when !needsLogin) ...[
                            const SizedBox(height: 10),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                message,
                                style: const TextStyle(
                                  color: CelebrationTheme.berry,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _local,
                              child: const Text('Cihazda devam et'),
                            ),
                          ],
                          if (_slow && _busy)
                            TextButton(
                              onPressed: _local,
                              child: const Text('Beklemeden cihazda devam et'),
                            ),
                          const SizedBox(height: 16),
                          if (_busy)
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                'Arama ayrıntıları hazırlanıyor…',
                                textAlign: TextAlign.center,
                              ),
                            )
                          else ...[
                            Text(
                              'Bir örnekten başla',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 10),
                            ValueListenableBuilder(
                              valueListenable: _input,
                              builder: (_, value, _) => _ExamplePicker(
                                text: value.text,
                                cloud: _cloud,
                                onSelect: (plan) => _fillPlan(plan.request),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _cloud
                                  ? '18+ · Yalnızca kurgusal planlar kullan. Metnin onayınla Google Gemini’ye gönderilir.'
                                  : 'Planın cihazında işlenir. Yazdığın metin Gemini’ye gönderilmez.',
                              style: const TextStyle(
                                color: CelebrationTheme.muted,
                                fontSize: 12,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ] else ...[
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Planın',
                                style: CelebrationTheme.heading.copyWith(
                                  fontSize: 25,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _edit,
                                icon: const Icon(Icons.edit_outlined, size: 17),
                                label: const Text('Metni düzenle'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          _Request(text: _input.text.trim()),
                          const SizedBox(height: 16),
                          TweenAnimationBuilder<double>(
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 260),
                            tween: Tween(begin: 0, end: 1),
                            curve: Curves.easeOutCubic,
                            builder: (_, value, child) => Opacity(
                              opacity: value,
                              child: Transform.translate(
                                offset: Offset(0, 12 * (1 - value)),
                                child: child,
                              ),
                            ),
                            child: draft.outsideIzmit
                                ? const _OutsideNotice()
                                : _DraftCard(draft: draft),
                          ),
                          if (!draft.outsideIzmit && draft.hasDetails)
                            const Padding(
                              padding: EdgeInsets.only(top: 14),
                              child: Text(
                                'Arama İzmit’te yapılacak. Bilgileri filtrelerde kontrol edip değiştirebilirsin.',
                                style: TextStyle(
                                  color: CelebrationTheme.muted,
                                  height: 1.4,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                  child: editing && needsLogin && !_busy
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Gemini için giriş yap. Cihazda arama için giriş gerekmez.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: CelebrationTheme.muted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            SessionPanel(
                              controller: session,
                              showSignOut: false,
                            ),
                            TextButton(
                              onPressed: _local,
                              child: const Text('Cihazda devam et'),
                            ),
                          ],
                        )
                      : editing
                      ? ValueListenableBuilder(
                          valueListenable: _input,
                          builder: (_, value, _) => FilledButton.icon(
                            onPressed: _busy || value.text.trim().isEmpty
                                ? null
                                : _analyze,
                            icon: _busy && !reduceMotion
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 19,
                                  ),
                            label: Text(
                              _busy
                                  ? 'Hazırlanıyor…'
                                  : _cloud
                                  ? 'Gemini ile hazırla'
                                  : 'Taslağı hazırla',
                            ),
                          ),
                        )
                      : FilledButton(
                          onPressed: draft.outsideIzmit
                              ? null
                              : () => _transfer(draft),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                child: Text(
                                  !draft.outsideIzmit &&
                                          draft.unfilteredRequests.isNotEmpty
                                      ? 'Aktarımı incele'
                                      : draft.hasDetails || draft.outsideIzmit
                                      ? 'Filtrelere aktar'
                                      : 'Filtreleri kendim doldurayım',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              const SizedBox(width: 9),
                              const Icon(Icons.arrow_forward_rounded, size: 19),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.busy});
  final TextEditingController controller;
  final bool busy;

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('search-description'),
    controller: controller,
    readOnly: busy,
    keyboardType: TextInputType.multiline,
    textCapitalization: TextCapitalization.sentences,
    minLines: 4,
    maxLines: 6,
    maxLength: 400,
    style: const TextStyle(fontSize: 15, height: 1.45),
    decoration: InputDecoration(
      labelText: 'Planın',
      floatingLabelBehavior: FloatingLabelBehavior.always,
      alignLabelWithHint: true,
      hintText: 'Cumartesi 20 kişilik bir kutlama için 14.00–16.00 arası yer arıyorum…',
      hintMaxLines: 4,
      hintStyle: const TextStyle(color: CelebrationTheme.muted, height: 1.45),
      contentPadding: const EdgeInsets.all(16),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: Color(0xFFDABFBC)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: CelebrationTheme.berry, width: 1.6),
      ),
      suffixIcon: ValueListenableBuilder(
        valueListenable: controller,
        builder: (_, value, _) => value.text.isEmpty || busy
            ? const SizedBox.shrink()
            : IconButton(
                tooltip: 'Metni temizle',
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: controller.clear,
              ),
      ),
    ),
  );
}

class _SearchHeading extends StatelessWidget {
  const _SearchHeading();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text.rich(
          const TextSpan(
            text: 'Nasıl bir yer\n',
            children: [
              TextSpan(
                text: 'arıyorsun?',
                style: TextStyle(
                  color: CelebrationTheme.berry,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
          style: CelebrationTheme.heading.copyWith(fontSize: 28),
        ),
      ),
      if (MediaQuery.textScalerOf(context).scale(14) < 19)
        const CustomPaint(size: Size(96, 73), painter: _MapIllustration()),
    ],
  );
}

class _ExamplePicker extends StatelessWidget {
  const _ExamplePicker({
    required this.text,
    required this.onSelect,
    required this.cloud,
  });
  final bool cloud;
  final String text;
  final ValueChanged<_Plan> onSelect;

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(13) > 15;
    return LayoutBuilder(
      builder: (context, box) {
        final wrap = large || box.maxWidth < (cloud ? 570 : 476);
        final children = [
          for (final option in _Plan.values)
            if (cloud || option != _Plan.evening)
              Semantics(
                button: true,
                selected: text == option.request,
                child: Material(
                  color: text == option.request
                      ? CelebrationTheme.ink
                      : Colors.white,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: text == option.request
                          ? CelebrationTheme.ink
                          : CelebrationTheme.line,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onSelect(option),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: wrap ? 14 : 6,
                      ),
                      alignment: wrap ? null : Alignment.center,
                      child: Text(
                        option.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: text == option.request
                              ? Colors.white
                              : CelebrationTheme.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        ];
        if (wrap) return Wrap(spacing: 8, runSpacing: 8, children: children);
        return Row(
          spacing: 8,
          children: [for (final child in children) Expanded(child: child)],
        );
      },
    );
  }
}

class _Request extends StatelessWidget {
  const _Request({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Icon(
        Icons.format_quote_rounded,
        size: 24,
        color: CelebrationTheme.berry,
      ),
      const SizedBox(width: 7),
      Expanded(
        child: Text(text, style: const TextStyle(fontSize: 14, height: 1.48)),
      ),
    ],
  );
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({required this.draft});
  final VenueSearchDraft draft;

  @override
  Widget build(BuildContext context) {
    String clock(int value) => "${value.toString().padLeft(2, '0')}:00";
    final date = draft.date;
    final hour = draft.startHour;
    final hours = draft.durationHours;
    final overnight = formatOvernightEnd(context, date, hour, hours);
    final time = [
      if (hour != null && hours != null && hour + hours < 24)
        '${clock(hour)} – ${clock(hour + hours)}'
      else ...[
        if (hour != null) clock(hour),
        if (hours != null) '$hours saat',
        if (hour == null && hours != null && !draft.timeNeedsReview)
          'Saat esnek',
      ],
    ].join(' · ');
    return Semantics(
      liveRegion: true,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    size: 21,
                    color: CelebrationTheme.berry,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Arama taslağın',
                      style: CelebrationTheme.heading.copyWith(
                        fontSize: 21,
                        letterSpacing: -.4,
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 22),
              if (draft.unfilteredRequests.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: _DraftLine(
                    Icons.info_outline_rounded,
                    'Bazı isteklerin filtrelere eklenemiyor. Aktarmadan önce inceleyebilirsin.',
                    warning: true,
                  ),
                ),
              for (final note in draft.notes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _DraftLine(
                    Icons.info_outline_rounded,
                    note,
                    warning: true,
                  ),
                ),
              if (!draft.hasDetails && !draft.timeNeedsReview)
                const Text(
                  'Henüz bir filtre bulamadım. Örneğin “yarın 12 kişi için 2 saat” yazabilir veya filtreleri kendin doldurabilirsin.',
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    if (date != null)
                      _DraftLine(
                        Icons.calendar_month_outlined,
                        MaterialLocalizations.of(context).formatFullDate(date),
                      )
                    else
                      const _DraftLine(
                        Icons.calendar_month_outlined,
                        'Tarihi filtrelerde seç',
                        warning: true,
                      ),
                    if (time.isNotEmpty)
                      _DraftLine(Icons.schedule_rounded, time),
                    if (overnight != null)
                      _DraftLine(Icons.nights_stay_outlined, overnight),
                    if (hours == null)
                      _DraftLine(
                        Icons.timer_outlined,
                        draft.timeNeedsReview
                            ? 'Saatleri tam saat olarak filtrelerde seç.'
                            : 'Süreyi filtrelerde ekle',
                        warning: true,
                      ),
                    if (draft.peopleCount case final count?)
                      _DraftLine(Icons.people_outline_rounded, '$count kişi')
                    else
                      const _DraftLine(
                        Icons.person_add_alt_rounded,
                        'Kişi sayısını filtrelerde ekle',
                        warning: true,
                      ),
                    if (draft.minBudgetKurus case final minimum?)
                      _DraftLine(
                        Icons.account_balance_wallet_outlined,
                        'En az ${formatVenuePrice(context, minimum)}',
                      ),
                    if (draft.maxBudgetKurus case final budget?)
                      _DraftLine(
                        Icons.account_balance_wallet_outlined,
                        'En çok ${formatVenuePrice(context, budget)}',
                      ),
                    if (draft.wantedServices.isNotEmpty)
                      _DraftLine(
                        Icons.room_service_outlined,
                        draft.wantedServices.map((s) => s.label).join(' · '),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DraftLine extends StatelessWidget {
  const _DraftLine(this.icon, this.text, {this.warning = false});
  final IconData icon;
  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        icon,
        size: 18,
        color: warning ? CelebrationTheme.amber : CelebrationTheme.muted,
      ),
      const SizedBox(width: 7),
      Flexible(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            height: 1.35,
            color: warning ? CelebrationTheme.amber : CelebrationTheme.ink,
          ),
        ),
      ),
    ],
  );
}

class _TransferReview extends StatelessWidget {
  const _TransferReview({required this.draft});
  final VenueSearchDraft draft;

  @override
  Widget build(BuildContext context) {
    final filters = draft.wantedServices
        .map((service) => service.label)
        .join(' · ');
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Filtrelere eklenmeyenler',
              style: CelebrationTheme.heading.copyWith(
                fontSize: 24,
                letterSpacing: -.6,
              ),
            ),
            const SizedBox(height: 16),
            for (final request in draft.unfilteredRequests)
              _RequestDetail(request: request),
            if (filters.isNotEmpty) ...[
              const Divider(height: 24),
              _DraftLine(
                Icons.check_circle_outline_rounded,
                'Aktarılacak hizmetler · $filters',
              ),
            ],
            const SizedBox(height: 14),
            const Text(
              'Aramada yalnızca taslaktaki filtreler kullanılacak.',
              style: TextStyle(color: CelebrationTheme.muted, height: 1.4),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                draft.hasDetails
                    ? 'Yalnızca filtreleri aktar'
                    : 'Filtreleri kendim doldurayım',
                textAlign: TextAlign.center,
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Taslağa dön'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RequestDetail extends StatelessWidget {
  const _RequestDetail({required this.request});
  final UnfilteredRequest request;

  @override
  Widget build(BuildContext context) {
    final (icon, title, message) = switch (request) {
      UnfilteredRequest.cake => (
        Icons.cake_outlined,
        'Pasta',
        'Uygulamadan pasta siparişi verilemiyor.',
      ),
      UnfilteredRequest.sound => (
        Icons.speaker_outlined,
        'Ses sistemi',
        'Rezervasyondan önce mekâna ses sistemi olup olmadığını sorabilirsin.',
      ),
      UnfilteredRequest.other => (
        Icons.notes_rounded,
        'Ek istekler',
        'Listelenmeyen isteklerin için mekâna danışabilirsin.',
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 19,
            backgroundColor: CelebrationTheme.peach,
            child: Icon(icon, color: CelebrationTheme.berry, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: CelebrationTheme.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OutsideNotice extends StatelessWidget {
  const _OutsideNotice();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.wrong_location_outlined,
              color: CelebrationTheme.amber,
              size: 26,
            ),
            const SizedBox(height: 10),
            Text(
              'Şimdilik İzmit’teyiz',
              style: CelebrationTheme.heading.copyWith(fontSize: 22),
            ),
            const SizedBox(height: 8),
            const Text(
              'Şu an yalnızca İzmit’teki mekânları arayabilirsin. Metni düzenleyip tekrar dene.',
              style: TextStyle(height: 1.45, color: CelebrationTheme.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A folded map, with the same four-point stars as the home ribbon.
class _MapIllustration extends CustomPainter {
  const _MapIllustration();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 112, size.height / 86);
    final fill = Paint();
    void panel(Path face, int color) =>
        canvas.drawPath(face..close(), fill..color = Color(color));
    panel(
      Path()
        ..moveTo(15, 36)
        ..lineTo(44, 29)
        ..lineTo(40, 68)
        ..lineTo(5, 78),
      0xFFFFD2BC,
    );
    panel(
      Path()
        ..moveTo(44, 29)
        ..lineTo(71, 39)
        ..lineTo(76, 80)
        ..lineTo(40, 68),
      0xFFF7A392,
    );
    panel(
      Path()
        ..moveTo(71, 39)
        ..lineTo(97, 30)
        ..lineTo(108, 70)
        ..lineTo(76, 80),
      0xFFFFDEC6,
    );
    final path = Path()
      ..moveTo(19, 64)
      ..cubicTo(30, 40, 50, 77, 83, 60)
      ..quadraticBezierTo(93, 52, 71, 53);
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..color = CelebrationTheme.berry;
    final route = path.computeMetrics().first;
    for (double d = 0; d < route.length; d += 7) {
      canvas.drawPath(route.extractPath(d, d + 2.6), ink);
    }
    canvas.drawCircle(
      const Offset(19, 64),
      3,
      fill..color = CelebrationTheme.berry,
    );
    canvas.drawOval(
      const Rect.fromLTWH(49, 51, 21, 5),
      fill..color = const Color(0x44AE3549),
    );
    final pin = Path()
      ..moveTo(59, 54)
      ..cubicTo(54, 47, 39, 35, 39, 23)
      ..cubicTo(39, -3, 79, -3, 79, 23)
      ..cubicTo(79, 35, 64, 47, 59, 54)
      ..close();
    canvas.drawPath(pin, fill..color = CelebrationTheme.berry);
    canvas.drawCircle(
      const Offset(59, 23),
      7,
      fill..color = CelebrationTheme.cream,
    );
    void star(double x, double y, double r) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x, y, x + r, y)
          ..quadraticBezierTo(x, y, x, y + r)
          ..quadraticBezierTo(x, y, x - r, y)
          ..quadraticBezierTo(x, y, x, y - r),
        fill..color = const Color(0xFFE88E42),
      );
    }

    star(21, 18, 10);
    star(92, 15, 7);
    star(102, 23, 3);
  }

  @override
  bool shouldRepaint(_MapIllustration oldDelegate) => false;
}
