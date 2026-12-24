import 'package:flutter/material.dart';

import '../screens/merchant_offers_studio.dart'
    show baghdadDayStart, inBaghdad, offerDateLabel;

DateTime _moveToDay(DateTime instant, DateTime day) {
  final offset = instant.difference(baghdadDayStart(inBaghdad(instant)));
  return baghdadDayStart(day).add(offset);
}

DateTime _atTime(DateTime day, TimeOfDay time) =>
    baghdadDayStart(day).add(Duration(hours: time.hour, minutes: time.minute));

class MerchantOfferScheduleFields extends StatelessWidget {
  const MerchantOfferScheduleFields({
    super.key,
    required this.from,
    required this.to,
    required this.onStartChanged,
    required this.onEndChanged,
  });

  final DateTime from;
  final DateTime to;
  final ValueChanged<DateTime> onStartChanged;
  final ValueChanged<DateTime> onEndChanged;

  @override
  Widget build(BuildContext context) {
    final start = inBaghdad(from);
    final end = inBaghdad(to);
    final endOfDay = to.isAtSameMomentAs(baghdadDayStart(end));
    final lastDay = endOfDay ? end.subtract(const Duration(days: 1)) : end;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('فترة التشغيل · توقيت بغداد',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text('فترة متصلة من موعد البدء إلى موعد الانتهاء.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
        _endpoint(
          context,
          title: 'بدء العرض',
          day: start,
          time: TimeOfDay.fromDateTime(start),
          onDate: (day) => onStartChanged(_moveToDay(from, day)),
          onTime: (time) => onStartChanged(_atTime(start, time)),
        ),
        const SizedBox(height: 10),
        _endpoint(
          context,
          title: 'انتهاء العرض',
          day: lastDay,
          time: endOfDay ? null : TimeOfDay.fromDateTime(end),
          onDate: (day) => onEndChanged(endOfDay
              ? baghdadDayStart(day, offsetDays: 1)
              : _moveToDay(to, day)),
          onTime: (time) => onEndChanged(_atTime(lastDay, time)),
        ),
        if (!endOfDay)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () =>
                  onEndChanged(baghdadDayStart(lastDay, offsetDays: 1)),
              child: const Text('حتى نهاية اليوم'),
            ),
          ),
      ],
    );
  }

  Widget _endpoint(
    BuildContext context, {
    required String title,
    required DateTime day,
    required TimeOfDay? time,
    required ValueChanged<DateTime> onDate,
    required ValueChanged<TimeOfDay> onTime,
  }) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final selected = await showDatePicker(
                      context: context,
                      initialDate: day,
                      firstDate: DateTime(day.year < 2000 ? day.year : 2000),
                      lastDate:
                          DateTime(day.year > 2101 ? day.year : 2101, 12, 31),
                      helpText: 'تاريخ $title',
                    );
                    if (context.mounted && selected != null) onDate(selected);
                  },
                  icon: const Icon(Icons.calendar_today_outlined, size: 17),
                  label: Text(offerDateLabel(day)),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final selected = await showTimePicker(
                      context: context,
                      initialTime: time ?? const TimeOfDay(hour: 23, minute: 0),
                      helpText: 'وقت $title · توقيت بغداد',
                    );
                    if (context.mounted && selected != null) onTime(selected);
                  },
                  icon: const Icon(Icons.schedule_outlined, size: 18),
                  label: Text(time?.format(context) ?? 'نهاية اليوم'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class MerchantOfferWeeklyFields extends StatelessWidget {
  const MerchantOfferWeeklyFields({
    super.key,
    required this.daysSelected,
    required this.start,
    required this.end,
    required this.onDayChanged,
    required this.onTimeChanged,
    this.daysEditable = true,
    this.startEditable = true,
    this.endEditable = true,
  });

  final bool daysEditable, startEditable, endEditable;
  final Set<int> daysSelected;
  final TimeOfDay start;
  final TimeOfDay end;
  final void Function(int, bool) onDayChanged;
  final void Function(bool, TimeOfDay) onTimeChanged;

  Future<void> _pickTime(BuildContext context, bool isStart) async {
    final chosen = await showTimePicker(
        context: context, initialTime: isStart ? start : end);
    if (chosen != null && context.mounted) onTimeChanged(isStart, chosen);
  }

  @override
  Widget build(BuildContext context) {
    const days = [
      'الإثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد'
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('أيام تكرار العرض · توقيت بغداد'),
        const Text('اترك الأيام دون تحديد لتطبيق العرض طوال الفترة.'),
        Wrap(
          spacing: 8,
          children: [
            for (var i = 0; i < days.length; i++)
              FilterChip(
                label: Text(days[i]),
                selected: daysSelected.contains(i + 1),
                onSelected: !daysEditable ? null : (selected) => onDayChanged(i + 1, selected),
              ),
          ],
        ),
        if (daysSelected.isNotEmpty) ...[
          TextButton(
            onPressed: !startEditable ? null : () => _pickTime(context, true),
            child: Text('من ${start.format(context)}'),
          ),
          TextButton(
            onPressed: !endEditable ? null : () => _pickTime(context, false),
            child: Text('إلى ${end.format(context)}'),
          ),
          if (end.hour * 60 + end.minute < start.hour * 60 + start.minute)
            const Text('تنتهي النافذة في اليوم التالي.'),
        ],
      ],
    );
  }
}
