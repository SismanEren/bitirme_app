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

typedef VenueAccountStep = ({
  AuthSessionController controller,
  Future<BookingReviewContact?> Function(BuildContext) open,
  Future<void> Function(BuildContext, String, ReservationQuoteRequest, int)?
  openServerReview,
});

class VenueSelectionPreviewSheet extends StatefulWidget {
  const VenueSelectionPreviewSheet({
    super.key,
    required this.venueName,
    required this.load,
    this.accountStep,
  });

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
  ({({String fullName, String phone}) contact, int previousTotalKurus})?
  _review;
  Object? _error;
  bool _loading = false;
  bool _continuing = false;
  bool _accountChanged = false;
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
      contact = await accountStep.open(context);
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
      if (mounted) await _load(_selection);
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

  Future<void> _load(VenueServiceSelection selection) async {
    if (_loading || _continuing || _accountChanged) return;
    setState(() {
      _loading = true;
      _selection = selection;
      _preview = null;
      _error = null;
    });
    try {
      final preview = await widget
          .load(selection)
          .timeout(const Duration(seconds: 10));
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
                  _SelectionTotal(preview),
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
          _PreviewInformation(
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
            onRetry: _error is VenueSelectionProblem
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
            _PreviewInformation(preview: preview, selection: selection),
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

class _PreviewInformation extends StatelessWidget {
  const _PreviewInformation({
    required this.preview,
    required this.selection,
    this.showTotal = true,
  });
  final bool showTotal;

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
        Text('Güncel bölüm ücreti $price', style: type.titleSmall),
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
        if (showTotal) ...[const Divider(height: 20), _SelectionTotal(preview)],
      ],
    );
  }
}

class _SelectionTotal extends StatelessWidget {
  const _SelectionTotal(this.preview);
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
