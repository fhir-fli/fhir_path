// Values the engine makes are FHIRPath System values, not FHIR content.
//
// HL7 Java (org.hl7.fhir.core 7.0.10, FHIRPathEngine) marks what it makes
// with noExtensions(); its ClassTypeInfo.isSystemValue then says System.
// Expected values are Java's, measured 2026-12-20 with the validator_cli
// 7.0.10 `fhirpath` command (R4B loaded), except where FHIRPath 3.0.0
// (hl7.org/fhirpath/STU3, read 2026-12-20) gives the type and Java differs:
// `now() : DateTime`, `timeOfDay() : Time` and `abs() : ... | Quantity` are
// System types there; Java returns an unmarked now() and a copied Quantity.

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

const _patient = '''
{"resourceType":"Patient","id":"p1","active":true,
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
      ('today() is System.Date', 'true'),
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
      ("(5 'mg' + 1 'mg') is System.Quantity", 'true'),
      // FHIRPath 3.0.0 signatures (Java differs, see the file comment).
      ('now() is System.DateTime', 'true'),
      ('timeOfDay() is System.Time', 'true'),
      ("(5 'mg').abs() is System.Quantity", 'true'),
      // Content stays content: Java returns a dateTime input as it is.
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
      ("today().type().namespace + '.' + today().type().name", 'System.Date'),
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

  group('JSON content (fhir_validation evaluates on JsonNode)', () {
    final observation = JsonNode.resource(const {
      'resourceType': 'Observation',
      'status': 'final',
      'code': {'text': 'x'},
      'valueQuantity': {
        'value': -5.5,
        'unit': 'mg',
        'system': 'http://unitsofmeasure.org',
        'code': 'mg',
      },
      'component': [
        {
          'code': {'text': 'n'},
          'valueInteger': -3,
        },
      ],
    });
    for (final (expression, expected) in const [
      ('Observation.type().name', 'Observation'),
      ('Observation.status.type().namespace', 'FHIR'),
      ('Observation.component.value.type().name', 'integer'),
      ('(Observation.value as Quantity).abs().value', '5.5'),
      ('(Observation.value as Quantity).abs().code', 'mg'),
      ('Observation.component.value.abs()', '3'),
      ('(Observation.value as Quantity).lowBoundary().code', 'mg'),
    ]) {
      test(expression, () async {
        expect(await run(observation, expression), [expected]);
      });
    }
  });
}
