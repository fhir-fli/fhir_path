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

  for (final zone in [
    'America/New_York',
    'Europe/Amsterdam',
    'Pacific/Kwajalein',
    'Pacific/Apia',
    'America/Havana',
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
