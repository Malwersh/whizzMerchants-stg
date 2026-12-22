import 'package:flutter/material.dart';

const baghdadOffset = Duration(hours: 3);

DateTime inBaghdad(DateTime instant) => instant.toUtc().add(baghdadOffset);

DateTime baghdadDayStart(DateTime day, {int offsetDays = 0}) =>
    DateTime.utc(day.year, day.month, day.day + offsetDays)
        .subtract(baghdadOffset);

String offerDateLabel(DateTime date) {
  final day = date.day.toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  return '$day/$month/${date.year}';
}

String offerPeriodInBaghdad(DateTime from, DateTime to) {
  final first = offerDateLabel(inBaghdad(from));
  final last =
      offerDateLabel(inBaghdad(to.subtract(const Duration(milliseconds: 1))));
  return '$first – $last';
}

String offerScheduleLabel(BuildContext context, DateTime from, DateTime to) {
  final start = inBaghdad(from);
  final end = inBaghdad(to);
  final endDay = inBaghdad(to.subtract(const Duration(microseconds: 1)));
  String time(DateTime day) => TimeOfDay.fromDateTime(day).format(context);
  final endLabel = to.isAtSameMomentAs(baghdadDayStart(end))
      ? 'نهاية يوم ${offerDateLabel(endDay)}'
      : '${offerDateLabel(end)}، ${time(end)}';
  return '${offerDateLabel(start)}، ${time(start)} إلى $endLabel';
}

/// The reporting API accepts an inclusive start and an exclusive end.
DateTimeRange offerReportRangeInUtc(DateTimeRange days) => DateTimeRange(
      start: baghdadDayStart(days.start),
      end: baghdadDayStart(days.end, offsetDays: 1),
    );
