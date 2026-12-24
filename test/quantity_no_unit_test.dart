// = and ~ on FHIR Quantities with no code and no unit.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read 2026-12-23),
// Quantity Equality, verbatim: implementations "must at least respect
// units, recognizing when units differ"; the spec says nothing of two
// quantities with no unit at all. HL7 Java qtyEqual/qtyEquivalent skip the
// unit check when neither side has a unit (`else if (left.hasUnit() ||
// right.hasUnit())`) and compare the values; fhirpath.js, fhirpathpy and
// Firely agree (run 2026-12-23); a plural calendar word matches the
// singular, as Java calendarUnit does. One side with a unit and the other
// without stays empty for =, as Java and tests-fhir-r4b.xml
// testQuantityUnitVsNoUnitEqual give.

import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  final parameters = Resource.fromJson(const {
    'resourceType': 'Parameters',
    'parameter': [
      {
        'name': 'no-unit',
        'valueQuantity': {'value': 1},
      },
      {
        'name': 'no-unit-2',
        'valueQuantity': {'value': 1.0},
      },
      {
        'name': 'no-unit-3',
        'valueQuantity': {'value': 2},
      },
      {
        'name': 'unit-text',
        'valueQuantity': {'value': 1, 'unit': 'tablets'},
      },
      {
        'name': 'unit-text-other',
        'valueQuantity': {'value': 1, 'unit': 'capsules'},
      },
      {
        'name': 'years-other-system',
        'valueQuantity': {
          'value': 1,
          'unit': 'years',
          'system': 'http://example.org',
        },
      },
      {
        'name': 'year-other-system',
        'valueQuantity': {
          'value': 1,
          'unit': 'year',
          'system': 'http://example.org',
        },
      },
    ],
  });

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String expression) async {
    final result = await engine.evaluate(parameters, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  const p = 'Parameters.parameter';
  for (final (expression, expected) in const [
    ('$p[0].value = $p[1].value', ['true']),
    ('$p[0].value ~ $p[1].value', ['true']),
    ('$p[0].value != $p[1].value', ['false']),
    ('$p[0].value = $p[2].value', ['false']),
    ('$p[0].value ~ $p[2].value', ['false']),
    ('($p[0].value | $p[1].value).count()', ['1']),
    ('$p[0].value = $p[3].value', <String>[]),
    ('$p[3].value = $p[0].value', <String>[]),
    ('$p[0].value ~ $p[3].value', ['false']),
    // Different unit text, no code (HL7 Java, fhirpath.js, fhirpathpy).
    ('$p[3].value ~ $p[4].value', ['false']),
    ('$p[3].value = $p[4].value', <String>[]),
    // Java calendarUnit: a plural calendar word is the singular one.
    ('$p[5].value = $p[6].value', ['true']),
    ('$p[5].value ~ $p[6].value', ['true']),
  ]) {
    test(expression, () async {
      expect(await run(expression), expected);
    });
  }
}
