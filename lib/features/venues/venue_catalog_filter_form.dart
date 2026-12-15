import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/celebration_theme.dart';
import 'data/venue_catalog_repository.dart';
import 'venue_ai_search_probe_dialog.dart';
import 'venue_catalog_view_model.dart';
import 'venue_format.dart';

class VenueCatalogFilterForm extends StatefulWidget {
  const VenueCatalogFilterForm({
    super.key,
    this.enableAiSearchProbe = false,
    this.initialDraft,
  });

  final bool enableAiSearchProbe;
  final VenueSearchDraft? initialDraft;

  @override
  State<VenueCatalogFilterForm> createState() => _VenueCatalogFilterFormState();
}

class _VenueCatalogFilterFormState extends State<VenueCatalogFilterForm> {
  static final _digits = RegExp(r'^[0-9]+$');

  static final _budgetAmount = RegExp(
    r'^(?:[0-9]+|[0-9]{1,3}(?:\.[0-9]{3})+)(?:,[0-9]{1,2})?$',
  );

  static final _decimalPointAmount = RegExp(r'^[0-9]+\.[0-9]{1,2}$');

  final _formKey = GlobalKey<FormState>();
  final _peopleInput = TextEditingController();
  final _durationInput = TextEditingController();
  final _minBudgetInput = TextEditingController();
  final _maxBudgetInput = TextEditingController();
  bool _hasTimeFilter = false;
  bool _dateNeeded = false;
  bool _reviewStart = false;
  bool _reviewBudget = false;
  bool _withoutBudget = false;
  // A missing answer and an explicitly flexible start are distinct in a draft.
  static const _flexible = -1;
  DateTime? _date;
  int? _startHour;
  int _timeFieldVersion = 0;
  final _wantedServices = <VenueSearchService>{};

  @override
  void initState() {
    super.initState();
    if (widget.initialDraft case final draft?) {
      _fillDraft(draft);
      return;
    }
    final model = context.read<VenueCatalogViewModel>();
    final applied = model.filter;
    _peopleInput.text = applied.peopleCount?.toString() ?? '';
    if (applied.eventTime case final time?) {
      _hasTimeFilter = true;
      _date = DateTime.parse(time.date);
      _startHour = time.startHour;
      _durationInput.text = time.durationHours.toString();
      _wantedServices.addAll(model.wantedServices);
      if (applied.budget?.minKurus case final min?) {
        _minBudgetInput.text = _amount(min);
      }
      if (applied.budget?.maxKurus case final max?) {
        _maxBudgetInput.text = _amount(max);
      }
    }
  }

  String _amount(int kurus) =>
      "${kurus ~/ 100},${(kurus % 100).toString().padLeft(2, '0')}";

  String? _validateNumber(String? raw, {required bool optional}) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return optional ? null : 'Bu alanı doldur.';

