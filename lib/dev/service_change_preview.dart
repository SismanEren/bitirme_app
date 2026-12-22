import 'package:flutter/material.dart';

import '../design/celebration_theme.dart';
import '../features/venues/data/venue_catalog_repository.dart';
import '../features/venues/data/venue_detail.dart';
import '../features/venues/venue_selection_preview_sheet.dart';

// Each opening has its own local availability. No booking account or API.
class ServiceChangePreview extends StatelessWidget {
  const ServiceChangePreview({super.key});

  void _open(BuildContext context) {
    final day = DateTime.now().toUtc().add(const Duration(days: 7, hours: 3));
    final local = DateTime.utc(day.year, day.month, day.day, 14);
    final start = local.subtract(const Duration(hours: 3));
    final section = VenueCandidate(
      sectionId: 'sample',
      sectionName: 'Örnek salon',
      startHour: 14,
      startsAt: start,
      endsAt: start.add(const Duration(hours: 2)),
      localStart: local,
      localEnd: local.add(const Duration(hours: 2)),
      localCleaningEnd: local.add(const Duration(hours: 3)),
      sectionPriceKurus: 140000,
    );
    const decoration = VenueExtraService(
      id: 'decoration',
      name: 'Süsleme',
      description: 'Masa ve salon süslemesi',
      priceKurus: 60000,
    );
    const photo = VenueExtraService(
      id: 'photo',
      name: 'Fotoğraf',
      description:
          'Denemek için iki hizmeti de seç. Fotoğraf bu sırada kapanacak.',
      priceKurus: 100000,
    );
    bool closed = false;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: CelebrationTheme.cream,
      builder: (_) => VenueSelectionPreviewSheet(
        venueName: 'Deneme · Gerçek rezervasyon oluşturulmaz.',
        load: (selection) async {
          final ids = selection.extraServiceIds;
          if (ids.contains(photo.id) &&
              (closed || ids.contains(decoration.id))) {
            closed = true;
            throw VenueSelectionProblem.extraServiceUnavailable;
          }
          final services = [decoration, if (!closed) photo];
          return VenueSelectionPreview(
            candidate: section,
            peopleCount: 20,
            budgetComparison: VenueBudgetComparison.noBudget,
            mealPackages: const [],
            extraServices: services,
            totalKurus: services
                .where((s) => ids.contains(s.id))
                .fold<int>(
                  section.sectionPriceKurus!,
                  (sum, s) => sum + s.priceKurus,
                ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.event_busy_outlined, size: 20),
    label: const Text('Hizmet değişimini dene'),
    onPressed: () => _open(context),
  );
}
