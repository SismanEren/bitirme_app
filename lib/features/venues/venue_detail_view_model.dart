import 'package:flutter/foundation.dart';

import 'data/venue_catalog_repository.dart';
import 'data/venue_detail.dart';

enum VenueDetailStatus { loading, ready, unavailable, failed }

enum VenueCandidateStatus { loading, ready, pastStart, failed }

class VenueDetailViewModel extends ChangeNotifier {
  VenueDetailViewModel(
    this._fetch,
    this._fetchCandidates, {
    this.previewSelection,
  });

  final Future<VenueSelectionPreview> Function(
    VenueCandidate,
    VenueServiceSelection,
  )?
  previewSelection;

  final Future<VenueDetail?> Function() _fetch;
  final Future<List<VenueCandidate>> Function()? _fetchCandidates;
  bool _disposed = false;
  VenueDetailStatus _status = VenueDetailStatus.unavailable;
  VenueDetail? _detail;
  VenueCandidateStatus _candidateStatus = VenueCandidateStatus.ready;
  List<VenueCandidate> _candidates = const [];

  VenueDetailStatus get status => _status;
  VenueDetail? get detail => _detail;
  VenueCandidateStatus get candidateStatus => _candidateStatus;
  List<VenueCandidate> get candidates => _candidates;

  Future<void> load() async {
    if (_disposed || _status == VenueDetailStatus.loading) return;

    _status = VenueDetailStatus.loading;
    notifyListeners();

    try {
      final detail = await _fetch().timeout(const Duration(seconds: 10));
      if (_disposed) return;
      _detail = detail;
      _status = detail == null
          ? VenueDetailStatus.unavailable
          : VenueDetailStatus.ready;
    } catch (_) {
      if (_disposed) return;
      _status = VenueDetailStatus.failed;
    }
    if (_status == VenueDetailStatus.ready && _fetchCandidates != null) {
      await loadCandidates();
    } else {
      notifyListeners();
    }
  }

  Future<void> loadCandidates() async {
    final fetch = _fetchCandidates;
    if (_disposed ||
        fetch == null ||
        _detail == null ||
        _candidateStatus == VenueCandidateStatus.loading) {
      return;
    }

    _candidateStatus = VenueCandidateStatus.loading;
    notifyListeners();
    try {
      final candidates = await fetch().timeout(const Duration(seconds: 10));
      if (_disposed) return;
      _candidates = List.unmodifiable(candidates);
      _candidateStatus = VenueCandidateStatus.ready;
    } catch (error) {
      if (_disposed) return;
      _candidateStatus = error is VenueStartTimeInPast
          ? VenueCandidateStatus.pastStart
          : VenueCandidateStatus.failed;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
