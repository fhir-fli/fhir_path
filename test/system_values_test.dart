// Values the engine makes are FHIRPath System values, not FHIR content.
//
// HL7 Java (org.hl7.fhir.core 7.0.10, FHIRPathEngine) marks what it makes
// with noExtensions(); its ClassTypeInfo.isSystemValue then says System.
// Expected values are Java's, measured 2026-12-20 with the validator_cli
// 7.0.10 `fhirpath` command (R4B loaded), except where FHIRPath 3.0.0
// (hl7.org/fhirpath/STU3, read 2026-12-20) gives the type and Java differs:
// `now() : DateTime`, `timeOfDay() : Time` and `abs() : ... | Quantity` are
// System types there; Java returns an unmarked now() and a copied Quantity.
// today(), now(), timeOfDay() and JSON content are tested in the bindings
// (fhir_r4/r5/r6_path test/system_values_test.dart): the binding makes them.

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

const _patient = '''
{"resourceType":"Patient","id":"p1","active":true,"multipleBirthInteger":2,
"deceasedDateTime":"2021-02-03T04:05:06Z","meta":{"lastUpdated":"2022-01-01T00:00:00Z"},
"birthDate":"2020-01-01","name":[{"given":["Ann"]}]}''';

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJsonString(_patient);
  });

  Future<List<String>> run(FhirNode on, String expression) async {
    final result = await engine.evaluate(on, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  group('results the engine makes are System values (HL7 Java)', () {
    for (final (expression, expected) in const [
      ("'a '.trim() is System.String", 'true'),
      ("'a,b'.split(',').first() is System.String", 'true'),
      ("('a' | 'b').join(',') is System.String", 'true'),
      ('true.not() is System.Boolean', 'true'),
      ('1.5.round() is System.Decimal', 'true'),
      ("'1'.convertsToInteger() is System.Boolean", 'true'),
      ("'a'.encode('base64') is System.String", 'true'),
      ('1.5.precision() is System.Integer', 'true'),
      ('@2020-01-01.toDateTime() is System.DateTime', 'true'),
      ('1.toQuantity() is System.Quantity', 'true'),
      (r"'5 \'mg\''.toQuantity() is System.Quantity", 'true'),
      ('(1 | 2).sum() is System.Integer', 'true'),
      // One item read from content: still a new System value.
      ('Patient.multipleBirthInteger.sum() is System.Integer', 'true'),
      ('Patient.multipleBirthInteger.sum()', '2'),
      ('Patient.deceasedDateTime.toDateTime() is System.DateTime', 'true'),
      ('Patient.deceasedDateTime.toDateTime()', '2021-02-03T04:05:06Z'),
      ('Patient.meta.lastUpdated.toDateTime() is System.DateTime', 'true'),
      ("(5 'mg' + 1 'mg') is System.Quantity", 'true'),
      // FHIRPath 3.0.0 signature (Java differs, see the file comment).
      ("(5 'mg').abs() is System.Quantity", 'true'),
      // Content read from the resource stays FHIR content.
      ('Patient.birthDate is FHIR.date', 'true'),
      ('Patient.name.given.first() is System.String', 'false'),
    ]) {
      test(expression, () async {
        expect(await run(patient, expression), [expected]);
      });
    }
  });

  group('type() names the namespace as Java ClassTypeInfo does', () {
    for (final (expression, expected) in const [
      ("'a'.type().namespace", 'System'),
      ("'a '.trim().type().name", 'String'),
      ('Patient.birthDate.type().namespace', 'FHIR'),
      ('Patient.birthDate.type().name', 'date'),
      ('Patient.type().name', 'Patient'),
      ('Patient.type().namespace', 'FHIR'),
    ]) {
      test(expression, () async {
        expect(await run(patient, expression), [expected]);
      });
    }
  });
}