    final count = int.tryParse(value);
    if (!_digits.hasMatch(value) ||
        count == null ||
        count <= 0 ||
        count > 2147483647) {
      return '1 ile 2.147.483.647 arasında bir tam sayı gir.';
    }
    return null;
  }

  int? _budgetKurus(String raw) {
    final input = raw.trim();
    final value = _decimalPointAmount.hasMatch(input)
        ? input.replaceFirst('.', ',')
        : input;
    if (!_budgetAmount.hasMatch(value)) return null;

    final parts = value.replaceAll('.', '').split(',');
    final cents = parts.length == 2 ? parts[1].padRight(2, '0') : '00';
    return int.tryParse(parts.first + cents);
  }

  String? _validateBudget(String? raw, {required bool upper}) {
    if (_withoutBudget) return null;
    final value = raw?.trim() ?? '';
    if (_reviewBudget &&
        upper &&
        value.isEmpty &&
        _minBudgetInput.text.trim().isEmpty) {
      return 'Toplam bütçe gir veya sınırı kaldır.';
    }
    if (value.isEmpty) return null;

    final amount = _budgetKurus(value);
    if (amount == null) return 'Geçerli bir TL tutarı gir. Örnek 2.400,50';

    final minimum = _budgetKurus(_minBudgetInput.text);
    if (upper && minimum != null && amount < minimum) {
      return 'Üst bütçe, alt bütçeden küçük olamaz.';
    }
    return null;
  }

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? today,
      firstDate: _date != null && _date!.isBefore(yesterday)
          ? _date!
          : yesterday,
      lastDate: DateTime(9999, 12, 31),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _date = picked;
      _dateNeeded = false;
    });
  }

  Future<void> _reviewAiExample() async {
    FocusScope.of(context).unfocus();
    final draft = await showVenueAiSearchProbe(context);
    if (!mounted || draft == null) return;

    setState(() => _fillDraft(draft));
  }

  // Transfer the entire preview together. Earlier filters stay applied to
  // the catalog until the user explicitly submits this form.
  void _fillDraft(VenueSearchDraft draft) {
    _peopleInput.text = draft.peopleCount?.toString() ?? '';
    _durationInput.text = draft.durationHours?.toString() ?? '';
    final min = draft.minBudgetKurus;
    _minBudgetInput.text = min == null ? '' : _amount(min);
    final max = draft.maxBudgetKurus;
    _maxBudgetInput.text = max == null ? '' : _amount(max);
    _hasTimeFilter = true;
    _dateNeeded = false;
    _date = draft.date;
    _startHour = draft.startHour;
    _reviewStart = draft.timeNeedsReview && draft.startHour == null;
    _reviewBudget = draft.budgetNeedsReview;
    _withoutBudget = false;
    _timeFieldVersion++;
    _wantedServices
      ..clear()
      ..addAll(draft.wantedServices);
  }

  void _apply() {
    final invalid = _formKey.currentState!.validateGranularly();
    final date = _date;
    final needsDate = _hasTimeFilter && date == null;
    setState(() => _dateNeeded = needsDate);
    if (invalid.isNotEmpty) {
      final first = invalid.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !first.mounted) return;
        unawaited(
          Scrollable.ensureVisible(
            first.context,
            alignment: 0.25,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
          ),
        );
      });
      return;
    }
    if (needsDate) return;

    final VenueEventTime? time = _hasTimeFilter
        ? (
            date: _isoDate(date!),
            startHour: _startHour,
            durationHours: int.parse(_durationInput.text.trim()),
          )
        : null;
    final minKurus = _budgetKurus(_minBudgetInput.text);
    final maxKurus = _budgetKurus(_maxBudgetInput.text);
    final budget =
        time != null &&
            !_withoutBudget &&
            (minKurus != null || maxKurus != null)
        ? (minKurus: minKurus, maxKurus: maxKurus)
        : null;
    FocusScope.of(context).unfocus();
    unawaited(
      context.read<VenueCatalogViewModel>().load(
        filter: (
          peopleCount: int.tryParse(_peopleInput.text.trim()),
          eventTime: time,
          budget: budget,
        ),
        wantedServices: _wantedServices,
      ),
    );
    Navigator.pop(context);
  }

  void _clear() {
    FocusScope.of(context).unfocus();
    final model = context.read<VenueCatalogViewModel>();
    model.lastTransferredSearchText = '';
    unawaited(model.load());
    Navigator.pop(context);
  }

  String _isoDate(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  String _formatHour(int hour) => '${hour.toString().padLeft(2, '0')}:00';

  @override
  void dispose() {
    _peopleInput.dispose();
    _durationInput.dispose();
    _minBudgetInput.dispose();
    _maxBudgetInput.dispose();
    super.dispose();
  }

  Widget _budgetField(TextEditingController controller, {required bool upper}) {
    return TextFormField(
      key: ValueKey((_timeFieldVersion, upper, _withoutBudget)),
      controller: controller,
      enabled: !_withoutBudget,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: upper ? 'Üst bütçe (TL)' : 'Alt bütçe (TL)',
        hintText: 'İsteğe bağlı',
        errorMaxLines: 2,
      ),
      validator: (value) => _validateBudget(value, upper: upper),
      onFieldSubmitted: (_) => _apply(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final date = _date;
    final dateLabel = date == null
        ? 'Tarih seç'
        : MaterialLocalizations.of(context).formatCompactDate(date);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Mekân ara',
                      style: CelebrationTheme.heading.copyWith(fontSize: 24),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Filtreleri kapat',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.enableAiSearchProbe) ...[
                        SmartSearchEntry(onTap: _reviewAiExample),
                        const SizedBox(height: 16),
                      ],
                      TextFormField(
                        controller: _peopleInput,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.search,
                        decoration: const InputDecoration(
                          labelText: 'Kişi sayısı',
                          errorMaxLines: 2,
                        ),
                        validator: (value) =>
                            _validateNumber(value, optional: !_hasTimeFilter),
                        onFieldSubmitted: (_) => _apply(),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Tarih ve saat'),
                        value: _hasTimeFilter,
                        onChanged: (enabled) {
                          setState(() {
                            _hasTimeFilter = enabled;
                            _dateNeeded = false;
                          });
                        },
                      ),
                      if (_hasTimeFilter) ...[
                        OutlinedButton.icon(
                          onPressed: _pickDate,
                          icon: const Icon(Icons.calendar_today_outlined),
                          label: Text(dateLabel),
                        ),
                        if (_dateNeeded)
                          Text(
                            'Etkinlik tarihini seç.',
                            style: TextStyle(color: colors.error),
                          ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<int>(
                          key: ValueKey(_timeFieldVersion),
                          initialValue: _startHour,
                          isExpanded: true,
                          menuMaxHeight: 320,
                          decoration: const InputDecoration(
                            labelText: 'Başlangıç saati',
                            errorMaxLines: 2,
                          ),
                          validator: (value) => _reviewStart && value == null
                              ? 'Bir başlangıç saati seç veya saati esnek bırak.'
                              : null,
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          hint: Text(
                            _reviewStart ? 'Saat seç' : 'Herhangi bir saat',
                          ),
                          items: [
                            DropdownMenuItem<int>(
                              value: _reviewStart ? _flexible : null,
                              child: const Text('Herhangi bir saat'),
                            ),
                            for (var hour = 0; hour < 24; hour++)
                              DropdownMenuItem(
                                value: hour,
                                child: Text(_formatHour(hour)),
                              ),
                          ],
                          onChanged: (hour) => setState(
                            () => _startHour = hour == _flexible ? null : hour,
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _durationInput,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.search,
                          decoration: const InputDecoration(
                            labelText: 'Etkinlik süresi (saat)',
                          ),
                          validator: (value) =>
                              _validateNumber(value, optional: false),
                          onFieldSubmitted: (_) => _apply(),
                        ),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _durationInput,
                          builder: (context, input, _) {
                            final end = formatOvernightEnd(
                              context,
                              date,
                              _startHour,
                              int.tryParse(input.text.trim()),
                            );
                            if (end == null) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.nights_stay_outlined,
                                    size: 18,
                                    color: CelebrationTheme.berry,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      end,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Saatler İstanbul saatidir. Açık saatlere 1 saatlik temizlik de sığmalı.',
                        ),
                        const SizedBox(height: 12),
                        if (_reviewBudget) ...[
                          Text(
                            'Toplam bütçen ne kadar?',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text('Bütçe sınırı koyma'),
                            value: _withoutBudget,
                            onChanged: (value) =>
                                setState(() => _withoutBudget = value ?? false),
                          ),
                          const SizedBox(height: 8),
                        ],
                        _budgetField(_minBudgetInput, upper: false),
                        const SizedBox(height: 14),
                        _budgetField(_maxBudgetInput, upper: true),
                        const SizedBox(height: 12),
                        Text(
                          'İstenen hizmetler',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final service in VenueSearchService.values)
                              FilterChip(
                                label: Text(service.label),
                                selected: _wantedServices.contains(service),
                                onSelected: (selected) => setState(() {
                                  if (selected) {
                                    _wantedServices.add(service);
                                  } else {
                                    _wantedServices.remove(service);
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(
                children: [
                  TextButton(onPressed: _clear, child: const Text('Temizle')),
                  const SizedBox(width: 14),
                  Expanded(
                    child: FilledButton(
                      onPressed: _apply,
                      child: const Text('Uygula'),
                    ),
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
