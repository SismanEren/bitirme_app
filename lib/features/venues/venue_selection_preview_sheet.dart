import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/booking_components.dart';
import '../../design/celebration_theme.dart';
import '../../design/feedback_components.dart';
import '../auth/auth_session_controller.dart';
import '../auth/booking_account_screen.dart';
import '../reservations/data/reservation_quote.dart';
import 'data/venue_catalog_repository.dart';
import 'data/venue_detail.dart';
import 'venue_format.dart';
import 'venue_selection_summary.dart';

typedef VenueAccountStep = ({
  AuthSessionController controller,
  Future<BookingReviewContact?> Function(BuildContext, VenueBookingPlan) open,
  Future<void> Function(BuildContext, String, ReservationQuoteRequest, int)?
  openServerReview,
});

typedef VenueSearchEstimate = ({
  int totalKurus,
  Set<VenueSearchService> included,
  List<VenueSearchService> missing,
});

class VenueSelectionPreviewSheet extends StatefulWidget {
  const VenueSelectionPreviewSheet({
    super.key,
    required this.venueName,
    required this.load,
    this.accountStep,
    this.searchEstimate,
  });

  final VenueSearchEstimate? searchEstimate;
  final VenueAccountStep? accountStep;
  final String venueName;

  final Future<VenueSelectionPreview> Function(VenueServiceSelection) load;

  @override
  State<VenueSelectionPreviewSheet> createState() =>
      _VenueSelectionPreviewSheetState();
}

