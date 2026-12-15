import 'package:supabase_flutter/supabase_flutter.dart';

import '../../reservations/data/reservation_operation.dart';
import 'venue_detail.dart';
import 'venue_reviews.dart';
import 'venue_search_service.dart';

export 'venue_search_service.dart';

typedef VenueEventTime = ({String date, int? startHour, int durationHours});
typedef VenueBudget = ({int? minKurus, int? maxKurus});
typedef VenueCatalogFilter = ({
  int? peopleCount,
  VenueEventTime? eventTime,
  VenueBudget? budget,
});

enum VenueCatalogSort {
  recommended('RECOMMENDED', 'Önerilen'),
  priceAscending('PRICE_ASC', 'Fiyat artan'),
  priceDescending('PRICE_DESC', 'Fiyat azalan'),
  rating('RATING', 'Puan ortalaması'),
  reviewCount('REVIEW_COUNT', 'Değerlendirme sayısı');

  const VenueCatalogSort(this.apiValue, this.label);
  final String apiValue;
  final String label;

  bool get requiresDatedSearch =>
      this == priceAscending || this == priceDescending;
}

typedef VenueCatalogLoader = Future<List<VenueSummary>> Function(
  VenueCatalogFilter, {
  required VenueCatalogSort sort,
  required Set<VenueSearchService> wantedServices,
});

typedef VenueSearchPreview = ({
  VenueCatalogFilter filter,
  Set<VenueSearchService> wantedServices,
  String? sectionId,
  int? startHour,
});

class VenueStartTimeInPast implements Exception {
  const VenueStartTimeInPast();
}

enum VenueSelectionProblem implements Exception {
  unavailable,
  priceMissing,
  mealUnavailable,
  extraServiceUnavailable,
}

class VenueSummary {
  const VenueSummary({
    required this.id,
    required this.name,
    required this.description,
    this.sectionName,
    this.sectionId,
    this.startHour,
    this.sectionPriceKurus,
    this.reviewCount = 0,
    this.ratingAverage,
    this.previewTotalKurus,
    this.missingServices = const [],
  });

  factory VenueSummary.fromJson(Map<String, dynamic> row) {
    return VenueSummary(
      id: row['venue_id'] as String,
      name: row['name'] as String,
      description: row['description'] as String,
      sectionName: row['section_name'] as String?,
      sectionId: row['section_id'] as String?,
      startHour: row['start_hour'] as int?,
      sectionPriceKurus: row['section_price_kurus'] as int?,
      reviewCount: (row['review_count'] as int?) ?? 0,
      ratingAverage: (row['rating_average'] as num?)?.toDouble(),
      previewTotalKurus: row['preview_total_kurus'] as int?,
      missingServices: VenueSearchService.readMissing(row['missing_services']),
    );
  }

  final String id;
  final String name;
  final String description;
  final String? sectionName;
  final String? sectionId;
  final int? startHour;
  final int? sectionPriceKurus;
  final int reviewCount;
  final double? ratingAverage;
  final int? previewTotalKurus;
  final List<VenueSearchService> missingServices;
}

class VenueCatalogRepository {
  const VenueCatalogRepository(this._client);

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  final SupabaseClient _client;

  Future<VenueDetail?> getVenueDetail(String venueId) async {
    if (!_uuid.hasMatch(venueId)) return null;

    final row = await _client
        .rpc('get_venue_detail', params: {'p_venue_id': venueId})
        .maybeSingle();
    return row == null ? null : VenueDetail.fromJson(row);
  }

  Future<VenueReviewsPage> listVenueReviews(
    String venueId, {
    int offset = 0,
  }) async {
    const limit = 20;
    final requestId = newReservationRequestId();
    final row = await _client
        .rpc<Map<String, dynamic>>(
          'list_venue_reviews',
          params: {
            'p_request_id': requestId,
            'p_venue_id': venueId,
            'p_limit': limit,
            'p_offset': offset,
          },
        )
        .timeout(const Duration(seconds: 10));
    return VenueReviewsPage.fromJson(
      row,
      requestId: requestId,
      venueId: venueId,
      limit: limit,
      offset: offset,
    );
  }

