import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import '../../dev/ak37_screen.dart';
import 'data/venue_catalog_repository.dart';
import 'data/gemini_search.dart';
import 'smart_search_screen.dart';
import 'venue_catalog_card.dart';
import 'venue_catalog_filter_form.dart';
import 'venue_catalog_view_model.dart';
import 'venue_format.dart';

class VenueCatalogScreen extends StatelessWidget {
  const VenueCatalogScreen({
    super.key,
    required this.loadVenues,
    this.accountPanel,
    this.onOpenVenue,
    this.extract,
  });

  final VenueCatalogLoader loadVenues;
  final DraftExtractor? extract;
  final Widget? accountPanel;
  final void Function(String venueId, VenueSearchPreview? preview)? onOpenVenue;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) {
        final model = VenueCatalogViewModel(loadVenues, extract: extract);
        unawaited(model.load());
        return model;
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: _CatalogHeader(
                      account: accountPanel,
                      load: loadVenues,
                    ),
                  ),
                  const SliverToBoxAdapter(child: _FilterSummary()),
                  const SliverToBoxAdapter(child: _VenueSortControl()),
                  Builder(
                    builder: (context) => _VenueList(
                      onOpenVenue: onOpenVenue,
                      onEdit: () => _showFilters(context),
                    ),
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

class _CatalogHeader extends StatelessWidget {
  const _CatalogHeader({required this.account, required this.load});
  final VenueCatalogLoader load;
  final Widget? account;

  void _openAccount(BuildContext context, Widget panel) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: CelebrationTheme.cream,
        barrierColor: CelebrationTheme.ink.withValues(alpha: .42),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
        clipBehavior: Clip.antiAlias,
        sheetAnimationStyle: reduceMotion
            ? AnimationStyle.noAnimation
            : const AnimationStyle(
                duration: Duration(milliseconds: 360),
                reverseDuration: Duration(milliseconds: 240),
              ),
        builder: (context) {
          final content = SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Hesabım', style: CelebrationTheme.heading),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Menüyü kapat',
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xfff5eae5),
                          foregroundColor: CelebrationTheme.ink,
                        ),
                        icon: const Icon(Icons.close_rounded, size: 21),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  panel,
                ],
              ),
            ),
          );
          if (reduceMotion) return content;
          final progress = ModalRoute.of(context)!.animation!.drive(
            CurveTween(
              curve: const Interval(.12, 1, curve: Curves.easeOutCubic),
            ),
          );
          return FadeTransition(
            opacity: progress,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, .06),
                end: Offset.zero,
              ).animate(progress),
              child: content,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select(
      (VenueCatalogViewModel m) => m.status == VenueCatalogStatus.loading,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(19, 4, 12, 13),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 18,
                color: CelebrationTheme.berry,
              ),
              const SizedBox(width: 4),
              const Expanded(
                child: Text(
                  'İzmit, Kocaeli',
                  style: TextStyle(
                    color: CelebrationTheme.berry,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (kDebugMode &&
                  const bool.fromEnvironment('AK37') &&
                  const String.fromEnvironment('SUPABASE_URL') ==
                      'https://zrujpncyhcijzmkdqylp.supabase.co')
                IconButton(
                  tooltip: 'Arama hızı',
                  icon: const Icon(Icons.speed_rounded),
                  onPressed: loading
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => Ak37Screen(
                              load: load,
                              resultSliver: const _VenueList(),
                            ),
                          ),
                        ),
                ),
              IconButton(
                tooltip: 'Mekân listesini yenile',
                onPressed: loading
                    ? null
                    : context.read<VenueCatalogViewModel>().retry,
                icon: const Icon(Icons.refresh_rounded, size: 22),
              ),
              if (account case final panel?)
                IconButton(
                  tooltip: 'Hesabım',
                  onPressed: () => _openAccount(context, panel),
                  icon: const Icon(Icons.account_circle_outlined),
                ),
            ],
          ),
          const Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: 'Her planın\n',
                    children: [
                      TextSpan(
                        text: 'bir yeri var.',
                        style: TextStyle(
                          color: CelebrationTheme.berry,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                  style: CelebrationTheme.heading,
                  semanticsLabel: 'Her planın bir yeri var.',
                ),
              ),
              CustomPaint(size: Size(67, 53), painter: CelebrationRibbon()),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _showFilters(BuildContext context, {bool smart = false}) async {
  final model = context.read<VenueCatalogViewModel>();
  final draft = smart ? await showSmartSearch(context) : null;
  if (!context.mounted || (smart && draft == null)) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: CelebrationTheme.cream,
    builder: (_) => ChangeNotifierProvider.value(
      value: model,
      child: VenueCatalogFilterForm(initialDraft: draft),
    ),
  );
}

class _FilterSummary extends StatelessWidget {
  const _FilterSummary();

