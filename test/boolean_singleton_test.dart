// A single non-Boolean item where a Boolean is expected is true.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read 2026-12-23),
// Singleton Evaluation of Collections, verbatim: "IF the collection
// contains a single node AND the expected input type is Boolean THEN The
// collection evaluates to true". The Conversion table makes Integer,
// Decimal and String to Boolean "Explicit", so 0 and 'false' become false
// only through toBoolean(). HL7 Java (asBool(List), convertToBoolean),
// fhirpath.js and Firely agree (run 2026-12-23); tests-fhir-r4b.xml
// testIntegerBooleanNotTrue: `(0).not() = false` is true.

import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  final patient = Resource.fromJson(const {
    'resourceType': 'Patient',
    'active': false,
  });
  // A boolean with only an extension: one node with no value to convert,
  // so it "evaluates to true" (Firely agrees; fhirpath.js and fhirpathpy
  // give empty; HL7 Java gives false or fails).
  final valueless = Resource.fromJson(const {
    'resourceType': 'Patient',
    '_active': {
      'extension': [
        {'url': 'http://example.org/x', 'valueBoolean': true},
      ],
    },
  });

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  for (final (expression, expected) in const [
    ('(0).not()', ['false']),
    ('(1).not()', ['false']),
    ('(0.0).not()', ['false']),
    ("('false').not()", ['false']),
    ("('').not()", ['false']),
    ('(0 and true)', ['true']),
    ('(false or 0)', ['true']),
    ('(0 implies false)', ['false']),
    ("iif(0, 'y', 'n')", ['y']),
    ('Patient.where(0).count()', ['1']),
    // Booleans keep their value; toBoolean() still converts.
    ('Patient.active.not()', ['true']),
    ('(0).toBoolean().not()', ['true']),
    ("('false').toBoolean().not()", ['true']),
    ('{}.not()', <String>[]),
    ('(0 xor false)', ['true']),
    ('(0 xor true)', ['false']),
    ('Patient.exists(0)', ['true']),
    ('Patient.select(0).all(\$this)', ['true']),
  ]) {
    test(expression, () async {
      expect(await run(expression), expected);
    });
  }

  test('several items where a Boolean is expected is an error', () async {
    expect(() => run('(1 | 2).not()'), throwsA(anything));
  });

  test('evaluateToBoolean: a boolean with no value is true', () async {
    final node = engine.parse('Patient.active');
    expect(
      await engine.evaluateToBoolean(
        valueless,
        valueless,
        valueless,
        valueless,
        node,
      ),
      isTrue,
    );
  });

  test('evaluateToBoolean: a single non-Boolean is true', () async {
    final node = engine.parse('0');
    expect(
      await engine.evaluateToBoolean(patient, patient, patient, patient, node),
      isTrue,
    );
  });
}
