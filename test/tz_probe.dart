// Run by date_arithmetic_test.dart with TZ set (New York, Amsterdam,
// Kwajalein, Apia or Havana). Prints `ok`, or what went wrong.
import 'dart:io';

import 'package:fhir_path/fhir_path.dart';

void main() {
  bool? cmp(String? a, String? b, TemporalComparator c) =>
      SystemDateTime.compareStrings(a, b, c);
  final zone = Platform.environment['TZ'];
  String utcPlus(DateTime local, int seconds) {
    final moment = local.toUtc().add(Duration(seconds: seconds));
    return '${moment.toIso8601String().substring(0, 19)}Z';
  }

  String? add(String value, TemporalDuration d) =>
      SystemDateTime.parse(value)!.plus(d).toDateTimeString();
  final wrong = <String>[
    if (zone == 'America/New_York') ...[
      // Adding moves the value's own clock, field by field, as FHIRPath N1
      // 6.7 says (hour: "added to the hour component, with each 24 hour
      // block counting as a calendar day"); a value with no offset is on
      // no machine's clock and gets no offset. HL7's Java engine
      // (validator_cli, core 7.0.2, TZ=America/New_York) adds in the
      // machine's zone: 03:30:00-04:00, 13:00:00-04:00, 12:00:00-04:00,
      // 01:30:00-05:00 and 10:00:00-05:00.
      if (add('2025-03-09T01:30:00', TemporalDuration(hours: 1)) !=
          '2025-03-09T02:30:00')
        'an hour across the skipped hour',
      if (add('2025-03-08T12:00:00', TemporalDuration(hours: 24)) !=
          '2025-03-09T12:00:00')
        '24 hours across the skipped hour',
      if (add('2025-03-08T12:00:00', TemporalDuration(days: 1)) !=
          '2025-03-09T12:00:00')
        'a day across the skipped hour',
      if (add('2025-11-02T00:30:00', TemporalDuration(hours: 2)) !=
          '2025-11-02T02:30:00')
        'two hours into the repeated hour',
      if (add('2025-01-31T10:00:00', TemporalDuration(months: 1)) !=
          '2025-02-28T10:00:00')
        'a month, clamped, with no offset',
      // A sum compares with its value as written: adding then comparing
      // agree. These were true while the read-back moved 02:30 to 03:30.
      if (cmp(
            add('2025-03-09T02:30:00', TemporalDuration(hours: 1)),
            '2025-03-09T02:30:00',
            TemporalComparator.equal,
          ) !=
          false)
        'an hour later is not the same time',
      if (cmp(
            add('2025-03-09T01:30:00', TemporalDuration(hours: 1)),
            add('2025-03-09T01:30:00', TemporalDuration(hours: 2)),
            TemporalComparator.lessThan,
          ) !=
          true)
        'one hour later is before two hours later',
      if (cmp(
            add('2025-03-09T03:30:00', TemporalDuration(hours: -1)),
            '2025-03-09T03:30:00',
            TemporalComparator.equal,
          ) !=
          false)
        'an hour earlier is not the same time',
      // A value with an offset adds on its own clock and keeps its offset.
      // N1 6.7 adds a day to the day component; HL7's Java engine adds in
      // the machine's zone even here and gives 19:00:00Z.
      if (add('2025-03-08T20:00:00Z', TemporalDuration(days: 1)) !=
          '2025-03-09T20:00:00Z')
        'a day with a fixed offset',
      if (add('2025-03-09T01:30:00-05:00', TemporalDuration(hours: 1)) !=
          '2025-03-09T02:30:00-05:00')
        'an hour with a fixed offset',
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
      // = with two values that both lack an offset compares them as
      // written, as Java's equalsUsingFhirPathRules does: a date against
      // 22:00 the same day is unknown, against the next day false. 22:00
      // moved to 03:00Z the next day gave false and unknown.
      if (cmp('2025-03-07', '2025-03-07T22:00:00', TemporalComparator.equal) !=
          null)
        'a date = a no-offset time that day is unknown',
      if (cmp('2025-03-08', '2025-03-07T22:00:00', TemporalComparator.equal) !=
          false)
        'a date = a no-offset time the day before is false',
      // The high edge of 00:59 on 2025-11-02 is a minute later in time,
      // 05:00Z (Java Calendar.add), so its window ends at 19:00Z. Adding a
      // minute to the wall clock gave 01:00 daylight time, 06:00Z.
      if (cmp(
            '2025-11-02T00:59',
            '2025-11-02T19:30:00Z',
            TemporalComparator.equal,
          ) !=
          false)
        'the high edge moves the moment, not the wall clock',
      // A leap second rolls 00:59:60 into the repeated 01:00, read as its
      // second occurrence: 06:00Z, as Java reads it.
      if (cmp(
            '2025-11-02T00:59:60',
            '2025-11-02T05:30:00Z',
            TemporalComparator.greaterThan,
          ) !=
          true)
        'a leap second into a repeated hour',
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
      // A date with an offset starts at midnight in that offset:
      // 2025-03-07+05:30 is 03-06T18:30Z, so its 14-hour window runs from
      // 03-06T04:30Z to 03-08T08:30Z. Midnight here (00:00 on 03-06 is
      // 05:00Z) falls inside; 04:00 on 03-08 (09:00Z) falls after. Centred
      // on local midnight, the first gave false.
      if (cmp(
            '2025-03-07+05:30',
            '2025-03-06T00:00:00',
            TemporalComparator.equal,
          ) !=
          null)
        'a date with an offset starts at midnight in that offset',
      if (cmp(
            '2025-03-07+05:30',
            '2025-03-08T04:00:00',
            TemporalComparator.equal,
          ) !=
          false)
        'a date with an offset ends at midnight in that offset',
    ],
    // Two values with no offset compare as written (N1 6.1: "either both
    // values have no timezone offset specified, or both values are
    // converted to a common timezone offset"). Apia skipped 2011-12-30;
    // HL7's Java engine reads it as 2011-12-31 and finds them equal.
    if (zone == 'Pacific/Apia') ...[
      if (cmp('2011-12-30', '2011-12-31', TemporalComparator.equal) != false)
        'a skipped date compares as written',
      if (cmp(
            add('2011-12-29T12:00:00', TemporalDuration(hours: 24)),
            add('2011-12-29T12:00:00', TemporalDuration(hours: 48)),
            TemporalComparator.equal,
          ) !=
          false)
        '24 and 48 hours later are different times',
      // N1 6.7 adds to the day component: 2011-12-30, in every zone. HL7's
      // Java engine (validator_cli, TZ=Pacific/Apia) gives 2011-12-31 and
      // 2011-12-31T12:00:00+14:00, the day Apia skipped.
      if (add('2011-12-29', TemporalDuration(days: 1)) != '2011-12-30')
        'a day across a skipped day',
      if (add('2011-12-29T12:00:00', TemporalDuration(hours: 24)) !=
          '2011-12-30T12:00:00')
        '24 hours across a skipped day',
    ],
    // Havana changes its clocks at midnight. A date's high edge is Java's
    // Calendar.add(DATE, 1): the next day at the same time of day, so
    // 2025-03-09 (which starts at 01:00, 05:00Z) ends at 05:00Z on 03-10,
    // and its window at 19:00Z. 2018-11-03 ends at 04:00Z on 11-04, when
    // midnight repeated, and its window at 18:00Z. Next midnight on the
    // wall clock gave 04:00Z and 05:00Z. Both checked against HL7's Java.
    if (zone == 'America/Havana') ...[
      if (cmp('2025-03-09', '2025-03-10T19:00:00Z', TemporalComparator.equal) !=
          null)
        'a day that starts at 01:00 ends at 01:00 the next day',
      if (cmp(
            '2018-11-03',
            '2018-11-04T18:00:01Z',
            TemporalComparator.equal,
          ) !=
          false)
        'a day before a repeated midnight ends at the first midnight',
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
    // Kwajalein repeated 23 hours on 1969-09-30. Java reads 12:00 that day
    // as its second time, 1969-10-01T00:00Z; looking only 3 hours either
    // side found the first, 01:00Z.
    if (zone == 'Pacific/Kwajalein' &&
        cmp(
              '1969-09-30T12:00:00',
              '1969-09-30T23:59:00Z',
              TemporalComparator.greaterThan,
            ) !=
            true)
      'a day-long repeat',
  ];
  stdout.writeln(wrong.isEmpty ? 'ok' : wrong.join('; '));
}
