// Date/time arithmetic in the engine. FHIRPath N1 (hl7.org/fhirpath/N1,
// read 2026-12-13), 6.7 Date/Time Arithmetic, month, verbatim: "If the
// resulting date is not a valid date in the resulting year, the last day
// of the resulting calendar month is used."
import 'dart:io';

import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

Future<void> main() async {
  final engine = await FHIRPathEngine.create(WorkerContext());

  Future<List<String?>> eval(String expr) async => [
        for (final n in await engine.evaluate(null, engine.parse(expr)))
          n.primitiveValue,
      ];

  test('a month that lacks the day ends on its last day', () async {
    expect(await eval('@2025-01-31 + 1 month'), ['2025-02-28']);
    expect(await eval('@2024-02-29 + 1 year'), ['2025-02-28']);
    expect(await eval('@2025-03-31 - 1 month'), ['2025-02-28']);
  });

  test('an offset keeps its minutes', () async {
    expect(
      await eval('@2015-02-04T14:30:00+05:30 + 1 hour'),
      ['2015-02-04T15:30:00+05:30'],
    );
    expect(
      await eval('@2015-02-04T14:30:00-03:30 + 1 minute'),
      ['2015-02-04T14:31:00-03:30'],
    );
  });

  test('an amount finer than the value is converted to its precision',
      () async {
    // N1 6.7.1: "converting the time-valued quantity to the highest
    // precision in the partial (removing any decimal value off)", with
    // N1 5.5.7's factors (1 year = 365 days, 1 month = 30 days). It added
    // the days, as HL7's Java engine does: @2016 + 365 days gave 2016.
    expect(await eval('@2016 + 365 days'), ['2017']);
    expect(await eval('@2016 + 364 days'), ['2016']);
    expect(await eval('@2025-01 + 30 days'), ['2025-02']);
    expect(await eval('@2025-01 + 29 days'), ['2025-01']);
    expect(await eval('@2025-01 - 30 days'), ['2024-12']);
    expect(await eval('@2014 + 23 months'), ['2015']);
  });

  test('subtracting converts toward zero first', () async {
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 6.7.2 -
    // (subtraction), verbatim: "converting the time-valued quantity to the
    // highest precision in the partial (removing any decimal value off)
    // and then subtracting from the date/time value". 29 days is 0 months
    // and 45 days is 1. HL7's Java engine subtracts the days and then cuts
    // the result, giving 2024-12, 2012 and 2024-11; it cannot read a
    // minute literal such as @2025-03-07T10:00. 500 ms at second precision
    // is 0 seconds; Java gives 09:59:59Z.
    expect(await eval('@2025-01 - 29 days'), ['2025-01']);
    expect(await eval('@2014 - 23 months'), ['2013']);
    expect(await eval('@2025-01 - 45 days'), ['2024-12']);
    expect(await eval('@2025-03-07T10:00 - 30 seconds'), [
      matches('^2025-03-07T10:00'),
    ]);
    expect(await eval('@2025-03-07T10:00:00Z - 500 milliseconds'), [
      '2025-03-07T10:00:00Z',
    ]);
  });

  test('a Date takes only years, months, weeks or days', () async {
    // N1 6.7.1: "For Date values, the quantity unit must be one of: years,
    // months, weeks, or days". HL7's Java engine adds the hours.
    await expectLater(
      eval('@2025-03-07 + 24 hours'),
      throwsA(isA<PathEngineException>()),
    );
  });

  test('a very large amount is out of range, not wrapped', () async {
    // These wrapped a 64-bit int (213503982 days came back 2024-12-31) or
    // threw an ArgumentError.
    for (final e in [
      '@2025-01-01 + 213503982 days',
      '@2025 + 300000 years',
      '@2025 + 3000000000 years',
      '@2025-01-01T00:00:00Z + 9000000000000000 milliseconds',
      // HL7's official testHackerNumberDateAdd and
      // testHackerNumberDateAddSeconds expect empty for these; N1 6.7,
      // year: "If the resulting year is out of range, an error is thrown."
      '@2015-01-01 + 999999999999999999 years',
      '@2015-01-01T00:00:00Z + 999999999999999999 seconds',
      '@9999-12-31 + 1 day',
      '@0001-01-01 - 1 day',
    ]) {
      await expectLater(
        eval(e),
        throwsA(isA<PathEngineException>()),
        reason: e,
      );
    }
  });

  test('a fraction keeps its own length when added to', () async {
    // .1234 + 1 ms is .1244; it was written .124400.
    expect(
      await eval('@2025-03-07T10:00:00.1234Z + 1 millisecond'),
      ['2025-03-07T10:00:00.1244Z'],
    );
  });

  test('a year out of range is an error', () async {
    // N1 6.7, year: "If the resulting year is out of range,
    // an error is thrown." It threw the model's ArgumentError.
    for (final e in ['@9999-12-31 + 1 day', '@0001-01-01 - 1 day']) {
      await expectLater(
        eval(e),
        throwsA(isA<PathEngineException>()),
        reason: e,
      );
    }
  });

  test('a negative half-hour offset compares right', () async {
    expect(
      await eval('@2015-02-04T10:00:00-03:30 = @2015-02-04T13:30:00Z'),
      ['true'],
    );
  });

  test('an offset after a date is kept (R5 and R6 allow one)', () {
    // R5 profiles-types.json, dateTime: the offset group follows the date.
    // It was read only after a `T`, so + 1 day dropped it.
    final value = SystemDateTime.parse('2025-03-07+05:30')!;
    expect(
      value.plus(TemporalDuration(days: 1)).toDateTimeString(),
      '2025-03-08+05:30',
    );
    expect(SystemDateTime.parse('2025-03Z')!.toDateTimeString(), '2025-03Z');
  });

  test('now(), today() and timeOfDay() give one value per expression',
      () async {
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 5.10 Utility
    // functions, verbatim: "now() should always return the same DateTime
    // in a given expression, timeOfDay() should always return the same
    // Time in a given expression, and today() should always return the
    // same Date in a given expression." Each call read the clock again,
    // so with work between the two calls they differed. The select()
    // makes 1,000 items so that a millisecond passes.
    const ten = '(1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10)';
    const slow = '$ten.select($ten).select($ten).count() > 0';
    for (final f in ['now()', 'timeOfDay()', 'today()']) {
      expect(await eval('$f = iif($slow, $f, {})'), ['true'], reason: f);
    }
  });

  test('sort() orders date-times by time, not by text', () async {
    // FHIRPath continuous build (build.fhir.org/ig/HL7/FHIRPath, 3.1.0-
    // ballot, read 2026-12-14), sort(), verbatim: "the sort uses the
    // default ordering for the type of data in the input collection,
    // using the same comparison semantics as defined for the equals (=)
    // and comparison operators (>, >=, <, <=)." 10:00+05:00 is 05:00Z,
    // before 06:00Z; sorted as text it came second.
    expect(
      await eval(
        '(@2025-03-07T06:00:00Z | @2025-03-07T10:00:00+05:00).sort()',
      ),
      ['2025-03-07T10:00:00+05:00', '2025-03-07T06:00:00Z'],
    );
    expect(
      await eval(
        r'(@2025-03-07T06:00:00Z | @2025-03-07T10:00:00+05:00).sort(-$this)',
      ),
      ['2025-03-07T06:00:00Z', '2025-03-07T10:00:00+05:00'],
    );
    // Same text: "Values that would result in comparison errors must be
    // filtered from the collection prior to sorting." A date and a
    // date-time that day have no order (N1 6.2: different precision is
    // empty).
    await expectLater(
      eval('(@2025-03-07T10:00:00 | @2025-03-07).sort()'),
      throwsA(isA<PathEngineException>()),
    );
    await expectLater(
      eval('(@T10:00:00 | @T10:00).sort()'),
      throwsA(isA<PathEngineException>()),
    );
    expect(await eval('(@T10:00:00 | @T09:30:00).sort()'), [
      '09:30:00',
      '10:00:00',
    ]);
  });

  test('values with no offset compare as written everywhere', () async {
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 6.2, verbatim:
    // "If one value is specified to a different level of precision than
    // the other, the result is empty ( { } )". Two values with no offset
    // are at the common offset (N1 6.1), so 22:00 stays on 03-07. HL7's
    // Java engine (validator_cli, core 7.0.2, TZ=America/New_York) moves
    // it to 03:00Z on 03-08 and answers true; it also reads 02:30 on
    // 2025-03-09, the hour New York skips, as 03:30, so the union below
    // has 1 item and `in` is true there.
    expect(await eval('@2025-03-07 < @2025-03-07T22:00:00'), <String>[]);
    expect(await eval('@2025-03-07 < @2025-03-08T10:00:00'), ['true']);
    expect(
      await eval('(@2025-03-09T02:30:00 | @2025-03-09T03:30:00).count()'),
      ['2'],
    );
    expect(
      await eval(
        '@2025-03-09T02:30:00.combine(@2025-03-09T03:30:00)'
        '.distinct().count()',
      ),
      ['2'],
    );
    expect(
      await eval('@2025-03-09T02:30:00 in (@2025-03-09T03:30:00)'),
      ['false'],
    );
  });

  test('dates that carry an offset do not order in a circle', () {
    // R5 and R6 allow an offset after a date (`2025-03-08+14:00`).
    // Taking a date's offset as the frame made A < B, B < D and A = D for
    // these: 11:00Z is 03-09 at +14:00 and 03-07 at -12:00.
    bool? c(String a, String b, TemporalComparator op) =>
        SystemDateTime.compareStrings(a, b, op);
    const a = '2025-03-08+14:00';
    const b = '2025-03-08T11:00:00Z';
    const d = '2025-03-08-12:00';
    final circle = c(a, b, TemporalComparator.lessThan) == true &&
        c(b, d, TemporalComparator.lessThan) == true &&
        c(a, d, TemporalComparator.lessThan) != true;
    expect(circle, isFalse);
  });

  test('sort() lets the next key decide a tie in time', () async {
    // 10:00 with no offset and the same moment in UTC tie (`<=` and `>=`
    // are true, `=` is empty: HL7's testEquality23), so the second key
    // decides. Stopping at such a tie made the order depend on the input
    // order. The UTC moment is built from the machine's offset now, as the
    // engine reads it.
    final moment = DateTime.utc(
      2025,
      3,
      7,
      10,
    ).subtract(DateTime.now().timeZoneOffset);
    final z = '@${moment.toIso8601String().substring(0, 19)}Z';
    for (final items in [
      "'a2' | 'b' | 'a1'",
      "'a2' | 'a1' | 'b'",
      "'b' | 'a1' | 'a2'",
    ]) {
      expect(
        await eval(
          "($items).sort(iif(\$this = 'b', $z, @2025-03-07T10:00:00), "
          r'$this)',
        ),
        ['a1', 'a2', 'b'],
        reason: items,
      );
    }
  });

  test('a time compares hours first, as a date-time does', () async {
    // FHIRPath N1 6.1: the first precision that differs decides; a
    // missing one after equal ones gives empty. `@T10:00 > @T09:00:00`
    // was empty.
    expect(await eval('@T10:00 > @T09:00:00'), ['true']);
    expect(await eval('@T10:00 = @T09:00:00'), ['false']);
    expect(await eval('@T10:30 > @T10:30:00'), <String>[]);
    expect(await eval('(@T10:00 | @T09:00:00).sort()'), ['09:00:00', '10:00']);
  });

  test('subsetOf() and supersetOf() count membership as in does', () async {
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 5.1.8
    // subsetOf, verbatim: "Membership is determined using the = (Equals)
    // (=) operation." An empty `=` was taken as a match (model deep
    // equality, as HL7's Java engine does): `in` said false and subsetOf
    // true.
    // The same moment as the local time, so the model finds them equal in
    // every zone.
    final moment = DateTime.utc(2025, 3, 8, 10)
        .subtract(DateTime(2025, 3, 8, 10).timeZoneOffset);
    final z = '@${moment.toIso8601String().substring(0, 19)}Z';
    const local = '@2025-03-08T10:00:00';
    expect(await eval('$z in ($local)'), ['false']);
    expect(await eval('($z).subsetOf($local)'), ['false']);
    expect(await eval('($local).supersetOf($z)'), ['false']);
  });

  test('a leap second is the next minute in every comparison', () async {
    // N1 has no rule for `:60`; HL7's Java engine reads it as the first
    // second of the next minute. Left as written for a pair at one
    // offset and rolled over when moved, `=` answered by zone: in UTC the
    // first was false and the count 2, in New York true and 1.
    expect(
      await eval('@2016-12-31T23:59:60Z = @2017-01-01T01:00:00+01:00'),
      ['true'],
    );
    expect(
      await eval('@2016-12-31T23:59:60Z = @2017-01-01T00:00:00Z'),
      ['true'],
    );
    expect(
      await eval(
        '(@2016-12-31T23:59:60Z | @2017-01-01T01:00:00+01:00 | '
        '@2017-01-01T00:00:00Z).count()',
      ),
      ['1'],
    );
  });

  test('a leap second is the next minute in boundaries and toDate()', () async {
    // As in comparisons. HL7's Java engine gives 2017-01-01 for
    // lowBoundary(8) and 2017 for highBoundary(4); cut as written, the
    // value sorted after its own high boundary.
    const leap = '@2016-12-31T23:59:60Z';
    expect(await eval('$leap.lowBoundary(8)'), ['2017-01-01']);
    expect(await eval('$leap.highBoundary(4)'), ['2017']);
    expect(await eval('$leap.toDate()'), ['2017-01-01']);
    expect(await eval('$leap.highBoundary(17)'), ['2017-01-01T00:00:00.999Z']);
    expect(await eval('$leap <= $leap.highBoundary(17)'), ['true']);
    expect(await eval('$leap >= $leap.lowBoundary(17)'), ['true']);
    // At the end of 9999 the next minute is year 10000, past the
    // DateTime range: the boundary functions throw and toDate() is
    // empty. Comparisons still roll it, in every zone, as 0.15.14 did;
    // HL7's Java engine rolls it for `<`, `>`, `<=` and `>=` and throws
    // for `=`, `!=` and `~`.
    const last = '@9999-12-31T23:59:60Z';
    for (final p in [4, 6, 8, 10, 14, 17]) {
      await expectLater(
        eval('$last.lowBoundary($p)'),
        throwsA(isA<PathEngineException>()),
      );
      await expectLater(
        eval('$last.highBoundary($p)'),
        throwsA(isA<PathEngineException>()),
      );
    }
    expect(await eval('$last.toDate()'), <String>[]);
    expect(await eval('$last > @9999-12-31T23:59:59Z'), ['true']);
    expect(await eval('$last = @9999-12-31T19:00:00-05:00'), ['true']);
    expect(
      await eval('@9999-12-31T23:59:60-05:00 = @9999-12-31T19:00:00-10:00'),
      ['true'],
    );
    expect(
      await eval('@9999-12-31T23:59:60.5Z > @9999-12-31T19:00:00-05:00'),
      ['true'],
    );
  });

  test('time = goes part by part, seconds as a decimal', () async {
    // FHIRPath N1 6.1: Time equality considers each precision in order,
    // and seconds with their fraction are one decimal. It compared the
    // text: `@T10:30:00 = @T10:30:00.0` was false (HL7's testLessOrEqual27
    // has `<=` true for that pair) and `@T10:00 = @T10:00:00` false.
    expect(await eval('@T10:30:00 = @T10:30:00.0'), ['true']);
    expect(await eval('(@T10:30:00 | @T10:30:00.0).count()'), ['1']);
    expect(await eval('@T10:00 = @T10:00:00'), <String>[]);
    expect(await eval('@T10:00 ~ @T10:00:00'), ['false']);
    expect(await eval('@T10:30:00 ~ @T10:30:00.0'), ['true']);
    expect(
      await eval('@T10:00:00.10000000000000001 > @T10:00:00.1'),
      ['true'],
    );
  });

  test('distinct() keeps items whose = is empty', () async {
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 5.1.11,
    // verbatim: "Returns a collection containing only the unique items in
    // the input collection. To determine whether two items are the same,
    // the = (Equals) (=) operator is used". Empty is not "the same", as
    // the union operator already reads it. It returned no items at all,
    // as HL7's Java engine does; isDistinct() gave empty.
    const pair = '(@2025-03-07T10:00:00 | @2025-03-07T15:00:00Z)';
    expect(await eval('$pair.count()'), ['2']);
    expect(await eval('$pair.distinct().count()'), ['2']);
    expect(await eval('$pair.isDistinct()'), ['true']);
  });

  for (final zone in [
    'America/New_York',
    'Europe/Amsterdam',
    'Pacific/Kwajalein',
    'Pacific/Apia',
    'America/Havana',
    'Asia/Kolkata',
    'Australia/Sydney',
    'Pacific/Kiritimati',
  ]) {
    test(
      'a time with no offset is local (run in $zone time)',
      () async {
        final result = await Process.run(
          Platform.resolvedExecutable,
          ['run', 'test/tz_probe.dart'],
          environment: {'TZ': zone},
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}${result.stderr}',
        );
        expect(result.stdout.toString().trim(), 'ok');
      },
      // A child `dart run` compiles the package first; under a full suite
      // that can take more than the 30 s default.
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }

  test('a fraction of a second compares as a decimal', () async {
    // R4 allows any number of digits. The first check pins the decimal
    // reading (0.15.13 got it right too). In 0.15.13, 20 digits threw with
    // assertions on and compared false with them off.
    expect(
      await eval(
        '@2025-03-07T10:00:00.1000000001Z > @2025-03-07T10:00:00.2Z',
      ),
      ['false'],
    );
    expect(
      await eval(
        '@2025-03-07T10:00:00.12345678901234567890Z = '
        '@2025-03-07T10:00:00.1234567890123456789Z',
      ),
      ['true'],
    );
  });
}
