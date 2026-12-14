import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/stub_model.dart';

/// `value` on a primitive is its text, as a FHIR string. HL7's models give
/// every primitive this property though its JSON has no `value` key
/// (org.hl7.fhir.r4b.model PrimitiveType.getProperty, org.hl7.fhir.core
/// 7.0.2: `new StringType(getValueAsString())`). Every expected result here
/// was measured with validator_cli 7.0.2's `fhirpath` command on the same
/// Patient (R4). Before the fix each of these found nothing: HL7's
/// validator picks a slice by a primitive pattern with
/// `where(value = '…')`, so no entry ever matched such a slice.
void main() {
  final patient = JsonNode.resource({
    'resourceType': 'Patient',
    'id': 'p',
    'active': true,
    'gender': 'male',
    'birthDate': '2000-01-01',
    'name': [
      {
        'given': ['A', 'B'],
      },
    ],
  });

  Future<List<FhirNode>> eval(String expression) async {
    final engine = await FHIRPathEngine.create(StubWorkerContext());
    return engine.evaluate(patient, engine.parse(expression));
  }

  Future<List<String?>> texts(String expression) async =>
      [for (final n in await eval(expression)) n.primitiveValue];

  test("a primitive's value is its text", () async {
    expect(await texts('birthDate.value'), ['2000-01-01']);
    expect(await texts('active.value'), ['true']);
  });

  // HL7 gives `birthDate.value is System.String` as false: the value is
  // FHIR's string, which the engine makes with its factory's string().
  test('the text is a FHIR string', () async {
    final value = await eval('birthDate.value');
    expect([for (final n in value) n.fhirType], ['string']);
  });

  test('the value of that string is the same text', () async {
    expect(await texts('birthDate.value.value'), ['2000-01-01']);
  });

  test('a value compares as a slice discriminator compares it', () async {
    expect(await texts("gender.value = 'male'"), ['true']);
    expect(await texts("name.given.where(value = 'A').exists()"), ['true']);
    expect(await texts("name.given.where(value = 'C').exists()"), ['false']);
  });

  group('a primitive with no text', () {
    // Measured the same way on a second Patient. HL7's element model gives
    // `value` only when there is text (Element.getProperty, 7.0.2 line 426:
    // `!Utilities.noString(value)`).
    final other = JsonNode.resource({
      'resourceType': 'Patient',
      'id': 'p2',
      '_birthDate': {
        'extension': [
          {'url': 'http://example.org/x', 'valueString': 'y'},
        ],
      },
      'name': [
        {
          'family': '',
          'given': ['A', null],
          '_given': [
            null,
            {
              'extension': [
                {'url': 'http://example.org/x', 'valueString': 'z'},
              ],
            },
          ],
        },
      ],
    });

    Future<List<String?>> on(String expression) async {
      final engine = await FHIRPathEngine.create(StubWorkerContext());
      final result = await engine.evaluate(other, engine.parse(expression));
      return [for (final n in result) n.primitiveValue];
    }

    test('has no value', () async {
      expect(await on('birthDate.value.exists()'), ['false']);
      expect(await on('name.given.count()'), ['2']);
      expect(await on('name.given.value'), ['A']);
      // An empty string is no text either (measured: HL7 gives
      // `name.family.exists()` true and `name.family.value.exists()` false).
      expect(await on('name.family.exists()'), ['true']);
      expect(await on('name.family.value.exists()'), ['false']);
    });
  });
}
