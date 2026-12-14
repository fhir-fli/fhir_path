import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart' as r4;
import 'package:fhir_r4_path/fhir_r4_path.dart' as r4p;
import 'package:test/test.dart';

import 'support/stub_model.dart';

/// `value` on a primitive is its text, as a FHIR string, when it has text.
/// HL7's validator reads JSON into its element model, which gives this
/// property though the JSON has no `value` key (org.hl7.fhir.core 7.0.2,
/// org.hl7.fhir.r5.elementmodel Element.getProperty, line 426:
/// `!Utilities.noString(value)`, then `new StringType(value)`). Every
/// expected result here
/// was measured with validator_cli 7.0.2's `fhirpath` command (R4), on this
/// Patient or one with the same elements. Before the fix the value tests
/// found nothing: HL7's
/// validator picks a slice by a primitive pattern with
/// `where(value = '…')`, so no entry ever matched such a slice.
void main() {
  final patientJson = <String, dynamic>{
    'resourceType': 'Patient',
    'id': 'p',
    'text': {
      'status': 'generated',
      'div': '<div xmlns="http://www.w3.org/1999/xhtml">hi</div>',
    },
    'active': true,
    'gender': 'male',
    'birthDate': '2000-01-01',
    'name': [
      {
        'given': ['A', 'B'],
      },
    ],
  };
  final patient = JsonNode.resource(patientJson);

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

  // JSON does not say a div is xhtml: untyped, a JsonNode reads it as a
  // string, as its documentation says, so it is typed here by a table.
  test('a narrative div has no value', () async {
    final typedDiv = JsonNode.resource(
      patientJson,
      elementTypes: const {'*.div': 'xhtml'},
    );
    final engine = await FHIRPathEngine.create(StubWorkerContext());
    final result = await engine.evaluate(
      typedDiv,
      engine.parse('text.div.value.exists()'),
    );
    expect([for (final n in result) n.primitiveValue], ['false']);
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

    // JsonNode does not see a primitive given only by `_birthDate`, so
    // only the typed model below tests that one.
    test('has no value', () async {
      expect(await on('name.given.count()'), ['2']);
      expect(await on('name.given.value'), ['A']);
      // An empty string is no text either (measured: HL7 gives
      // `name.family.exists()` true and `name.family.value.exists()` false).
      expect(await on('name.family.exists()'), ['true']);
      expect(await on('name.family.value.exists()'), ['false']);
    });
  });

  group('on the typed R4 model', () {
    final typed = r4.Patient.fromJson(patientJson);

    Future<List<FhirNode>> evalTyped(String expression) async {
      final engine = await FHIRPathEngine.create(r4p.WorkerContext());
      return engine.evaluate(typed, engine.parse(expression));
    }

    test("a primitive's value is its text, a FHIR string", () async {
      final value = await evalTyped('birthDate.value');
      expect([for (final n in value) n.primitiveValue], ['2000-01-01']);
      expect([for (final n in value) n.fhirType], ['string']);
      final isSystem = await evalTyped('birthDate.value is System.String');
      expect([for (final n in isSystem) n.primitiveValue], ['false']);
      final match = await evalTyped("name.given.where(value = 'A').exists()");
      expect([for (final n in match) n.primitiveValue], ['true']);
    });

    // Measured with validator_cli 7.0.2 on this Patient:
    // `text.div.value.exists()` is false.
    test('a narrative div has no value', () async {
      final div = await evalTyped('text.div.value.exists()');
      expect([for (final n in div) n.primitiveValue], ['false']);
    });

    // Measured with validator_cli 7.0.2 on the second Patient: for a date
    // given only by `_birthDate`, `birthDate.exists()` is true and
    // `birthDate.value.exists()` is false.
    test('a primitive with only extensions has no value', () async {
      final extOnly = r4.Patient.fromJson({
        'resourceType': 'Patient',
        'id': 'p2',
        '_birthDate': {
          'extension': [
            {'url': 'http://example.org/x', 'valueString': 'y'},
          ],
        },
      });
      final engine = await FHIRPathEngine.create(r4p.WorkerContext());
      Future<List<String?>> on(String expression) async => [
            for (final n
                in await engine.evaluate(extOnly, engine.parse(expression)))
              n.primitiveValue,
          ];
      expect(await on('birthDate.exists()'), ['true']);
      expect(await on('birthDate.value.exists()'), ['false']);
      // Measured the same way: `value` is not among its children.
      expect(await on('birthDate.descendants().count()'), ['3']);
    });

    // Measured with validator_cli 7.0.2: `birthDate.children().count()`
    // is 0 for a date with text and no extensions.
    test('value is not among the children of a primitive', () async {
      expect(
        [
          for (final n in await evalTyped('birthDate.children().count()'))
            n.primitiveValue,
        ],
        ['0'],
      );
    });
  });
}
