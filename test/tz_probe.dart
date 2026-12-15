// Run by date_arithmetic_test.dart with TZ set (New York, Amsterdam,
// Kwajalein, Apia, Havana, Kolkata, Sydney or Kiritimati). Prints `ok`,
// or what went wrong.
import 'dart:io';

import 'package:fhir_path/fhir_path.dart';

void main() {
  bool? cmp(String? a, String? b, TemporalComparator c) =>
      SystemDateTime.compareStrings(a, b, c);
  final zone = Platform.environment['TZ'];

  // [wall], a time with no offset, read at the common offset and moved
  // [seconds], written in UTC.
  final common = DateTime.now().timeZoneOffset;
  String atCommon(String wall, int seconds) {
    final moment = DateTime.parse('${wall}Z')
        .subtract(common)
        .add(Duration(seconds: seconds));
    return '${moment.toIso8601String().substring(0, 19)}Z';
  }

  // [wall], a time with no offset, read as UTC and moved [seconds].
  String atWall(String wall, int seconds) {
    final moment = DateTime.parse('${wall}Z').add(Duration(seconds: seconds));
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
    // Every zone: a value with no offset is read at one common offset,
    // the machine zone's offset now (FHIRPath N1 6.1: "both values are
    // converted to a common timezone offset ... In the simplest case,
    // it's the timezone offset of the local server"). HL7's Java engine
    // reads each in the machine's zone on its own date: 01:30 on
    // 2025-11-02 in New York as standard time, 02:30 on 2025-03-09 an hour
    // later, Amsterdam 1920 at +1:19:32, Kwajalein 1969-09-30 at its
    // second 12:00. Each of these is now read at the same offset.
    for (final wall in [
      '2025-01-01T10:00:00',
      '2025-07-01T10:00:00',
      '2025-03-09T02:30:00',
      '2025-11-02T01:30:00',
      '1920-07-01T12:00:00',
      '1969-09-30T12:00:00',
      '2011-12-30T12:00:00',
      '1993-08-21T12:00:00',
    ])
      if (cmp(wall, atCommon(wall, 1), TemporalComparator.lessThan) != true ||
          cmp(wall, atCommon(wall, -1), TemporalComparator.greaterThan) !=
              true ||
          cmp(wall, atCommon(wall, 0), TemporalComparator.lessThanEqual) !=
              true ||
          cmp(wall, atCommon(wall, 0), TemporalComparator.greaterThanEqual) !=
              true)
        '$wall is read at the common offset',
    // Three values order one way. Read on each date's own offset, the
    // first two were an hour apart and the third fell between them both
    // ways: in New York 02:45 < 03:30, 02:45 > 07:40Z and 03:30 < 07:40Z;
    // the same in Apia and Kwajalein on the days they skipped.
    for (final (a, b, z) in [
      ('2025-03-09T02:45:00', '2025-03-09T03:30:00', '2025-03-09T07:40:00Z'),
      ('2011-12-30T20:00:00', '2011-12-31T10:00:00', '2011-12-31T00:00:00Z'),
      ('1993-08-21T20:00:00', '1993-08-22T10:00:00', '1993-08-22T00:00:00Z'),
    ])
      if (cmp(a, b, TemporalComparator.lessThan) != true ||
          (cmp(a, z, TemporalComparator.greaterThan) == true &&
              cmp(b, z, TemporalComparator.greaterThan) != true) ||
          (cmp(b, z, TemporalComparator.lessThan) == true &&
              cmp(a, z, TemporalComparator.lessThan) != true))
        '$a, $b and $z order in a circle',
    // = between a value with no offset and one with an offset is empty
    // within 14 hours either side of its wall clock read as UTC, since its
    // offset is unknown (HL7's testEquality23, Java couldBeTheSameTime).
    // A date runs from midnight to the next midnight.
    if (cmp(
          '2012-04-15T15:00:00Z',
          '2012-04-15T10:00:00',
          TemporalComparator.equal,
        ) !=
        null)
      'testEquality23 is empty',
    if (cmp(
          '2025-01-01T10:00:00',
          atWall('2025-01-01T10:00:00', 14 * 3600),
          TemporalComparator.equal,
        ) !=
        null)
      '14 hours after is within the window',
    if (cmp(
          '2025-01-01T10:00:00',
          atWall('2025-01-01T10:00:00', 14 * 3600 + 2),
          TemporalComparator.equal,
        ) !=
        false)
      'past 14 hours after is outside the window',
    if (cmp(
          '2025-03-07',
          atWall('2025-03-08T00:00:00', 14 * 3600),
          TemporalComparator.equal,
        ) !=
        null)
      'a date window ends 14 hours after its last moment',
    if (cmp(
          '2025-03-07',
          atWall('2025-03-08T00:00:00', 14 * 3600 + 1),
          TemporalComparator.equal,
        ) !=
        false)
      'a date window ends',
    if (cmp(
          '2025-03-07',
          atWall('2025-03-07T00:00:00', -14 * 3600),
          TemporalComparator.equal,
        ) !=
        null)
      'a date window starts 14 hours before midnight',
    if (cmp(
          '2025-03-07',
          atWall('2025-03-07T00:00:00', -14 * 3600 - 2),
          TemporalComparator.equal,
        ) !=
        false)
      'a date window starts',
    // Values with offsets give the same answer in every zone. Moved to
    // the machine's offset, an hour lost a half-hour or 45-minute
    // offset's minutes: in Kolkata 10Z < 10:45Z was true and 10Z > 09:45Z
    // empty. An hour at +05:30 covers 09:30Z to 10:30Z, so against 10:15Z
    // the answer is empty.
    for (final (a, b, op, want) in [
      (
        '2012-04-15T10Z',
        '2012-04-15T10:45Z',
        TemporalComparator.lessThan,
        null
      ),
      (
        '2012-04-15T10Z',
        '2012-04-15T09:45Z',
        TemporalComparator.greaterThan,
        true
      ),
      ('2012-04-15T10Z', '2012-04-15T10:45Z', TemporalComparator.equal, null),
      (
        '2012-04-15T15+05:30',
        '2012-04-15T10:15Z',
        TemporalComparator.lessThan,
        null
      ),
      (
        '2012-04-15T15+05:30',
        '2012-04-15T10:45Z',
        TemporalComparator.lessThan,
        true
      ),
      (
        '2012-04-15T15+05:30',
        '2012-04-15T15+05:30',
        TemporalComparator.equal,
        true
      ),
    ])
      if (cmp(a, b, op) != want) '$a $op $b is not $want',
    // = with two values that both lack an offset compares them as
    // written: a date against 22:00 the same day is unknown, against the
    // next day false.
    if (cmp('2025-03-07', '2025-03-07T22:00:00', TemporalComparator.equal) !=
        null)
      'a date = a no-offset time that day is unknown',
    if (cmp('2025-03-08', '2025-03-07T22:00:00', TemporalComparator.equal) !=
        false)
      'a date = a no-offset time the day before is false',
    // A date is not moved, even one that carries an offset (R5 and R6
    // allow one); a time compared with it is read at the common offset,
    // so 10:00 on 03-07 there is the same day and 10:00 on 03-08 the next.
    if (cmp(
          '2025-03-07+05:30',
          atCommon('2025-03-08T10:00:00', 0),
          TemporalComparator.lessThan,
        ) !=
        true)
      'a date with an offset is not moved (next day)',
    if (cmp(
          '2025-03-07+05:30',
          atCommon('2025-03-07T10:00:00', 0),
          TemporalComparator.lessThan,
        ) !=
        null)
      'a date with an offset is not moved (same day)',
  ];
  stdout.writeln(wrong.isEmpty ? 'ok' : wrong.join('; '));
}
