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
    // A reversed range is caught: the R5/R6 Range invariant's
    // `comparable(...).not() or (low <= high)` part.
    ("(3 'mg').comparable(2 'mg').not() or (3 'mg' <= 2 'mg')", 'false'),
    ('Condition.onset.toQuantity().value', '40.5'),
    ('Condition.onset.convertsToQuantity()', 'true'),
    // Java funcComparable takes fhirType "Quantity" only.
    ("Condition.onset.comparable(1 'a')", 'false'),
  ]) {
    test(expression, () async {
      expect(await run(expression), [expected]);
    });
  }
}