class _VenueSelectionPreviewSheetState
    extends State<VenueSelectionPreviewSheet> {
  List<VenueMealPackage> _packages = const [];
  List<VenueExtraService> _services = const [];
  VenueServiceSelection _selection = (
    mealPackageId: null,
    extraServiceIds: const [],
  );
  VenueSelectionPreview? _preview;
  ({
    VenueSelectionPreview preview,
    VenueServiceSelection selection,
    List<String> removed,
  })?
  _proposal;
  ({({String fullName, String phone}) contact, int previousTotalKurus})?
  _review;
  Object? _error;
  bool _loading = false;
  bool _continuing = false;
  bool _accountChanged = false;
  bool _availabilityChanged = false;
  String? _ownerId;

  @override
  void initState() {
    super.initState();
    final controller = widget.accountStep?.controller;
    _ownerId = controller?.signedInUserId;
    controller?.addListener(_trackAccount);
    unawaited(_load(_selection));
  }

  void _trackAccount() {
    if (_accountChanged || !mounted) return;
    final controller = widget.accountStep!.controller;
    final account = controller.signedInUserId;
    if (_ownerId == null) {
      _ownerId = account;
      return;
    }

    final signedOut = switch (controller.status) {
      SessionStatus.signedOut ||
      SessionStatus.signingOut ||
      SessionStatus.localCleanupFailed ||
      SessionStatus.serverSignOutUnconfirmed => true,
      _ => false,
    };
    if (signedOut || (account != null && account != _ownerId)) {
      setState(() {
        _accountChanged = true;
        _review = null;
      });
    } else if (account == null && _review != null) {
      setState(() => _review = null);
    }
  }

  Future<void> _continue() async {
    final previous = _preview;
    if (_continuing || _accountChanged || previous == null) return;
    final accountStep = widget.accountStep!;
    setState(() => _continuing = true);
    final BookingReviewContact? contact;
    try {
      if (previous.budgetComparison == VenueBudgetComparison.aboveMax) {
        final accepted = await showDialog<bool>(
          context: context,
          builder: (_) => _BudgetDialog(previous),
        );
        if (!mounted || _accountChanged || accepted != true) return;
      }
      contact = await accountStep.open(context, (
        venueName: widget.venueName,
        preview: previous,
        selection: _selection,
      ));
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
    if (!mounted || _accountChanged) return;
    final openServerReview = accountStep.openServerReview;
    if (contact != null &&
        contact.demoContact == null &&
        openServerReview != null) {
      if (_ownerId != contact.accountId ||
          accountStep.controller.signedInUserId != contact.accountId) {
        return;
      }
      setState(() => _continuing = true);
      try {
        await openServerReview(
          context,
          contact.accountId,
          ReservationQuoteRequest(
            sectionId: previous.candidate.sectionId,
            startsAt: previous.candidate.startsAt,
            endsAt: previous.candidate.endsAt,
            peopleCount: previous.peopleCount,
            mealPackageId: _selection.mealPackageId,
            extraServiceIds: _selection.extraServiceIds,
          ),
          previous.totalKurus,
        );
      } finally {
        if (mounted) setState(() => _continuing = false);
      }
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        await _load(_selection);
      }
      return;
    }
    await _load(_selection);
    final reviewContact = contact;
    if (!mounted ||
        _accountChanged ||
        _preview == null ||
        reviewContact == null ||
        reviewContact.demoContact == null ||
        _ownerId != reviewContact.accountId ||
        accountStep.controller.signedInUserId != reviewContact.accountId) {
      return;
    }
    setState(() {
      _review = (
        contact: reviewContact.demoContact!,
        previousTotalKurus: previous.totalKurus,
      );
    });
  }

  @override
  void dispose() {
    widget.accountStep?.controller.removeListener(_trackAccount);
    super.dispose();
  }

  Future<VenueSelectionPreview> _fetch(VenueServiceSelection selection) =>
      widget.load(selection).timeout(const Duration(seconds: 10));

  // The server reports only the kind of unavailable service. Re-read the
  // available IDs, then ask the server to price just the remaining selection.
  Future<void> _propose(
    VenueServiceSelection original,
    VenueSelectionProblem cause,
  ) async {
    final available = await _fetch((
      mealPackageId: null,
      extraServiceIds: const [],
    ));
    if (!mounted || _accountChanged) return;
    final removed = <String>[];
    final meal = original.mealPackageId;
    final keepMeal =
        meal != null && available.mealPackages.any((p) => p.id == meal);
    if (meal != null && !keepMeal) {
      removed.add(
        _packages.where((p) => p.id == meal).firstOrNull?.name ??
            'Yemek paketi',
      );
    }
    final extras = <String>[];
    for (final id in original.extraServiceIds) {
      if (available.extraServices.any((s) => s.id == id)) {
        extras.add(id);
      } else {
        removed.add(
          _services.where((s) => s.id == id).firstOrNull?.name ?? 'Ek hizmet',
        );
      }
    }
    if (removed.isEmpty) throw cause;
    final VenueServiceSelection remaining = (
      mealPackageId: keepMeal ? meal : null,
      extraServiceIds: extras,
    );
    final priced = !keepMeal && extras.isEmpty
        ? available
        : await _fetch(remaining);
    if (!mounted || _accountChanged) return;
    setState(() {
      _availabilityChanged = true;
      _proposal = (preview: priced, selection: remaining, removed: removed);
      _loading = false;
    });
  }

  Future<void> _load(VenueServiceSelection selection) async {
    if (_loading || _continuing || _accountChanged) return;
    setState(() {
      _loading = true;
      _selection = selection;
      _proposal = null;
      _preview = null;
      _error = null;
    });
    try {
      final VenueSelectionPreview preview;
      try {
        preview = await _fetch(selection);
      } on VenueSelectionProblem catch (problem) {
        if (problem != VenueSelectionProblem.mealUnavailable &&
            problem != VenueSelectionProblem.extraServiceUnavailable) {
          rethrow;
        }
        if (mounted && !_accountChanged) await _propose(selection, problem);
        return;
      }
      if (!mounted) return;
      setState(() {
        _packages = preview.mealPackages;
        _services = preview.extraServices;
        _preview = preview;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_accountChanged) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Oturum değişti. Devam etmek için seçimini yeniden yap.',
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Kapat'),
              ),
            ],
          ),
        ),
      );
    }
    if (_proposal case final proposal?) {
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Hizmetler değişti', style: CelebrationTheme.heading),
              const SizedBox(height: 8),
              Text(
                widget.venueName,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              BookingPanel(
                tinted: true,
                children: [
                  for (final name in proposal.removed)
                    BookingLine(
                      Icons.info_outline,
                      '$name artık sunulmuyor.',
                      tone: CelebrationTheme.amber,
                      strong: true,
                    ),
                  const SizedBox(height: 6),
                  const Text(
                    'Bu saat için kalan seçenekleri ve yeni toplamı kontrol et. Henüz rezervasyon yapılmadı.',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              VenueSelectionDetails(
                preview: proposal.preview,
                selection: proposal.selection,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => _load(proposal.selection),
                child: const Text('Seçimi güncelle'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Vazgeç'),
              ),
            ],
          ),
        ),
      );
    }
    if (_review case final review?) {
      return _BookingReview(
        venueName: widget.venueName,
        preview: _preview!,
        selection: _selection,
        contact: review.contact,
        previousTotalKurus: review.previousTotalKurus,
        onBack: () => setState(() => _review = null),
      );
    }
    final preview = _preview;
    final footer = preview == null
        ? null
        : DecoratedBox(
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: CelebrationTheme.line)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  VenueSelectionTotal(preview),
                  if (widget.accountStep != null) ...[
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: _continuing ? null : _continue,
                      child: const Text('Rezervasyona devam et'),
                    ),
                  ],
                ],
              ),
            ),
          );
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pinFooter =
              constraints.maxHeight >= 500 &&
              constraints.maxWidth >= 310 &&
              MediaQuery.textScalerOf(context).scale(14) <= 18;
          return Column(
            mainAxisSize: MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _selectionContent(context),
                      if (!pinFooter && footer != null) footer,
                    ],
                  ),
                ),
              ),
              if (pinFooter && footer != null) footer,
            ],
          );
        },
      ),
    );
  }

  Widget _selectionContent(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Seçim önizlemesi',
                style: CelebrationTheme.heading.copyWith(fontSize: 24),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Kapat'),
            ),
          ],
        ),
        Text(
          widget.venueName,
          style: const TextStyle(
            color: CelebrationTheme.berry,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 16),
        if (widget.searchEstimate case final estimate?
            when !_availabilityChanged) ...[
          _EstimatePanel(estimate),
          const SizedBox(height: 16),
        ],
        if (_packages.isNotEmpty) ...[
          InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Yemek paketi',
              prefixIcon: Icon(Icons.restaurant_rounded),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _selection.mealPackageId,
                isExpanded: true,
                itemHeight: null,
                menuMaxHeight: 320,
                hint: const Text('Paketsiz'),
                disabledHint: const Text('Paketsiz'),
                items: [
                  const DropdownMenuItem<String>(child: Text('Paketsiz')),
                  for (final package in _packages)
                    DropdownMenuItem(
                      value: package.id,
                      child: Text(
                        '${package.name} · ${formatVenuePrice(context, package.unitPriceKurus)} / kişi',
                      ),
                    ),
                ],
                onChanged: _loading
                    ? null
                    : (id) => _load((
                        mealPackageId: id,
                        extraServiceIds: _selection.extraServiceIds,
                      )),
              ),
            ),
          ),
          for (final package in _packages)
            if (package.id == _selection.mealPackageId)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(package.description),
              ),
          const SizedBox(height: 12),
        ],
        if (_services.isNotEmpty) ...[
          Text('Ek hizmetler', style: Theme.of(context).textTheme.titleMedium),
          for (final service in _services)
            Card(
              margin: const EdgeInsets.only(top: 9),
              clipBehavior: Clip.antiAlias,
              child: CheckboxListTile(
                key: ValueKey(service.id),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                selected: _selection.extraServiceIds.contains(service.id),
                selectedTileColor: CelebrationTheme.peach,
                controlAffinity: ListTileControlAffinity.trailing,
                value: _selection.extraServiceIds.contains(service.id),
                title: Text(
                  '${service.name} · ${formatVenuePrice(context, service.priceKurus)}',
                ),
                subtitle: Text(service.description),
                onChanged: _loading
                    ? null
                    : (checked) => _load((
                        mealPackageId: _selection.mealPackageId,
                        extraServiceIds: checked == true
                            ? [..._selection.extraServiceIds, service.id]
                            : _selection.extraServiceIds
                                  .where((id) => id != service.id)
                                  .toList(),
                      )),
              ),
            ),
          const SizedBox(height: 12),
        ],
        if (_loading)
          const BookingLoading('Seçim kontrol ediliyor')
        else if (_preview case final preview?)
          VenueSelectionDetails(
            preview: preview,
            selection: _selection,
            showTotal: false,
          )
        else ...[
          BookingNotice(
            switch (_error) {
              VenueSelectionProblem.unavailable =>
                'Bu bölüm ve saat artık uygun değil. Başka bir seçenek seç.',
              VenueSelectionProblem.priceMissing =>
                'Bu seçimin bölüm ücreti henüz hesaplanamıyor.',
              VenueSelectionProblem.mealUnavailable => 'Seçtiğin yemek paketi bu etkinlik için artık uygun değil. Başka bir paket seçebilir veya paketi kaldırabilirsin.',
              VenueSelectionProblem.extraServiceUnavailable => 'Seçtiğin ek hizmetlerden biri bu etkinlik için artık uygun değil. Hizmet seçimini gözden geçir.',
              _ => 'Seçim kontrol edilemedi. Tekrar deneyebilirsin.',
            },
            onRetry:
                _error == VenueSelectionProblem.unavailable ||
                    _error == VenueSelectionProblem.priceMissing
                ? null
                : () => _load(_selection),
          ),
        ],
      ],
    ),
  );
}

