// Run by date_arithmetic_test.dart with TZ set (America/New_York or
// Europe/Amsterdam). Prints `ok`, or what went wrong.
import 'dart:io';

import 'package:fhir_path/fhir_path.dart';

void main() {
  bool? cmp(String a, String b, TemporalComparator c) =>
      SystemDateTime.compareStrings(a, b, c);
  final zone = Platform.environment['TZ'];
  String utcPlus(DateTime local, int seconds) {
    final moment = local.toUtc().add(Duration(seconds: seconds));
    return '${moment.toIso8601String().substring(0, 19)}Z';
  }

  final wrong = <String>[
    if (zone == 'America/New_York') ...[
      // 01:30 on 2025-11-02 happens twice in New York. Java's calendar
      // reads the second, standard-time one: 06:30Z. Dart's DateTime reads
      // the first, 05:30Z.
      if (cmp(
            '2025-11-02T01:30:00',
            '2025-11-02T06:00:00Z',
            TemporalComparator.greaterThan,
          ) !=
          true)
        'a repeated hour is read as standard time',
      // A date's 14-hour window is centred on local midnight (05:00Z
      // here), as Java's getValue().getTime() is: 03-06T15:00Z to
      // 03-08T19:00Z.
      if (cmp(
            '2025-03-07',
            '2025-03-08T16:00:00Z',
            TemporalComparator.equal,
          ) !=
          null)
        'a date window ends at 19:00Z the next day',
      if (cmp(
            '2025-03-07',
            '2025-03-06T11:00:00Z',
            TemporalComparator.equal,
          ) !=
          false)
        'a date window starts at 15:00Z the day before',
      // No offset is New York time here: 10:00 is 15:00Z, after 13:00Z.
      // Taken as UTC, it was 10:00Z, before.
      if (cmp(
            '2025-01-01T10:00:00',
            '2025-01-01T12:00:00-01:00',
            TemporalComparator.greaterThan,
          ) !=
          true)
        'a time with no offset is local',
      // 02:30 on 2025-03-09 does not exist in New York; Java's lenient
      // calendar and Dart read it as 03:30 EDT, 07:30Z.
      if (cmp(
            '2025-03-09T02:30:00',
            '2025-03-09T07:29:00Z',
            TemporalComparator.greaterThan,
          ) !=
          true)
        'a skipped hour is read an hour later',
      // 10:00 New York is 15:00Z; the 14-hour window around it (Java
      // couldBeTheSameTime) ends at 05:00Z the next day and starts at
      // 01:00Z, after 20:30Z the day before. Centred on 10:00Z, it gave
      // empty.
      if (cmp(
            '2025-01-01T10:00:00',
            '2024-12-31T20:30:00Z',
            TemporalComparator.equal,
          ) !=
          false)
        'the equality window is centred on local time',
    ],
    // The machine's own zone data decides a historic offset. Ubuntu's
    // tzdata gives Amsterdam +1:19:32 on 1920-07-01 (12:00 there is
    // 10:40:28Z); the JDK's own data gives +01:00. Checked against what
    // Dart reads on this machine, 17 seconds either side: cut to whole
    // minutes, 10:40:28Z became 10:41:00Z.
    if (zone == 'Europe/Amsterdam') ...[
      for (final (shift, comparator) in [
        (17, TemporalComparator.lessThan),
        (-17, TemporalComparator.greaterThan),
      ])
        if (cmp(
              '1920-07-01T12:00:00',
              utcPlus(DateTime(1920, 7, 1, 12), shift),
              comparator,
            ) !=
            true)
          'a local offset keeps its seconds ($shift s)',
    ],
  ];
  stdout.writeln(wrong.isEmpty ? 'ok' : wrong.join('; '));
}
