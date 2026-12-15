import 'package:flutter/material.dart';

import '../../design/celebration_theme.dart';

class VenueWeekStrip extends StatelessWidget {
  const VenueWeekStrip({
    super.key,
    required this.day,
    required this.today,
    required this.onPick,
    required this.onChange,
  });
  final DateTime day;
  final DateTime today;
  final VoidCallback? onPick;
  final ValueChanged<DateTime>? onChange;

  @override
  Widget build(BuildContext context) {
    final locale = MaterialLocalizations.of(context);
    final monday = DateUtils.addDaysToDate(day, 1 - day.weekday);
    final first = DateTime(2000);
    final last = DateTime(2100, 12, 31);
    void move(int days) {
      final next = DateUtils.addDaysToDate(day, days);
      onChange?.call(
        next.isBefore(first)
            ? first
            : next.isAfter(last)
            ? last
            : next,
      );
    }

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Önceki hafta',
              onPressed: onChange == null || !monday.isAfter(first)
                  ? null
                  : () => move(-7),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: TextButton(
                onPressed: onPick,
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.calendar_month_outlined, size: 19),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        locale.formatMonthYear(day),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Icon(Icons.expand_more_rounded, size: 18),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Sonraki hafta',
              onPressed:
                  onChange == null ||
                      !DateUtils.addDaysToDate(monday, 6).isBefore(last)
                  ? null
                  : () => move(7),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final date = DateUtils.addDaysToDate(monday, i);
                    final selected = DateUtils.isSameDay(day, date);
                    final current = DateUtils.isSameDay(today, date);
                    final enabled =
                        !date.isBefore(first) && !date.isAfter(last);
                    final ink = selected
                        ? Colors.white
                        : current
                        ? CelebrationTheme.berry
                        : CelebrationTheme.ink;
                    return Semantics(
                      selected: selected,
                      button: true,
                      label: locale.formatFullDate(date),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Material(
                          color: selected
                              ? CelebrationTheme.berry
                              : current
                              ? CelebrationTheme.peach
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: !enabled || onChange == null
                                ? null
                                : () => onChange!(date),
                            child: ExcludeSemantics(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 2,
                                ),
                                child: Column(
                                  children: [
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        const [
                                          'Pzt',
                                          'Sal',
                                          'Çar',
                                          'Per',
                                          'Cum',
                                          'Cmt',
                                          'Paz',
                                        ][i],
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: selected
                                              ? Colors.white
                                              : CelebrationTheme.muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        enabled ? '${date.day}' : '–',
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w600,
                                          color: ink,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ],
    );
  }
}
