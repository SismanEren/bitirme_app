import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import 'data/venue_catalog_repository.dart';
import 'venue_catalog_card.dart';
import 'data/venue_detail.dart';
import 'venue_detail_view_model.dart';
import 'venue_format.dart';
import 'venue_reviews_section.dart';
import 'venue_selection_preview_sheet.dart';

part 'venue_availability.dart';

class VenueDetailScreen extends StatelessWidget {
  const VenueDetailScreen({
    super.key,
    required this.venueId,
    required this.loadDetail,
    required this.loadCandidates,
    required this.loadReviews,
    required this.loadSelection,
    this.preview,
    this.accountStep,
  });

  final String venueId;
  final Future<VenueDetail?> Function(String) loadDetail;
  final Future<List<VenueCandidate>> Function(
    String,
    VenueCatalogFilter, {
    required Set<VenueSearchService> wantedServices,
  })
  loadCandidates;
  final Future<VenueSelectionPreview> Function(
    String,
    VenueCandidate,
    int,
    VenueBudget?,
    VenueServiceSelection,
  )
  loadSelection;
  final VenueReviewsLoader loadReviews;
  final VenueSearchPreview? preview;
  final VenueAccountStep? accountStep;

  @override
  Widget build(BuildContext context) {
    final search = preview;
    final peopleCount = search?.filter.peopleCount;
    return ChangeNotifierProvider(
      key: ValueKey((venueId, search)),
      create: (_) {
        final model = VenueDetailViewModel(
          () => loadDetail(venueId),
          search == null
              ? null
              : () => loadCandidates(
                  venueId,
                  search.filter,
                  wantedServices: search.wantedServices,
                ),
          previewSelection: peopleCount == null
              ? null
              : (candidate, services) => loadSelection(
                  venueId,
                  candidate,
                  peopleCount,
                  search?.filter.budget,
                  services,
                ),
        );
        unawaited(model.load());
        return model;
      },
      child: Provider<VenueAccountStep?>.value(
        value: accountStep,
        child: _VenueDetailBody(
          preview: search,
          loadReviews: loadReviews,
          availability: (detail) => VenueAvailability(
            venue: detail,
            loadCandidates: loadCandidates,
            loadSelection: loadSelection,
            accountStep: accountStep,
          ),
        ),
      ),
    );
  }
}

class _VenueDetailBody extends StatelessWidget {
  const _VenueDetailBody({
    required this.preview,
    required this.loadReviews,
    required this.availability,
  });

  final Widget Function(VenueDetail) availability;

  final VenueSearchPreview? preview;
  final VenueReviewsLoader loadReviews;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VenueDetailViewModel>();
    return Scaffold(
      appBar: model.status == VenueDetailStatus.ready
          ? null
          : AppBar(title: const Text('Mekân detayı')),
      body: SafeArea(
        top: model.status == VenueDetailStatus.ready,
        child: switch (model.status) {
          VenueDetailStatus.loading => const Center(
            child: BookingLoading('Mekân bilgileri yükleniyor'),
          ),
          VenueDetailStatus.unavailable => const CenteredNotice(
            'Mekân bulunamadı.',
          ),
          VenueDetailStatus.failed => CenteredNotice(
            'Mekân bilgileri yüklenemedi.',
            onRetry: model.load,
          ),
          VenueDetailStatus.ready => _VenueInformation(
            detail: model.detail!,
            preview: preview,
            loadReviews: loadReviews,
            availability: availability,
          ),
        },
      ),
    );
  }
}

class _VenueInformation extends StatelessWidget {
  const _VenueInformation({
    required this.detail,
    required this.preview,
    required this.loadReviews,
    required this.availability,
  });