  Future<List<VenueCandidate>> getVenueCandidates(
    String venueId,
    VenueCatalogFilter filter, {
    Set<VenueSearchService> wantedServices = const {},
  }) async {
    final time = filter.eventTime;
    if (time == null || !_uuid.hasMatch(venueId)) return const [];

    final rows = await _searchAtDate(
      wantedServices.isEmpty
          ? 'get_venue_candidates'
          : 'get_venue_service_candidates',
      filter,
      time,
      venueId: venueId,
      wantedServices: wantedServices,
    );
    return [
      for (final row in rows)
        VenueCandidate.fromJson(row as Map<String, dynamic>),
    ];
  }

  Future<VenueSelectionPreview> previewReservationSelection(
    String venueId,
    VenueCandidate candidate,
    int peopleCount,
    VenueBudget? budget,
    VenueServiceSelection services,
  ) async {
    try {
      final row = await _client
          .rpc(
            'preview_reservation_selection',
            params: {
              'p_venue_id': venueId,
              'p_section_id': candidate.sectionId,
              'p_starts_at': candidate.startsAt.toIso8601String(),
              'p_ends_at': candidate.endsAt.toIso8601String(),
              'p_people_count': peopleCount,
              'p_min_budget_kurus': budget?.minKurus,
              'p_max_budget_kurus': budget?.maxKurus,
              'p_meal_package_id': services.mealPackageId,
              'p_extra_service_ids': services.extraServiceIds,
            },
          )
          .single();
      return VenueSelectionPreview.fromJson(row);
    } on PostgrestException catch (error) {
      if (error.code == 'P0001' && error.message == 'selection_not_available') {
        throw VenueSelectionProblem.unavailable;
      }
      if (error.code == 'P0001' && error.message == 'selection_price_missing') {
        throw VenueSelectionProblem.priceMissing;
      }
      if (error.code == 'P0001' &&
          error.message == 'meal_package_not_available') {
        throw VenueSelectionProblem.mealUnavailable;
      }
      if (error.code == 'P0001' &&
          error.message == 'extra_service_not_available') {
        throw VenueSelectionProblem.extraServiceUnavailable;
      }
      rethrow;
    }
  }

  Future<List<VenueSummary>> listIzmitVenues(
    VenueCatalogFilter filter, {
    VenueCatalogSort sort = VenueCatalogSort.recommended,
    Set<VenueSearchService> wantedServices = const {},
  }) async {
    final time = filter.eventTime;
    final List<dynamic> rows;
    if (time == null) {
      rows = await _client.rpc<List<dynamic>>(
        'search_izmit_venues_sorted',
        params: {'p_people_count': filter.peopleCount, 'p_sort': sort.apiValue},
      );
    } else {
      rows = await _searchAtDate(
        wantedServices.isEmpty
            ? 'search_izmit_venues_sorted'
            : 'search_izmit_venues_with_services',
        filter,
        time,
        sort: sort,
        wantedServices: wantedServices,
      );
    }
    return [
      for (final row in rows)
        VenueSummary.fromJson(row as Map<String, dynamic>),
    ];
  }

  Future<List<dynamic>> _searchAtDate(
    String function,
    VenueCatalogFilter filter,
    VenueEventTime time, {
    String? venueId,
    VenueCatalogSort? sort,
    Set<VenueSearchService> wantedServices = const {},
  }) async {
    try {
      return await _client.rpc<List<dynamic>>(
        function,
        params: {
          'p_venue_id': ?venueId,
          if (sort != null) 'p_sort': sort.apiValue,
          if (wantedServices.isNotEmpty)
            'p_wanted': [
              for (final service in VenueSearchService.values)
                if (wantedServices.contains(service)) service.apiValue,
            ],
          'p_people_count': filter.peopleCount,
          'p_date': time.date,
          'p_start_hour': time.startHour,
          'p_duration_hours': time.durationHours,
          'p_min_budget_kurus': filter.budget?.minKurus,
          'p_max_budget_kurus': filter.budget?.maxKurus,
        },
      );
    } on PostgrestException catch (error) {
      if (error.code == '22023' &&
          error.message == 'event_start_must_be_future') {
        throw const VenueStartTimeInPast();
      }
      rethrow;
    }
  }
}
