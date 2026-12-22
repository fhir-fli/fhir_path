// toQuantity() units and value precision, and comparing a FHIR Quantity
// that has a display unit but no UCUM code.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read 2026-12-21),
// toQuantity(), verbatim: numbers give "the UCUM default unit ('1')", and
// "42.toQuantity() // 42 '1'". A string with an unquoted calendar keyword
// ('1 year') is the calendar duration, as fhirpath.js 6.0.0, fhirpathpy and
// Firely SDK 5.13.4 make it (run 2026-12-21; the spec does not say it in so
// many words; HL7 Java 7.0.10 uses the UCUM 'a'). Grey, 2026-12-21.
// FHIR R4B fhirpath.html 2.9.1.3: a FHIR Quantity maps to a System.Quantity
// only "if the FHIR Quantity has a UCUM code"; HL7 Java's sameUnit and
// tests-fhir-r4b.xml testQuantityUnitOnly1 give empty.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

import 'hl7_fhirpath_tests/suite.dart' show loadInput;

void main() {
  late FHIRPathEngine engine;
  final patient = Resource.fromJson(const {'resourceType': 'Patient'});
  final parameters = Resource.fromJson(const {
    'resourceType': 'Parameters',
    'parameter': [
      {
        'name': 'unit-mg',
        'valueQuantity': {'value': 10, 'unit': 'mg'},
      },
      {
        'name': 'unit-text',
        'valueQuantity': {'value': 1, 'unit': 'tablets'},
      },
      {
        'name': 'unit-text-2',
        'valueQuantity': {'value': 2, 'unit': 'tablets'},
      },
      {
        'name': 'ucum-system-no-code',
        'valueQuantity': {
          'value': 5,
          'unit': 'mg',
          'system': 'http://unitsofmeasure.org',
        },
      },
    ],
  });

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String expression, [Resource? on]) async {
    final result =
        await engine.evaluate(on ?? patient, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  for (final (expression, expected) in const [
    (r"'3 \'mg\''.toQuantity().unit", ['mg']),
    ('5.toQuantity().unit', ['1']),
    ("'7'.toQuantity().unit", ['1']),
    ("'1 day'.toQuantity().unit", ['day']),
    ("'4 days'.toQuantity().toString()", ['4 days']),
    ("'1 year'.toQuantity().unit", ['year']),
    ("'1 year'.toQuantity() = 1 year", ['true']),
    ("'1 year'.toQuantity() = 1 'a'", <String>[]),
    ("'1 year'.toQuantity() ~ 1 'a'", ['true']),
    ("'1 month'.toQuantity() = 1 month", ['true']),
    // A calendar month is 30 days (FHIRPath 3.0.0 conversion table), not
    // the synodal month 'mo_s' (29.53 days) it was read as.
    ("'1 month'.toQuantity().toQuantity('d').value", ['30']),
    (r"'1.50 \'mg\''.toQuantity().value", ['1.50']),
    (r"'1.50 \'mg\''.toQuantity().toString()", ["1.50 'mg'"]),
    ('1.0.toQuantity().value', ['1.0']),
    (r"'1 \'wk\''.toQuantity() = 1 week", ['true']),
    ("'1 wk'.toQuantity()", <String>[]),
    // The spec's regex '(?'unit'[^']+)' needs a unit of one character or
    // more.
    (r"'1 \'\''.toQuantity()", <String>[]),
    (r"'1 \'\''.convertsToQuantity()", ['false']),
    // The value as HL7 Java's BigDecimal prints it.
    (r"'+5 \'mg\''.toQuantity().toString()", ["5 'mg'"]),
    ("'007'.toQuantity().toString()", ["7 '1'"]),
    // Different dimensions are not comparable: empty (FHIRPath 3.0.0,
    // Comparison: "units of 'cm2' and 'cm' cannot" be compared).
    ("5 'mg' < 1 'm'", <String>[]),
    ("5 'mg' >= 1 'm'", <String>[]),
    ("5 'mg' < 1 'g'", ['true']),
    // Strings the spec's regex does not match: no exponent, no bare `.5`
    // or `5.` (HL7 Java's isDecimal(v, false) refuses them too).
    (r"'1e3 \'g\''.toQuantity()", <String>[]),
    (r"'1e999999999 \'kg\''.convertsToQuantity()", ['false']),
    (r"'.5 \'g\''.toQuantity()", <String>[]),
    (r"'5. \'g\''.toQuantity()", <String>[]),
    ("'1e3'.toQuantity()", <String>[]),
    (r"'1 \'\'\''.toQuantity()", <String>[]),
    // Compared from the exact value, not a double: digits past 17 count,
    // and 1e21 or 1e-7 still convert (HL7 Java toPlainString).
    ("0.0000001 'g' = 0.1 'ug'", ['true']),
    ("0.0000001 'g' < 1 'ug'", ['true']),
    ("1000000000000000000000 'mg' > 1 'g'", ['true']),
    ("100000000000000000001 'mg' > 100000000000000000 'g'", ['true']),
    ("1 'mg' < 0.0010000000000000000001 'g'", ['true']),
    // = uses the exact value too, so it agrees with < (HL7 Java).
    ("0.0010000000000000000001 'g' = 1 'mg'", ['false']),
    ("1.0000000000000000001 'g' = 1 'g'", ['false']),
    ("1 'g' = 1000 'mg'", ['true']),
    ("1.0 'g' = 1 'g'", ['true']),
  ]) {
    test('$expression is $expected', () async {
      expect(await run(expression), expected);
    });
  }

  // Values too large to write out (HL7 parameters-example-large-exponents:
  // 1e999999999 kg, 1e-999999999 kg, 1e999999999, 1e-999999999,
  // 1e999999999 days) are never expanded: each of these took seconds and
  // gigabytes, or never finished. HL7 Java (isNormalSizeDecimal) gives
  // empty.
  group('values too large to write out', () {
    late Resource large;
    setUpAll(() {
      large = loadInput('parameters-example-large-exponents.xml') as Resource;
    });
    for (final (expression, expected) in const [
      ('Parameters.parameter[2].value.toQuantity()', <String>[]),
      ("Parameters.parameter[3].value.toQuantity() = 1 '1'", <String>[]),
      ("Parameters.parameter[0].value.toQuantity('g')", <String>[]),
      ("Parameters.parameter[1].value.toQuantity('g')", <String>[]),
      ("Parameters.parameter[4].value.toQuantity('h')", <String>[]),
      ('Parameters.parameter[4].value ~ 1 day', ['false']),
      ("Parameters.parameter[1].value < 1 'g'", <String>[]),
      ('Parameters.parameter[2].value.convertsToQuantity()', ['false']),
      ('Parameters.parameter[3].value.convertsToQuantity()', ['false']),
      ('(@T10:00 + Parameters.parameter[4].value).exists()', ['false']),
      ('(@T10:00 - Parameters.parameter[4].value).exists()', ['false']),
      ('(@T10:00 + Parameters.parameter[1].value).exists()', ['false']),
    ]) {
      test(
        expression,
        () async {
          expect(await run(expression, large), expected);
        },
        timeout: const Timeout(Duration(seconds: 20)),
      );
    }
  });

  group('FHIR Quantity with a display unit and no code', () {
    for (final (expression, expected) in const [
      ("Parameters.parameter[0].value > 5 'mg'", <String>[]),
      ("Parameters.parameter[0].value < 50 'mg'", <String>[]),
      ("Parameters.parameter[0].value >= 10 'mg'", <String>[]),
      ("Parameters.parameter[0].value <= 10 'mg'", <String>[]),
      ("Parameters.parameter[0].value = 10 'mg'", <String>[]),
      // A UCUM system but no code: read as unit '1' (HL7 Java), which is
      // not mg, so no comparison.
      ("Parameters.parameter[3].value < 6 'mg'", <String>[]),
      ("Parameters.parameter[3].value <= 5 'mg'", <String>[]),
      ("Parameters.parameter[3].value > 4 'mg'", <String>[]),
      // No code on either side: the units are compared.
      (
        'Parameters.parameter[1].value < Parameters.parameter[2].value',
        ['true'],
      ),
    ]) {
      test(expression, () async {
        expect(await run(expression, parameters), expected);
      });
    }
  });
}