class _BookingReview extends StatelessWidget {
  const _BookingReview({
    required this.venueName,
    required this.preview,
    required this.selection,
    required this.contact,
    required this.previousTotalKurus,
    required this.onBack,
  });

  final String venueName;
  final VenueSelectionPreview preview;
  final VenueServiceSelection selection;
  final ({String fullName, String phone}) contact;
  final int previousTotalKurus;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    const notice = Duration(hours: 12);
    final candidate = preview.candidate;
    final cutoff = candidate.startsAt.subtract(notice);
    final cutoffLocal = candidate.localStart.subtract(notice);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Rezervasyon onay özeti', style: type.titleLarge),
            const Text('Emülatör denemesi. Rezervasyon oluşturulmaz.'),
            const SizedBox(height: 16),
            Text(venueName, style: type.titleMedium),
            if (preview.totalKurus != previousTotalKurus)
              Text(
                'Seçiminden sonraki kontrolde toplam değişti. Önceki toplam '
                '${formatVenuePrice(context, previousTotalKurus)}.',
              ),
            VenueSelectionDetails(preview: preview, selection: selection),
            const SizedBox(height: 16),
            Text('Rezervasyon iletişimi', style: type.titleMedium),
            Text(contact.fullName),
            Text('${contact.phone} (kurgusal)'),
            const SizedBox(height: 16),
            Text('Müşteri iptali', style: type.titleMedium),
            Text(
              'İptal için son saat ${formatVenueDateTime(context, cutoffLocal)}',
            ),
            if (DateTime.now().isAfter(cutoff))
              const Text(
                'Etkinliğe 12 saatten az kaldı. Bu seçim kesinleşirse '
                'müşteri tarafından iptal edilemez.',
              ),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onBack, child: const Text('Seçime dön')),
          ],
        ),
      ),
    );
  }
}

