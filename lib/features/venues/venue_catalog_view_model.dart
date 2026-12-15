import 'package:flutter/foundation.dart';

import 'data/venue_catalog_repository.dart';
import 'data/gemini_search.dart';

enum VenueCatalogStatus { loading, ready, failed, pastStart }

class VenueCatalogViewModel extends ChangeNotifier {
  VenueCatalogViewModel(this._loadVenues, {this.extract});
  final DraftExtractor? extract;

  final VenueCatalogLoader _loadVenues;
  // Only the catalog session remembers this text. Never include it in catalog requests.
  String lastTransferredSearchText = '';
  bool _disposed = false;
  int _latestRequest = 0;
  VenueCatalogFilter _filter = (
    peopleCount: null,
    eventTime: null,
    budget: null,
  );
  VenueCatalogSort _sort = VenueCatalogSort.recommended;
  Set<VenueSearchService> _wantedServices = const {};
  VenueCatalogStatus _status = VenueCatalogStatus.ready;
  List<VenueSummary> _venues = const [];

  VenueCatalogFilter get filter => _filter;
  VenueCatalogSort get sort => _sort;
  Set<VenueSearchService> get wantedServices => _wantedServices;
  VenueCatalogStatus get status => _status;
  List<VenueSummary> get venues => _venues;

  Future<void> load({
    VenueCatalogFilter filter = (
      peopleCount: null,
      eventTime: null,
      budget: null,
    ),
    VenueCatalogSort? sort,
    Set<VenueSearchService>? wantedServices,
  }) async {
    final nextServices = filter.eventTime == null
        ? const <VenueSearchService>{}
        : Set<VenueSearchService>.unmodifiable(
            wantedServices ?? _wantedServices,
          );
    final services = setEquals(nextServices, _wantedServices)
        ? _wantedServices
        : nextServices;
    final choice = sort ?? _sort;
    final selection = choice.requiresDatedSearch && filter.eventTime == null
        ? VenueCatalogSort.recommended
        : choice;
    if (_disposed ||
        (_status == VenueCatalogStatus.loading &&
            filter == _filter &&
            selection == _sort &&
            identical(services, _wantedServices))) {
      return;
    }

    final request = ++_latestRequest;
    _filter = filter;
    _sort = selection;
    _wantedServices = services;
    _status = VenueCatalogStatus.loading;
    notifyListeners();

    try {
      final venues = await _loadVenues(
        filter,
        sort: selection,
        wantedServices: services,
      ).timeout(const Duration(seconds: 10));
      if (_disposed || request != _latestRequest) return;
      _venues = List.unmodifiable(venues);
      _status = VenueCatalogStatus.ready;
    } catch (error) {
      if (_disposed || request != _latestRequest) return;
      _status = error is VenueStartTimeInPast
          ? VenueCatalogStatus.pastStart
          : VenueCatalogStatus.failed;
    }
    notifyListeners();
  }

  Future<void> changeSort(VenueCatalogSort sort) =>
      load(filter: _filter, sort: sort);

  Future<void> retry() => load(filter: _filter);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