  final Widget Function(VenueDetail) availability;
  final VenueDetail detail;
  final VenueSearchPreview? preview;
  final VenueReviewsLoader loadReviews;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Stack(
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 215,
                  child: VenueCover(detail.id),
                ),
                Positioned(
                  left: 14,
                  top: 14,
                  child: Material(
                    color: CelebrationTheme.cream,
                    shape: const CircleBorder(),
                    child: const BackButton(),
                  ),
                ),
                const Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: CelebrationTheme.cream,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                    ),
                    child: SizedBox(height: 20),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        color: CelebrationTheme.berry,
                        size: 17,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'İzmit, Kocaeli',
                        style: TextStyle(
                          color: CelebrationTheme.berry,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    detail.name,
                    style: CelebrationTheme.heading.copyWith(fontSize: 27),
                  ),
                  const SizedBox(height: 8),
                  Text(detail.description, style: type.bodyMedium),
                  if (preview == null && detail.sections.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event_available_outlined),
                        label: const Text('Müsaitlik kontrolü'),
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => Scaffold(
                              appBar: AppBar(title: Text(detail.name)),
                              body: SafeArea(
                                child: ListView(
                                  padding: const EdgeInsets.all(16),
                                  children: [availability(detail)],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (preview?.filter case (
                    eventTime: final time?,
                    peopleCount: final count?,
                    budget: _,
                  ))
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: CelebrationTheme.peach,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.calendar_today_outlined,
                                size: 19,
                                color: CelebrationTheme.berry,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '${MaterialLocalizations.of(context).formatMediumDate(DateTime.parse(time.date))} · ${time.durationHours} saat · $count kişi',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (preview case final search?) ...[
                    const SizedBox(height: 24),
                    Text('Uygun bölüm ve saatler', style: type.titleMedium),
                    const SizedBox(height: 8),
                    _VenueCandidates(preview: search, venueName: detail.name),
                  ],
                  const SizedBox(height: 24),
                  Text('Bölümler', style: type.titleMedium),
                  const SizedBox(height: 8),
                  if (detail.sections.isEmpty)
                    const Text('Henüz bölüm bilgisi yok.'),
                  for (final section in detail.sections)
                    Card(
                      key: ValueKey(section.id),
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(section.name),
                        subtitle: Text(switch (section.minPeople) {
                          final minimum? =>
                            '$minimum–${section.maxPeople} kişi',
                          null => 'En fazla ${section.maxPeople} kişi',
                        }),
                      ),
                    ),
                  const SizedBox(height: 24),
                  VenueReviewsSection(
                    key: ValueKey(detail.id),
                    venueId: detail.id,
                    loadReviews: loadReviews,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VenueCandidates extends StatelessWidget {
  const _VenueCandidates({required this.preview, required this.venueName});

  final VenueSearchPreview preview;
  final String venueName;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VenueDetailViewModel>();
    final candidates = model.candidates;
    final previewUnavailable =
        preview.sectionId != null &&
        preview.startHour != null &&
        !candidates.any(
          (candidate) =>
              candidate.sectionId == preview.sectionId &&
              candidate.startHour == preview.startHour,
        );

    return switch (model.candidateStatus) {
      VenueCandidateStatus.loading => const BookingLoading(
        'Uygun saatler yükleniyor',
      ),
      VenueCandidateStatus.pastStart => const BookingNotice(
        'Aramadaki başlangıç saati geçti.',
      ),
      VenueCandidateStatus.failed => BookingNotice(
        'Uygun saatler yüklenemedi.',
        onRetry: model.loadCandidates,
        actionLabel: 'Saatleri tekrar yükle',
      ),
      VenueCandidateStatus.ready => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (previewUnavailable)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Aramada gösterilen bölüm ve saat artık uygun değil.',
              ),
            ),
          if (candidates.isEmpty)
            const Text('Bu aramaya uyan güncel bölüm ve saat bulunamadı.'),
          for (final candidate in candidates)
            _VenueCandidateCard(
              candidate: candidate,
              wantedServices: preview.wantedServices,
              venueName: venueName,
              previewSelection: model.previewSelection,
            ),
        ],
      ),
    };
  }
}

class _VenueCandidateCard extends StatelessWidget {
  const _VenueCandidateCard({
    required this.candidate,
    required this.wantedServices,
    required this.venueName,
    required this.previewSelection,
    this.afterSelection,
  });
  final VoidCallback? afterSelection;

  final VenueCandidate candidate;
  final Set<VenueSearchService> wantedServices;
  final String venueName;
  final Future<VenueSelectionPreview> Function(
    VenueCandidate,
    VenueServiceSelection,
  )?
  previewSelection;

  @override
  Widget build(BuildContext context) {
    final price = candidate.sectionPriceKurus;
    final start = formatVenueDateTime(context, candidate.localStart);
    final end = formatVenueDateTime(context, candidate.localEnd);
    final cleaning = formatVenueDateTime(context, candidate.localCleaningEnd);
    final type = Theme.of(context).textTheme;
    final estimate = candidate.previewTotalKurus;
    final included = wantedServices.difference(
      candidate.missingServices.toSet(),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: BookingPanel(
        children: [
          Text(
            candidate.sectionName,
            style: CelebrationTheme.heading.copyWith(
              fontSize: 22,
              letterSpacing: -.5,
            ),
          ),
          const SizedBox(height: 8),
          BookingLine(
            Icons.schedule_rounded,
            '$start – $end',
            tone: CelebrationTheme.ink,
            strong: true,
          ),
          BookingLine(
            Icons.cleaning_services_outlined,
            'Temizlik bitişi $cleaning',
          ),
          if (included.isNotEmpty)
            BookingLine(
              Icons.check_circle_outline,
              'Mevcut hizmetler · ${included.map((s) => s.label).join(', ')}',
              tone: CelebrationTheme.sage,
            ),
          if (candidate.missingServices.isNotEmpty)
            BookingLine(
              Icons.info_outline,
              'Eksik hizmetler · ${candidate.missingServices.map((s) => s.label).join(', ')}',
              tone: CelebrationTheme.amber,
            ),
          const Divider(height: 24),
          Text(
            price == null
                ? 'Bölüm ücreti henüz tanımlanmadı.'
                : 'Bölüm ücreti ${formatVenuePrice(context, price)}',
            style: type.bodyMedium,
          ),
          if (estimate != null) ...[
            const SizedBox(height: 4),
            Text(
              'Arama tahmini ${formatVenuePrice(context, estimate)}',
              style: type.titleMedium?.copyWith(
                color: CelebrationTheme.berry,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
          if (wantedServices.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'İstediğin paket ve hizmetleri sonraki adımda seçebilirsin.',
                style: TextStyle(color: CelebrationTheme.muted, fontSize: 13),
              ),
            ),
          if (previewSelection case final select?) ...[
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () async {
                final accountStep = context.read<VenueAccountStep?>();
                await showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  backgroundColor: CelebrationTheme.cream,
                  builder: (_) => VenueSelectionPreviewSheet(
                    venueName: venueName,
                    searchEstimate: estimate == null || wantedServices.isEmpty
                        ? null
                        : (
                            totalKurus: estimate,
                            included: included,
                            missing: candidate.missingServices,
                          ),
                    load: (services) => select(candidate, services),
                    accountStep: accountStep,
                  ),
                );
                if (context.mounted &&
                    ModalRoute.of(context)?.isCurrent != false) {
                  afterSelection?.call();
                }
              },
              child: const Text('Seç ve ücreti kontrol et'),
            ),
          ],
        ],
      ),
    );
  }
}
