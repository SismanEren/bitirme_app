import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import 'data/venue_detail.dart';
import 'venue_format.dart';

typedef VenueBookingPlan = ({
  String venueName,
  VenueSelectionPreview preview,
  VenueServiceSelection selection,
});

class VenueSelectionSummary extends StatelessWidget {
  const VenueSelectionSummary(this.plan, {super.key});

  final VenueBookingPlan plan;

  void _showDetails(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: CelebrationTheme.cream,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Seçim ayrıntıları',
                      style: CelebrationTheme.heading.copyWith(fontSize: 24),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Ayrıntıları kapat',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Text(
                plan.venueName,
                style: const TextStyle(
                  color: CelebrationTheme.berry,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              VenueSelectionDetails(
                preview: plan.preview,
                selection: plan.selection,
                snapshot: true,
              ),
              const SizedBox(height: 10),
              const BookingLine(
                Icons.info_outline,
                'Bu saat henüz sana ayrılmadı. Onaydan önce fiyat ve uygunluk tekrar kontrol edilecek.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = plan.preview;
    final amount = formatVenuePrice(context, preview.totalKurus);
    final start = formatVenueDateTime(context, preview.candidate.localStart);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      clipBehavior: Clip.antiAlias,
      color: CelebrationTheme.peach,
      child: InkWell(
        onTap: () => _showDetails(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.event_note_rounded,
                    color: CelebrationTheme.berry,
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      plan.venueName,
                      style: CelebrationTheme.heading.copyWith(
                        fontSize: 20,
                        letterSpacing: -.4,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.keyboard_arrow_up_rounded,
                    color: CelebrationTheme.berry,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 2,
                children: [
                  Text(start),
                  Text(
                    '${preview.peopleCount} kişi · $amount',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'Bu saat henüz sana ayrılmadı.',
                    style: TextStyle(
                      fontSize: 13,
                      color: CelebrationTheme.muted,
                    ),
                  ),
                  Text(
                    'Seçimini incele',
                    style: TextStyle(
                      fontSize: 13,
                      color: CelebrationTheme.berry,
                      fontWeight: FontWeight.w700,
                    ),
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

class VenueSelectionDetails extends StatelessWidget {
  const VenueSelectionDetails({
    super.key,
    required this.preview,
    required this.selection,
    this.showTotal = true,
    this.snapshot = false,
  });
  final bool showTotal;
  final bool snapshot;

  final VenueSelectionPreview preview;
  final VenueServiceSelection selection;

  @override
  Widget build(BuildContext context) {
    final candidate = preview.candidate;
    final start = formatVenueDateTime(context, candidate.localStart);
    final end = formatVenueDateTime(context, candidate.localEnd);
    final cleaning = formatVenueDateTime(context, candidate.localCleaningEnd);
    final price = formatVenuePrice(context, candidate.sectionPriceKurus!);
    final type = Theme.of(context).textTheme;

    return BookingPanel(
      children: [
        Text(candidate.sectionName, style: type.titleMedium),
        BookingLine(Icons.people_outline, '${preview.peopleCount} kişi'),
        BookingLine(Icons.schedule_rounded, 'Etkinlik $start – $end'),
        BookingLine(
          Icons.cleaning_services_outlined,
          'Temizlik bitişi $cleaning',
        ),
        const Divider(height: 22),
        Text(
          snapshot ? 'Bölüm ücreti $price' : 'Güncel bölüm ücreti $price',
          style: type.titleSmall,
        ),
        for (final package in preview.mealPackages)
          if (package.id == selection.mealPackageId)
            BookingLine(Icons.restaurant_rounded, package.name),
        if (preview.mealPriceKurus case final mealPrice?)
          Text(
            'Yemek ${preview.peopleCount} kişi × '
            '${formatVenuePrice(context, preview.mealUnitPriceKurus!)} = '
            '${formatVenuePrice(context, mealPrice)}',
          ),
        for (final service in preview.extraServices)
          if (selection.extraServiceIds.contains(service.id))
            BookingLine(
              Icons.check_circle_outline,
              '${service.name} ${formatVenuePrice(context, service.priceKurus)}',
              tone: CelebrationTheme.sage,
            ),
        if (showTotal) ...[
          const Divider(height: 20),
          VenueSelectionTotal(preview),
        ],
      ],
    );
  }
}

class VenueSelectionTotal extends StatelessWidget {
  const VenueSelectionTotal(this.preview, {super.key});
  final VenueSelectionPreview preview;
  @override
  Widget build(BuildContext context) {
    final difference = preview.budgetDifferenceKurus;
    final budget = switch (preview.budgetComparison) {
      VenueBudgetComparison.noBudget => null,
      VenueBudgetComparison.within => 'Arama bütçesi içinde.',
      VenueBudgetComparison.aboveMax =>
        'Arama bütçesini ${formatVenuePrice(context, difference!)} aşıyor.',
      VenueBudgetComparison.belowMin =>
        'Alt bütçe sınırının ${formatVenuePrice(context, difference!)} altında.',
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BookingTotal(formatVenuePrice(context, preview.totalKurus)),
        if (budget != null)
          BookingLine(
            Icons.account_balance_wallet_outlined,
            budget,
            tone: preview.budgetComparison == VenueBudgetComparison.within
                ? CelebrationTheme.sage
                : CelebrationTheme.amber,
            strong: true,
          ),
      ],
    );
  }
}
