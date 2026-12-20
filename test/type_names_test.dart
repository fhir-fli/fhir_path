// Type names in `is`, `as` and `ofType`. FHIRPath 3.0.0
// (hl7.org/fhirpath/STU3, Types and Reflection > Models, read 2026-12-20):
// the context model is searched first, then the System model. A literal
// has a System type (Literals). Expected values are HL7 Java's: the
// validator_cli 7.0.10 `fhirpath` command with R4B loaded (-version 4.3),
// run 2026-12-20, and HL7's tests-fhir-r4b.xml testTypeNames. These run on
// an empty definition cache, so the names resolve from the model's own
// type table.

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

const _patient =
    '''{"resourceType":"Patient","id":"p1","gender":"male","name":[{"given":["Ann"]}]}''';

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJsonString(_patient);
  });

  Future<List<String>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  group('names resolve as FHIRPath 3.0.0 and HL7 Java do', () {
    for (final (expression, expected) in const [
      ("'abc' is string", ['false']),
      ("'abc' is String", ['true']),
      ('1 is integer', ['false']),
      ('1 is Integer', ['true']),
      ("(4 'mg') is Quantity", ['false']),
      ("(4 'mg') is System.Quantity", ['true']),
      ("'abc'.ofType(String).count()", ['1']),
      ("'abc'.ofType(string).empty()", ['true']),
      ('Patient.name.given.first() is string', ['true']),
      ('Patient.name.given.first() is String', ['false']),
      ('(Patient.name.given.first() as FHIR.string)', ['Ann']),
      ('(Patient.name.given.first() as String).empty()', ['true']),
      ('Patient is Resource', ['true']),
      ('(Patient as DomainResource).id', ['p1']),
      ('Patient.gender as code', ['male']),
      ('Patient is Nothing', ['false']),
      // type() gives a System.ClassInfo (Java isSystemValue: not an Element).
      ('Patient.type().ofType(System.ClassInfo).count()', ['1']),
      ('(Patient.type() as System.ClassInfo).count()', ['1']),
      ('Patient.type().is(System.ClassInfo)', ['true']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('a name that is no type is an error in as and ofType', () {
    for (final expression in const [
      'Patient.gender as Code',
      'Patient.gender.as(Code)',
      'Patient.name.given.ofType(FHIR.String)',
      'Patient.id.ofType(Uri)',
      // A constraint names no type (Java TypeManager skips constraints).
      'Patient.ofType(SimpleQuantity)',
    ]) {
      test(expression, () async {
        await expectLater(run(expression), throwsA(isA<PathEngineException>()));
      });
    }
  });

  group('content in another node class', jsonNodeContent);

  group('doNotEnforceAsCaseSensitive (Java fhirPathTypesCaseInsensitive)', () {
    late FHIRPathEngine relaxed;
    setUpAll(() async {
      relaxed = await FHIRPathEngine.create(WorkerContext());
      relaxed.fpContext.doNotEnforceAsCaseSensitive = true;
    });

    Future<List<String>> runRelaxed(String expression) async {
      final result = await relaxed.evaluate(patient, relaxed.parse(expression));
      return [for (final x in result) x.primitiveValue ?? x.fhirType];
    }

    // Java's option: "String is FHIR.string ... and so is FHIR.sTRING".
    for (final (expression, expected) in const [
      ('Patient.gender as Code', ['male']),
      ('Patient.name.given.first() is String', ['true']),
      ("'abc' is String", ['false']),
      ('(Patient.name.given.first() as FHIR.sTRING)', ['Ann']),
    ]) {
      test(expression, () async {
        expect(await runRelaxed(expression), expected);
      });
    }
  });
}

// Content held in another node class is FHIR content, not a System value:
// fhir_validation evaluates its slicing discriminators (`resource is
// Patient`, `value.ofType(Quantity)`) on JsonNode with the R4 binding.
// Java's isSystemValue is false for its validator's element tree.
void jsonNodeContent() {
  late FHIRPathEngine engine;
  final patient = JsonNode.resource(const {
    'resourceType': 'Bundle',
    'type': 'collection',
    'entry': [
      {
        'resource': {'resourceType': 'Patient', 'id': 'p1'},
      },
    ],
  });

  setUpAll(() async => engine = await FHIRPathEngine.create(WorkerContext()));

  for (final (expression, expected) in const [
    ('Bundle.entry.resource is Patient', 'true'),
    ('Bundle.entry.resource.ofType(Patient).count()', '1'),
    ('(Bundle.entry.resource as Patient).id', 'p1'),
  ]) {
    test(expression, () async {
      final r = await engine.evaluate(patient, engine.parse(expression));
      expect([for (final x in r) x.primitiveValue], [expected]);
    });
  }

  // A primitive read from JSON content is FHIR.string, not System.String,
  // as the same value held in fhir_r4's own classes is.
  final person = JsonNode.resource(const {
    'resourceType': 'Patient',
    'active': true,
    'name': [
      {
        'given': ['Ann'],
      },
    ],
  });
  for (final (expression, expected) in const [
    ('Patient.name.given is System.String', 'false'),
    ('Patient.name.given is FHIR.string', 'true'),
    ('Patient.active is System.Boolean', 'false'),
    ('Patient.name.given.ofType(System.String).count()', '0'),
  ]) {
    test(expression, () async {
      final r = await engine.evaluate(person, engine.parse(expression));
      expect([for (final x in r) x.primitiveValue], [expected]);
    });
  }
}
