// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18) rules for
// string functions on several items, dateTime boundaries at 10 and 12
// digits, and calendar duration arithmetic, equality and comparison; each
// quoted where it is tested.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJson(const {'resourceType': 'Patient', 'id': 'p'});
  });

  Future<List<FhirBase>> run(String expression) async => [
        for (final x
            in await engine.evaluate(patient, engine.parse(expression)))
          x as FhirBase,
      ];

  Future<String?> one(String expression) async {
    final result = await run(expression);
    return result.isEmpty ? null : result.single.primitiveValue;
  }

  // String Manipulation: "The functions in this section operate on
  // collections with a single item. If there is more than one item, or an
  // item that is not a String, the evaluation of the expression will end
  // and signal an error to the calling environment."
  group('a string function on several strings is an error', () {
    for (final call in const [
      "indexOf('a')",
      'substring(0)',
      "startsWith('a')",
      "endsWith('a')",
      "contains('a')",
      'upper()',
      'lower()',
      "replace('a', 'x')",
      "matches('a')",
      "matchesFull('a')",
      "replaceMatches('a', 'x')",
      'length()',
      'toChars()',
      "encode('hex')",
      "decode('hex')",
      "escape('html')",
      "unescape('html')",
      'trim()',
      "split(',')",
    ]) {
      final expression = "('a' | 'b').$call";
      test('$expression is an error', () {
        expect(() => run(expression), throwsA(isA<PathEngineException>()));
      });
    }

    test('one string still works, and join() takes several', () async {
      expect(await one("'a'.upper()"), 'A');
      expect(await one("('a' | 'b').join(',')"), 'a,b');
    });
  });

  // lowBoundary/highBoundary: precision is "the number of digits of
  // precision" (precision(): "@2014-01-05T10:30:00.000.precision() // 17"),
  // so 10 is yyyyMMddHH and 12 is yyyyMMddHHmm.
  group('dateTime boundaries at 10 and 12 digits', () {
    final cases = {
      '@2014-01-01T08:30-05:00.highBoundary(10)': '2014-01-01T08-05:00',
      '@2014-01-01T08:30-05:00.lowBoundary(10)': '2014-01-01T08-05:00',
      '@2014-01-01T08:30:15Z.highBoundary(12)': '2014-01-01T08:30Z',
      '@2014-01-01T08:30Z.lowBoundary(12)': '2014-01-01T08:30Z',
      '@2014-01-01T08.lowBoundary(8)': '2014-01-01',
    };
    for (final e in cases.entries) {
      test('${e.key} is ${e.value}', () async {
        expect(await one(e.key), e.value);
      });
    }
  });

  // + (addition): "Quantity addition with month or year units requires
  // explicit conversion, otherwise the result is empty." Examples
  // "1 year + 12 months // empty ( {} )" and "1 year + 12 'mo' // empty".
  group('calendar year and month do not add across units', () {
    for (final expression in const [
      '1 year + 12 months',
      "1 year + 12 'mo'",
      '1 month - 30 days',
      '2 years - 1 month',
    ]) {
      test('$expression is empty', () async {
        expect(await run(expression), isEmpty);
      });
    }

    test('the same unit still adds', () async {
      final r = await run('1 year + 1 year');
      expect(r.single.getChildByName('value')!.primitiveValue, '2');
    });

    test('week and below still convert, per the spec examples', () async {
      final r = await run('1 week + 14 days');
      expect(r.single.getChildByName('value')!.primitiveValue, '21');
    });
  });

  // Quantity Equality: "When comparing time-valued quantities the quantity
  // values must be converted to the least granular unit (without changing
  // code system)", with "1 year = 12 months // true", "1 year = 1 'a' //
  // empty", "1 year = 12 'mo' // empty", and "1 year ≠ 360 days".
  group('calendar durations compare by the conversion table', () {
    final cases = <String, String?>{
      '1 year = 12 months': 'true',
      '1 year != 12 months': 'false',
      '1.5 years = 18 months': 'true',
      '1 year = 365 days': 'true',
      '1 year = 360 days': 'false',
      '1 month = 30 days': 'true',
      '1 hour = 60 minutes': 'true',
      '1 year = 1 years': 'true',
      '1 year < 13 months': 'true',
      '13 months > 1 year': 'true',
      '1 year <= 12 months': 'true',
      '1 year >= 365 days': 'true',
      '1 year <= 364 days': 'false',
      '1 month < 31 days': 'true',
      '1 year < 1 years': 'false',
      "1 year = 1 'a'": null,
      "1 year = 12 'mo'": null,
      "1 'a' < 1 year": null,
      "1 year = 365 'd'": null,
    };
    for (final e in cases.entries) {
      test('${e.key} is ${e.value ?? 'empty'}', () async {
        expect(await one(e.key), e.value);
      });
    }

    // Union removes duplicates by equality; this overflowed the stack.
    test('(1 year | 12 months) is one item', () async {
      expect(await one('(1 year | 12 months).count()'), '1');
    });
  });

  group('comparable() on calendar durations', () {
    test('1 year.comparable(12 months) is true', () async {
      expect(await one('1 year.comparable(12 months)'), 'true');
    });
    test("1 year.comparable(1 'a') is false", () async {
      expect(await one("1 year.comparable(1 'a')"), 'false');
    });
  });

  // Unit text alone, no code: 'ms' is not a plural of 'm'.
  group('quantities with unit text only', () {
    Future<String?> equal(String a, String b) async {
      final obs = Resource.fromJson({
        'resourceType': 'Observation',
        'status': 'final',
        'code': {'text': 'x'},
        'component': [
          {
            'code': {'text': 'a'},
            'valueQuantity': {'value': 1, 'unit': a},
          },
          {
            'code': {'text': 'b'},
            'valueQuantity': {'value': 1, 'unit': b},
          },
        ],
      });
      final r = await engine.evaluate(
        obs,
        engine.parse(
          'Observation.component[0].value = Observation.component[1].value',
        ),
      );
      return r.isEmpty ? null : r.single.primitiveValue;
    }

    test("1 'ms' text = 1 'm' text is empty", () async {
      expect(await equal('ms', 'm'), isNull);
    });
    test("1 'tablets' text = 1 'tablets' text is true", () async {
      expect(await equal('tablets', 'tablets'), 'true');
    });
  });

  // A unit UCUM does not know compares by code; this overflowed the stack.
  group('quantities with the same unknown unit', () {
    test("2 'foo' = 2 'foo' is true", () async {
      expect(await one("2 'foo' = 2 'foo'"), 'true');
    });
    test("2 'foo' = 3 'foo' is false", () async {
      expect(await one("2 'foo' = 3 'foo'"), 'false');
    });
    test("2 'foo' = 2 'bar' is empty", () async {
      expect(await one("2 'foo' = 2 'bar'"), isNull);
    });
  });
}