class _EstimatePanel extends StatelessWidget {
  const _EstimatePanel(this.estimate);
  final VenueSearchEstimate estimate;

  @override
  Widget build(BuildContext context) {
    final components = [
      'Bölüm',
      for (final service in estimate.included)
        if (service != VenueSearchService.food) service.label,
    ];
    return BookingPanel(
      tinted: true,
      children: [
        Text(
          'Aramadaki tahmin ${formatVenuePrice(context, estimate.totalKurus)}',
          style: const TextStyle(
            color: CelebrationTheme.berry,
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
        BookingLine(
          Icons.receipt_long_outlined,
          components.join(' + '),
          tone: CelebrationTheme.ink,
        ),
        if (estimate.included.contains(VenueSearchService.food))
          const BookingLine(
            Icons.restaurant_rounded,
            'Yemek paketi tahmine dahil değil.',
          ),
        if (estimate.missing.isNotEmpty)
          BookingLine(
            Icons.info_outline,
            'Bu saatte sunulmuyor · ${estimate.missing.map((s) => s.label).join(', ')}',
            tone: CelebrationTheme.amber,
          ),
        const SizedBox(height: 4),
        const Text(
          'Bölüm ücretine yalnızca aşağıda seçtiğin hizmetler eklenir.',
          style: TextStyle(fontSize: 13, color: CelebrationTheme.muted),
        ),
      ],
    );
  }
}

class _BudgetDialog extends StatelessWidget {
  const _BudgetDialog(this.preview);
  final VenueSelectionPreview preview;

  @override
  Widget build(BuildContext context) {
    final limit = preview.totalKurus - preview.budgetDifferenceKurus!;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      backgroundColor: CelebrationTheme.cream,
      surfaceTintColor: Colors.transparent,
      title: Text(
        'Bütçe aşıldı',
        style: CelebrationTheme.heading.copyWith(fontSize: 25),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Üst sınır ${formatVenuePrice(context, limit)}'),
          const SizedBox(height: 6),
          VenueSelectionTotal(preview),
          const Divider(height: 24),
          const Text(
            'Seçimini değiştirebilir veya bu tutarla devam edebilirsin. Bu adımda rezervasyon oluşmaz.',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Seçime dön'),
          ),
          const SizedBox(height: 6),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Bu tutarla devam et'),
          ),
        ],
      ),
    );
  }
}
