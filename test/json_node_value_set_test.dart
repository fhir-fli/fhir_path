import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/json_stub.dart';

/// A binding whose toJson converts only its own model's nodes, as the
/// fhir_r4/r5/r6 bindings do (`(node as FhirBase).toJson()`).
class _ModelOnlyBinding extends StubBinding {
  const _ModelOnlyBinding();

  @override
  Map<String, dynamic> toJson(FhirNode node) => node is JsonNode
      ? throw ArgumentError('not a node of this model: $node')
      : throw UnimplementedError();
}

/// A ValueSet the resource cache holds as plain JSON (a JsonNode, which is
/// how fhir_validation loads every package) is read as JSON, whatever the
/// binding's own model is: memberOf on a CodeableConcept threw "type
/// 'JsonNode' is not a subtype of type 'FhirBase'" in the R4 binding.
void main() {
  final codeSystem = JsonNode.resource({
    'resourceType': 'CodeSystem',
    'url': 'http://example.org/cs',
    'content': 'complete',
    'concept': [
      {'code': 'a'},
      {'code': 'z'},
    ],
  });
  final valueSet = JsonNode.resource({
    'resourceType': 'ValueSet',
    'url': 'http://example.org/vs',
    'status': 'active',
    'compose': {
      'include': [
        {
          'system': 'http://example.org/cs',
          'concept': [
            {'code': 'a'},
          ],
        },
      ],
    },
  });

  test('a cached JsonNode ValueSet checks a CodeableConcept', () async {
    final worker = FhirWorkerContext(
      binding: const _ModelOnlyBinding(),
      resourceCache: CanonicalResourceCache()
        ..see(codeSystem)
        ..see(valueSet),
    );
    const member = JsonNode(
      {
        'coding': [
          {'system': 'http://example.org/cs', 'code': 'a'},
        ],
      },
      'CodeableConcept',
    );
    const other = JsonNode(
      {
        'coding': [
          {'system': 'http://example.org/cs', 'code': 'z'},
        ],
      },
      'CodeableConcept',
    );
    final options = ValidationOptions();
    expect(
      (await worker.validateCodeForCodeableConceptValue(
        options,
        member,
        valueSet,
      ))
          .isOk,
      isTrue,
    );
    expect(
      (await worker.validateCodeForCodeableConceptValue(
        options,
        other,
        valueSet,
      ))
          .isOk,
      isFalse,
    );
  });

  test('jsonOf reads a JsonNode as its JSON', () {
    const binding = _ModelOnlyBinding();
    expect(binding.jsonOf(valueSet), same(valueSet.json));
    expect(binding.jsonOf(const JsonNode('x', 'string')), {'value': 'x'});
  });
}
