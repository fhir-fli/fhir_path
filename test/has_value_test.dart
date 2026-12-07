import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/stub_model.dart';

/// R4B fhirpath.html 2.9.1.5 (read 2026-12-06, hl7.org/fhir/R4B): "hasValue()
/// : Boolean Returns true if the input collection contains a single value
/// which is a FHIR primitive, and it has a primitive value". HL7's
/// FHIRPathEngine.funcHasValue (hapifhir/org.hl7.fhir.core 89a4df6d) asks
/// only a primitive for its text. Here a complex item's text was never
/// blank, so hasValue() was true for any one complex item, and ele-1 held
/// for a HumanName with only an id.
void main() {
  Future<List<String?>> hasValue(StubNode node) async {
    final engine = await FHIRPathEngine.create(StubWorkerContext());
    final result = await engine.evaluate(node, engine.parse('hasValue()'));
    return [for (final n in result) n.primitiveValue];
  }

  test('a complex item has no value', () async {
    final name = StubNode(
      'HumanName',
      children: {
        'id': [StubNode('id', value: 'x')],
      },
    );
    expect(await hasValue(name), ['false']);
  });

  test('a primitive with a value has one', () async {
    expect(await hasValue(StubNode('string', value: 'x')), ['true']);
  });
}
