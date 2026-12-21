// comparable() and the Quantity profiles (Age, Duration, ...).
//
// HL7 Java (org.hl7.fhir.core 7.0.10, FHIRPathEngine): funcComparable reads
// each Quantity's system and code (getNamedValue) and compares UCUM units;
// funcToQuantity and funcIsQuantity accept any `instanceof Quantity`, so a
// FHIR Age is a quantity. HL7 tests-fhir-r4b.xml Comparable1-3.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  late Resource condition;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    condition = Resource.fromJson(const {
      'resourceType': 'Condition',
      'subject': {'reference': 'Patient/p1'},
      'onsetAge': {
        'value': 40.5,
        'unit': 'a',
        'system': 'http://unitsofmeasure.org',
        'code': 'a',
      },
    });
  });

  Future<List<String>> run(String expression) async {
    final result = await engine.evaluate(condition, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  for (final (expression, expected) in const [
    ("3 'mg'.comparable(2 'mg')", 'true'),
    ("1 'cm'.comparable(1 '[in_i]')", 'true'),
    ("1 'cm'.comparable(1 '[s]')", 'false'),
    ("1 'cm'.comparable(1 's')", 'false'),
    // R5 rng-2 (hl7.fhir.r5.core 5.0.0 StructureDefinition-Range) with
    // low 3.0 mg and high 2.0 mg: a reversed range now fails it. Main
    // gave true (comparable() was false, so the rule passed).
    (
      "(3.0 'mg').lowBoundary().comparable((2.0 'mg').highBoundary()).not()"
          " or ((3.0 'mg').lowBoundary() <= (2.0 'mg').highBoundary())",
      'false',
    ),
    (
      "(3 'g').lowBoundary().comparable((2 'mg').highBoundary()).not()"
          " or ((3 'g').lowBoundary() <= (2 'mg').highBoundary())",
      'false',
    ),
    // Units that are not comparable: the rule passes.
    (
      "(3 'mg').lowBoundary().comparable((2 's').highBoundary()).not()"
          " or ((3 'mg').lowBoundary() <= (2 's').highBoundary())",
      'true',
    ),
    ('Condition.onset.toQuantity().value', '40.5'),
    ('Condition.onset.convertsToQuantity()', 'true'),
    // Java funcComparable takes fhirType "Quantity" only.
    ("Condition.onset.comparable(1 'a')", 'false'),
  ]) {
    test(expression, () async {
      expect(await run(expression), [expected]);
    });
  }

  test('an unsignedInt converts to a Quantity (Java IntegerType)', () async {
    final group = Resource.fromJson(const {
      'resourceType': 'Group',
      'type': 'person',
      'actual': true,
      'quantity': 3,
    });
    final r = await engine.evaluate(
      group,
      engine.parse('Group.quantity.convertsToQuantity()'),
    );
    expect([for (final x in r) x.primitiveValue], ['true']);
  });
}
