// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18) rules for
// conversions on several items, sum() of Quantities, and log() of a zero or
// negative number; each quoted where it is tested.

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

  // Conversion, each to... and convertsTo...: "If the input collection
  // contains multiple items, the evaluation of the expression will end and
  // signal an error to the calling environment."
  group('a conversion on several items is an error', () {
    for (final expression in const [
      "('1' | '2').toInteger()",
      '(1 | 2).toDecimal()',
      '(1 | 2).toString()',
      "('true' | 'false').toBoolean()",
      "('1 mg' | '2 mg').toQuantity()",
      "('2020' | '2021').toDate()",
      "('2020' | '2021').toDateTime()",
      "('10:00' | '11:00').toTime()",
      "('1' | '2').convertsToInteger()",
      '(1 | 2).convertsToDecimal()',
      '(1 | 2).convertsToString()',
      "('true' | 'false').convertsToBoolean()",
      "('1 mg' | '2 mg').convertsToQuantity()",
      "('2020' | '2021').convertsToDate()",
      "('2020' | '2021').convertsToDateTime()",
      "('10:00' | '11:00').convertsToTime()",
    ]) {
      test('$expression is an error', () {
        expect(() => run(expression), throwsA(isA<PathEngineException>()));
      });
    }

    test('one item still converts', () async {
      expect((await run("'1'.toInteger()")).single.primitiveValue, '1');
      expect(
        (await run("'1'.convertsToInteger()")).single.primitiveValue,
        'true',
      );
    });
  });

  // sum(): "Accepts input collections with items of type: Integer, Long,
  // Decimal or Quantity." Example: "( 1.0 'mg' | 2.0 'mg' | 3.0 'mg' |
  // 4.0 'mg' | 5.0 'mg' ).sum() // 15.0 'mg'".
  group('sum() of Quantities', () {
    // The code, or for a calendar year or month (no UCUM code) the unit.
    String show(FhirBase q) => '${q.getChildByName('value')?.primitiveValue} '
        '${q.getChildByName('code')?.primitiveValue ?? q.getChildByName('unit')?.primitiveValue}';

    for (final (expression, expected) in const [
      (
        "( 1.0 'mg' | 2.0 'mg' | 3.0 'mg' | 4.0 'mg' | 5.0 'mg' ).sum()",
        '15.0 mg'
      ),
      ("(1 'mg' | 2 'mg').sum()", '3 mg'),
      // Units convert as they do for +: fhirpath.js gives 1500 'mg'.
      ("(1 'g' | 500 'mg').sum()", '1500 mg'),
    ]) {
      test(expression, () async {
        final result = await run(expression);
        expect(result, hasLength(1));
        expect(show(result.single), expected);
      });
    }

    test('one Quantity is itself', () async {
      expect(show((await run("(4 'mg').sum()")).single), '4 mg');
    });

    // FHIR's Age is a Quantity: fhirpath.js 6.0.0 sums two Ages to 7 'a'.
    test('FHIR Age values sum, and add with +', () async {
      Map<String, Object> condition(String id, int years) => {
            'resourceType': 'Condition',
            'id': id,
            'subject': {'reference': 'Patient/p'},
            'onsetAge': {
              'value': years,
              'unit': 'a',
              'system': 'http://unitsofmeasure.org',
              'code': 'a',
            },
          };
      final bundle = Resource.fromJson({
        'resourceType': 'Bundle',
        'type': 'collection',
        'entry': [
          {'resource': condition('c1', 3)},
          {'resource': condition('c2', 4)},
        ],
      });
      Future<List<FhirBase>> on(String e) async => [
            for (final x in await engine.evaluate(bundle, engine.parse(e)))
              x as FhirBase,
          ];
      // An Age of code 'a' reads as years (hl7.org/fhir/R4B/fhirpath.html 2.9.1.3 and R5 2.1.9.1.3, read 2026-12-24, "Use of FHIR
      // Quantity"), so 3 'a' + 4 'a' is 7 years, as `3 years + 4 years` is.
      expect(
        show((await on('Bundle.entry.resource.onset.sum()')).single),
        '7 years',
      );
      expect(
        show(
          (await on(
            'Bundle.entry[0].resource.onset + Bundle.entry[1].resource.onset',
          ))
              .single,
        ),
        '7 years',
      );
    });

    // A Quantity with no value makes the total unknown, alone or not.
    test('a Quantity with no value gives empty', () async {
      final obs = Resource.fromJson(const {
        'resourceType': 'Observation',
        'id': 'o',
        'status': 'final',
        'code': {'text': 'x'},
        'valueQuantity': {
          'unit': 'g',
          'system': 'http://unitsofmeasure.org',
          'code': 'g',
        },
      });
      for (final e in const [
        'Observation.value.sum()',
        "(Observation.value | 1 'g').sum()",
      ]) {
        expect(await engine.evaluate(obs, engine.parse(e)), isEmpty, reason: e);
      }
    });

    // "All items in the input collection SHALL be the same type, otherwise
    // an exception is thrown."
    test("(1 'mg' | 2).sum() is an error", () {
      expect(
        () => run("(1 'mg' | 2).sum()"),
        throwsA(isA<PathEngineException>()),
      );
    });
  });

  // log(): "If the input is 0 or negative, the evaluation will end and
  // signal an error to the calling environment. If the base argument is 0
  // or negative, the evaluation will end and signal an error to the calling
  // environment."
  group('log()', () {
    for (final expression in const [
      '16.log(0)',
      '16.log(-2)',
      '0.log(10)',
      '(-1).log(10)',
      '0.0.log(2)',
    ]) {
      test('$expression is an error', () {
        expect(() => run(expression), throwsA(isA<PathEngineException>()));
      });
    }

    test('the specification examples are unchanged', () async {
      expect((await run('16.log(2)')).single.primitiveValue, '4.0');
      expect((await run('100.0.log(10.0)')).single.primitiveValue, '2.0');
    });
  });

  // FHIR's Quantity kinds (Age, Duration, ...) are Quantities for + and -:
  // Math, - (subtraction) "is the same as adding with a negative value",
  // and Date/Time Arithmetic takes "a Quantity with a time-valued unit".
  group('FHIR Quantity kinds in + and -', () {
    late Resource bundle;
    setUpAll(() {
      Map<String, Object> condition(String id, int years) => {
            'resourceType': 'Condition',
            'id': id,
            'subject': {'reference': 'Patient/p'},
            'onsetAge': {
              'value': years,
              'unit': 'a',
              'system': 'http://unitsofmeasure.org',
              'code': 'a',
            },
          };
      bundle = Resource.fromJson({
        'resourceType': 'Bundle',
        'type': 'collection',
        'entry': [
          {'resource': condition('c1', 3)},
          {'resource': condition('c2', 4)},
          {
            'resource': {
              'resourceType': 'MedicationRequest',
              'id': 'm',
              'status': 'active',
              'intent': 'order',
              'subject': {'reference': 'Patient/p'},
              'medicationCodeableConcept': {'text': 'x'},
              'dispenseRequest': {
                'expectedSupplyDuration': {
                  'value': 7,
                  'unit': 'd',
                  'system': 'http://unitsofmeasure.org',
                  'code': 'd',
                },
              },
            },
          },
        ],
      });
    });
    const a = 'Bundle.entry[0].resource.onset';
    const b = 'Bundle.entry[1].resource.onset';
    const d = 'Bundle.entry[2].resource.dispenseRequest.expectedSupplyDuration';
    // The Ages read as years (hl7.org/fhir/R4B/fhirpath.html 2.9.1.3 and R5 2.1.9.1.3, read 2026-12-24, "Use of FHIR Quantity"), and a
    // calendar year and the UCUM year 'a' do not combine (FHIRPath 3.0.0 (hl7.org/fhirpath/STU3, saved text, read 2026-12-25), verbatim:
    // "1 year = 1 'a' // empty ({ }) ; calendar/UCUM year is not
    // comparable"), so these two are empty, as `3 years - 1 'a'` is.
    for (final (expression, expected) in const <(String, String?)>[
      ('$b - $a', '1'),
      ("$a - 1 'a'", null),
      ("5 'a' - $a", null),
      ('$a - 1 year', '2'),
      ('@2020-01-01 + $d', '2020-01-08'),
      ('@2020-01-08 - $d', '2020-01-01'),
    ]) {
      test(expression, () async {
        final r = await engine.evaluate(bundle, engine.parse(expression));
        if (expected == null) {
          expect(r, isEmpty);
          return;
        }
        final x = r.single as FhirBase;
        expect(
          x.getChildByName('value')?.primitiveValue ?? x.primitiveValue,
          expected,
        );
      });
    }
  });
}
