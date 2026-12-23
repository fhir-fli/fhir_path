// = and ~ on complex values read through fhir_node's JsonNode, the element
// model fhir_validation evaluates invariants on. Without a type table it
// names a complex element's type after the element, and reads 5 as integer
// and 5.0 as decimal; neither may make equal values unequal (FHIRPath
// 3.0.0 = (Equals), verbatim: "Decimal: values must be equal, trailing
// zeroes after the decimal are ignored"; read 2026-12-22).

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  final patient = JsonNode.resource(const {
    'resourceType': 'Patient',
    'managingOrganization': {'reference': 'Organization/1'},
    'generalPractitioner': [
      {'reference': 'Organization/1'},
    ],
    'contact': [
      {
        'organization': {'reference': 'Organization/1'},
      },
    ],
  });
  final observation = JsonNode.resource(const {
    'resourceType': 'Observation',
    'status': 'final',
    'code': {'text': 'x'},
    'component': [
      {
        'code': {'text': 'a'},
        'valueQuantity': {'value': 5, 'unit': 'mg'},
      },
      {
        'code': {'text': 'a'},
        'valueQuantity': {'value': 5.0, 'unit': 'mg'},
      },
    ],
  });

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(FhirNode on, String expression) async {
    final result = await engine.evaluate(on, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  for (final (expression, expected) in const [
    ('Patient.managingOrganization = Patient.generalPractitioner', ['true']),
    ('Patient.managingOrganization ~ Patient.generalPractitioner', ['true']),
    ('Patient.contact.organization = Patient.managingOrganization', ['true']),
    (
      '(Patient.managingOrganization | Patient.generalPractitioner).count()',
      ['1'],
    ),
  ]) {
    test(expression, () async {
      expect(await run(patient, expression), expected);
    });
  }

  for (final (expression, expected) in const [
    ('Observation.component[0] = Observation.component[1]', ['true']),
    ('Observation.component[0] ~ Observation.component[1]', ['true']),
    ('Observation.component.distinct().count()', ['1']),
  ]) {
    test(expression, () async {
      expect(await run(observation, expression), expected);
    });
  }
}