  String _when(BuildContext context, VenueEventTime time) {
    final date = MaterialLocalizations.of(context)
        .formatMediumDate(DateTime.parse(time.date));
    final hour = time.startHour;
    final duration = time.durationHours;
    String at(int h) => "${h.toString().padLeft(2, '0')}:00";
    if (hour == null) return '$date · $duration saat';
    return hour + duration < 24
        ? '$date · ${at(hour)} – ${at(hour + duration)}'
        : '$date · ${at(hour)} · $duration saat';
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VenueCatalogViewModel>();
    final filter = model.filter;
    final event = filter.eventTime;
    final people = filter.peopleCount;
    final summary = [
      if (people != null) '$people kişi',
      for (final s in model.wantedServices) s.label,
      if (filter.budget?.minKurus case final min?)
        'En az ${formatVenuePrice(context, min)}',
      if (filter.budget?.maxKurus case final max?)
        'En çok ${formatVenuePrice(context, max)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 17),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('venue-filters'),
            onTap: () => _showFilters(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  Icon(
                    event == null
                        ? Icons.search_rounded
                        : Icons.calendar_today_outlined,
                    color: CelebrationTheme.berry,
                    size: 21,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          event != null
                              ? _when(context, event)
                              : people == null
                              ? 'Mekân ara'
                              : '$people kişi için sonuçlar',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          event == null
                              ? (people == null
                                    ? 'Tarih, kişi sayısı ve hizmetler'
                                    : 'Filtreleri düzenle')
                              : summary.join(' · '),
                          style: const TextStyle(
                            fontSize: 13,
                            color: CelebrationTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 7),
                  const CircleAvatar(
                    radius: 20,
                    backgroundColor: CelebrationTheme.peach,
                    child: Icon(
                      Icons.tune_rounded,
                      color: CelebrationTheme.berry,
                      size: 21,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(17, 8, 17, 0),
          child: SmartSearchEntry(
            key: const ValueKey('smart-search'),
            onTap: () => _showFilters(context, smart: true),
          ),
        ),
      ],
    );
  }
}

class _VenueSortControl extends StatelessWidget {
  const _VenueSortControl();

  Future<void> _choose(
    BuildContext context,
    VenueCatalogViewModel model,
  ) async {
    final selected = model.sort;
    final dated = model.filter.eventTime != null;
    final choice = await showModalBottomSheet<VenueCatalogSort>(
      context: context,
      backgroundColor: CelebrationTheme.cream,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Sıralama',
                      style: CelebrationTheme.heading.copyWith(fontSize: 27),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Sıralamayı kapat',
                    icon: const Icon(Icons.close_rounded, size: 21),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final sort in VenueCatalogSort.values)
                _SortOption(
                  sort: sort,
                  selected: sort == selected,
                  enabled: dated || !sort.requiresDatedSearch,
                ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || choice == null || choice == model.sort) return;
    await model.changeSort(choice);
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VenueCatalogViewModel>();
    final ready = model.status == VenueCatalogStatus.ready;
    final mixed =
        ready &&
        model.wantedServices.isNotEmpty &&
        model.venues.any((v) => v.missingServices.isNotEmpty) &&
        model.venues.any((v) => v.missingServices.isEmpty);
    return Padding(
      padding: const EdgeInsets.fromLTRB(19, 6, 17, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  ready ? '${model.venues.length} mekân' : 'Mekânlar',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: Tooltip(
                  message: 'Sırala',
                  child: TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: CelebrationTheme.peach,
                      foregroundColor: CelebrationTheme.berry,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    onPressed: () => _choose(context, model),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.swap_vert_rounded, size: 18),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            model.sort.label,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 3),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (mixed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10, top: 3),
              child: Text(
                model.sort.requiresDatedSearch
                    ? 'Önce tam eşleşmeler gelir. Fiyatlar her grupta ayrı sıralanır.'
                    : 'Önce tam eşleşmeler gelir. Alternatifler kendi içinde sıralanır.',
                style: const TextStyle(
                  color: CelebrationTheme.muted,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SortOption extends StatelessWidget {
  const _SortOption({
    required this.sort,
    required this.selected,
    required this.enabled,
  });

  final VenueCatalogSort sort;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final (icon, hint) = switch (sort) {
      VenueCatalogSort.recommended => (
        Icons.auto_awesome_outlined,
        'Puanı ve değerlendirme sayısını birlikte dikkate alır.',
      ),
      VenueCatalogSort.priceAscending => (
        Icons.trending_up_rounded,
        'En düşük tutar önce',
      ),
      VenueCatalogSort.priceDescending => (
        Icons.trending_down_rounded,
        'En yüksek tutar önce',
      ),
      VenueCatalogSort.rating => (
        Icons.star_outline_rounded,
        'Ortalama puanı en yüksek olanlar önce',
      ),
      VenueCatalogSort.reviewCount => (
        Icons.reviews_outlined,
        'En çok değerlendirme alanlar önce',
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? CelebrationTheme.peach : Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          enabled: enabled,
          selected: selected,
          selectedColor: CelebrationTheme.berry,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 2,
          ),
          horizontalTitleGap: 10,
          minLeadingWidth: 22,
          leading: Icon(icon, size: 21),
          title: Text(
            enabled ? sort.label : '${sort.label} (tarih gerekli)',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
          subtitle: enabled
              ? Text(
                  hint,
                  style: const TextStyle(
                    color: CelebrationTheme.muted,
                    fontSize: 13,
                    height: 1.35,
                  ),
                )
              : null,
          trailing: selected
              ? const Icon(Icons.check_circle_rounded, size: 22)
              : null,
          onTap: enabled ? () => Navigator.pop(context, sort) : null,
        ),
      ),
    );
  }
}

class _SearchFeedback extends StatelessWidget {
  const _SearchFeedback({
    required this.message,
    required this.onEdit,
    this.partial = false,
  });

  final String message;
  final VoidCallback? onEdit;
  final bool partial;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Card(
        margin: const EdgeInsets.fromLTRB(17, 0, 17, 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: CelebrationTheme.peach,
                    foregroundColor: CelebrationTheme.berry,
                    child: Icon(
                      partial ? Icons.tune_rounded : Icons.search_off_rounded,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      partial ? 'Tam eşleşme yok' : 'Sonuç bulunamadı',
                      style: CelebrationTheme.heading.copyWith(
                        fontSize: 22,
                        letterSpacing: -.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                message,
                style: const TextStyle(
                  color: CelebrationTheme.muted,
                  height: 1.4,
                ),
              ),
              if (onEdit != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: onEdit,
                  child: const Text('Filtreleri düzenle'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _VenueList extends StatelessWidget {
  const _VenueList({this.onOpenVenue, this.onEdit});
  final VoidCallback? onEdit;

  final void Function(String venueId, VenueSearchPreview? preview)? onOpenVenue;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VenueCatalogViewModel>();
    return switch (model.status) {
      VenueCatalogStatus.loading => const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: BookingLoading('Mekânlar yükleniyor')),
      ),
      VenueCatalogStatus.failed => SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: BookingNotice('Mekânlar yüklenemedi.', onRetry: model.retry),
          ),
        ),
      ),
      VenueCatalogStatus.pastStart => const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Etkinlik başlangıcı gelecekte olmalı.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
      VenueCatalogStatus.ready when model.venues.isEmpty => SliverToBoxAdapter(
        child: _SearchFeedback(
          message: model.wantedServices.isNotEmpty
              ? 'Başka bir saat deneyebilir veya seçtiğin hizmetleri gözden geçirebilirsin.'
              : switch (model.filter) {
                  (eventTime: _?, peopleCount: _, budget: _?) =>
                    'Bu tarih, saat ve bütçeye uygun mekân bulunamadı.',
                  (
                    eventTime: (startHour: null, date: _, durationHours: _),
                    peopleCount: _,
                    budget: null,
                  ) =>
                    'Bu tarihte seçilen süreye uygun mekân bulunamadı.',
                  (eventTime: _?, peopleCount: _, budget: null) =>
                    'Bu tarih ve saatte uygun mekân bulunamadı.',
                  (eventTime: null, peopleCount: _?, budget: _) =>
                    'Bu kişi sayısına uygun mekân bulunamadı.',
                  _ => 'İzmit’te listelenecek mekân yok.',
                },
          onEdit:
              model.filter.peopleCount == null && model.filter.eventTime == null
              ? null
              : onEdit,
        ),
      ),
      VenueCatalogStatus.ready => SliverList.builder(
        itemCount: model.venues.length,
        itemBuilder: (_, index) {
          final venue = model.venues[index];
          final alternative = venue.missingServices.isNotEmpty;
          final showHeading =
              model.wantedServices.isNotEmpty &&
              (index == 0 ||
                  model.venues[index - 1].missingServices.isNotEmpty !=
                      alternative);
          final tile = VenueCatalogCard(
            key: ValueKey(venue.id),
            venue: venue,
            services: model.wantedServices,
            dated: model.filter.eventTime != null,
            onTap: onOpenVenue == null
                ? null
                : () {
                    final filter = model.filter;
                    onOpenVenue!(
                      venue.id,
                      filter.eventTime == null
                          ? null
                          : (
                              filter: filter,
                              wantedServices: model.wantedServices,
                              sectionId: venue.sectionId,
                              startHour: venue.startHour,
                            ),
                    );
                  },
          );
          if (!showHeading) return tile;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (alternative &&
                  index == 0 &&
                  model.venues.every((v) => v.missingServices.isNotEmpty))
                _SearchFeedback(
                  message: 'Tüm hizmetleri sunan bir yer bulamadık. Aşağıdaki fiyatlara eksik hizmetler dahil değil.',
                  partial: true,
                  onEdit: onEdit,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(19, 0, 16, 10),
                child: Text(
                  alternative ? 'Alternatifler' : 'Tam eşleşmeler',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              tile,
            ],
          );
        },
      ),
    };
  }
}
