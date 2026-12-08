import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/json_stub.dart';

/// A cache that counts how often every StructureDefinition is asked for.
class _CountingCache extends CanonicalResourceCache {
  int reads = 0;

  @override
  Future<List<FhirNode>> getStructureDefinitions() {
    reads++;
    return super.getStructureDefinitions();
  }
}

/// HL7's ContextUtilities.allStructures reads every StructureDefinition
/// once and keeps the list (hapifhir/org.hl7.fhir.core 89a4df6d, read
/// 2026-12-08). It was read again for each type it was asked about.
void main() {
  JsonNode sd(String name) => JsonNode.resource({
        'resourceType': 'StructureDefinition',
        'url': 'http://example.org/StructureDefinition/$name',
        'name': name,
        'kind': 'complex-type',
        'derivation': 'specialization',
        'type': name,
      });

  test('every structure definition is read once per context', () async {
    final cache = _CountingCache()..see(sd('A'));
    final context =
        FhirWorkerContext(binding: const StubBinding(), resourceCache: cache);
    expect(await context.allStructures(), hasLength(1));
    await context.allStructures();
    await context.specializedTypeNames();
    expect(cache.reads, 1);
  });

  test('a structure definition loaded through the context is seen', () async {
    final cache = _CountingCache()..see(sd('A'));
    final context =
        FhirWorkerContext(binding: const StubBinding(), resourceCache: cache);
    expect(await context.allStructures(), hasLength(1));
    await context.loadStructureDefinition(sd('B'));
    expect(await context.allStructures(), hasLength(2));
    await context.loadResource(
      JsonNode.resource({...sd('C').json, 'id': 'C'}),
    );
    expect(await context.allStructures(), hasLength(3));
  });
}
