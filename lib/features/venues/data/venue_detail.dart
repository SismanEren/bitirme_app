import 'venue_search_service.dart';

class VenueDetail {
  const VenueDetail({
    required this.id,
    required this.name,
    required this.description,
    required this.sections,
  });

  factory VenueDetail.fromJson(Map<String, dynamic> row) {
    return VenueDetail(
      id: row['venue_id'] as String,
      name: row['name'] as String,
      description: row['description'] as String,
      sections: [
        for (final section in row['sections'] as List<dynamic>)
          VenueSection.fromJson(section as Map<String, dynamic>),
      ],
    );
  }

  final String id;
  final String name;
  final String description;
  final List<VenueSection> sections;
}

class VenueSection {
  const VenueSection({
    required this.id,
    required this.name,
    required this.maxPeople,
    this.minPeople,
  });

  factory VenueSection.fromJson(Map<String, dynamic> row) {
    return VenueSection(
      id: row['section_id'] as String,
      name: row['name'] as String,
      minPeople: row['min_people'] as int?,
      maxPeople: row['max_people'] as int,
    );
  }

  final String id;
  final String name;
  final int? minPeople;
  final int maxPeople;
}

class VenueCandidate {
  const VenueCandidate({
    required this.sectionId,
    required this.sectionName,
    required this.startHour,
    required this.startsAt,
    required this.endsAt,
    required this.localStart,
    required this.localEnd,
    required this.localCleaningEnd,
    this.sectionPriceKurus,
    this.previewTotalKurus,
    this.missingServices = const [],
  });

  factory VenueCandidate.fromJson(Map<String, dynamic> row) {
    return VenueCandidate(
      sectionId: row['section_id'] as String,
      sectionName: row['section_name'] as String,
      startHour: row['start_hour'] as int,
      startsAt: DateTime.parse(row['starts_at'] as String).toUtc(),
      endsAt: DateTime.parse(row['ends_at'] as String).toUtc(),
      localStart: _readIstanbulTime(row['starts_at_local'] as String),
      localEnd: _readIstanbulTime(row['ends_at_local'] as String),
      localCleaningEnd: _readIstanbulTime(
        row['cleaning_ends_at_local'] as String,
      ),
      sectionPriceKurus: row['section_price_kurus'] as int?,
      previewTotalKurus: row['preview_total_kurus'] as int?,
      missingServices: VenueSearchService.readMissing(row['missing_services']),
    );
  }

  // These fields are Istanbul wall times. Keep the clock fields as returned
  // by the server, without applying the device's time zone.
  static DateTime _readIstanbulTime(String value) =>
      DateTime.parse('${value}Z');

  final String sectionId;
  final String sectionName;
  final int startHour;
  final DateTime startsAt;
  final DateTime endsAt;
  final DateTime localStart;
  final DateTime localEnd;
  final DateTime localCleaningEnd;
  final int? sectionPriceKurus;
  final int? previewTotalKurus;
  final List<VenueSearchService> missingServices;
}

enum VenueBudgetComparison { noBudget, within, belowMin, aboveMax }

class VenueMealPackage {
  const VenueMealPackage({
    required this.id,
    required this.name,
    required this.description,
    required this.unitPriceKurus,
  });

  factory VenueMealPackage.fromJson(Map<String, dynamic> row) {
    return VenueMealPackage(
      id: row['id'] as String,
      name: row['name'] as String,
      description: row['description'] as String,
      unitPriceKurus: row['unit_price_kurus'] as int,
    );
  }

  final String id;
  final String name;
  final String description;
  final int unitPriceKurus;
}

typedef VenueServiceSelection = ({
  String? mealPackageId,
  List<String> extraServiceIds,
});

class VenueExtraService {
  const VenueExtraService({
    required this.id,
    required this.name,
    required this.description,
    required this.priceKurus,
  });

  factory VenueExtraService.fromJson(Map<String, dynamic> row) {
    return VenueExtraService(
      id: row['id'] as String,
      name: row['name'] as String,
      description: row['description'] as String,
      priceKurus: row['price_kurus'] as int,
    );
  }

  final String id;
  final String name;
  final String description;
  final int priceKurus;
}

class VenueSelectionPreview {
  const VenueSelectionPreview({
    required this.candidate,
    required this.peopleCount,
    required this.budgetComparison,
    required this.mealPackages,
    required this.extraServices,
    required this.totalKurus,
    this.mealUnitPriceKurus,
    this.mealPriceKurus,
    this.budgetDifferenceKurus,
  });

  factory VenueSelectionPreview.fromJson(Map<String, dynamic> row) {
    return VenueSelectionPreview(
      candidate: VenueCandidate.fromJson(row),
      peopleCount: row['people_count'] as int,
      budgetComparison: switch (row['budget_comparison']) {
        'NO_BUDGET' => VenueBudgetComparison.noBudget,
        'WITHIN' => VenueBudgetComparison.within,
        'BELOW_MIN' => VenueBudgetComparison.belowMin,
        'ABOVE_MAX' => VenueBudgetComparison.aboveMax,
        _ => throw const FormatException('Unknown budget comparison'),
      },
      budgetDifferenceKurus: row['budget_difference_kurus'] as int?,
      mealPackages: [
        for (final package in row['meal_packages'] as List<dynamic>)
          VenueMealPackage.fromJson(package as Map<String, dynamic>),
      ],
      extraServices: [
        for (final service in row['extra_services'] as List<dynamic>)
          VenueExtraService.fromJson(service as Map<String, dynamic>),
      ],
      totalKurus: row['total_kurus'] as int,
      mealUnitPriceKurus: row['meal_unit_price_kurus'] as int?,
      mealPriceKurus: row['meal_price_kurus'] as int?,
    );
  }

  final VenueCandidate candidate;
  final int peopleCount;
  final VenueBudgetComparison budgetComparison;
  final int? budgetDifferenceKurus;
  final List<VenueMealPackage> mealPackages;
  final List<VenueExtraService> extraServices;
  final int totalKurus;
  final int? mealUnitPriceKurus;
  final int? mealPriceKurus;
}
