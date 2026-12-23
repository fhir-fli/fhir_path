// Decimal = and ~ by value, and = and ~ on complex values child by child.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read 2026-12-22,
// confirmed by two separate reads of the released page), verbatim:
// = (Equals) "Decimal: values must be equal, trailing zeroes after the
// decimal are ignored"; "For complex types, equality requires all child
// elements to be equal, recursively." ~ (Equivalent) "Decimal: values must
// be equal, comparison is done on values rounded to the precision of the
// least precise operand. Trailing zeroes after the decimal are ignored in
// determining precision."; "For complex types, equivalence requires all
// child elements to be equivalent, recursively."; String: "ignoring case".
// The spec does not settle whether valueString 'x' = valueCode 'x'; HL7
// Java 7.0.10, fhirpath.js 6.0.0 and fhirpathpy say false, Firely true (run
// 2026-12-22): false. Grey, 2026-12-22.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  final patient = Resource.fromJson({
    'resourceType': 'Patient',
    'name': [
      {
        'family': 'Smith',
        'given': ['John'],
      },
      {
        'family': 'SMITH',
        'given': ['John'],
      },
      {
        'family': 'Smith',
        'given': ['John'],
        'extension': [
          {'url': 'http://example.org/ext', 'valueString': 'x'},
        ],
      },
      {
        'family': 'Smith',
        'given': ['John'],
        'extension': [
          {'url': 'http://example.org/ext', 'valueCode': 'x'},
        ],
      },
      {
        'family': 'Smith',
        '_family': {
          'extension': [
            {'url': 'http://example.org/ext', 'valueString': 'q'},
          ],
        },
        'given': ['John'],
      },
      {
        'family': 'Smith',
        'given': ['John', 'Paul'],
      },
      {
        'family': 'Smith',
        'given': ['Paul', 'John'],
      },
      {'text': 'Smith'},
    ],
    'address': [
      {'text': 'Smith'},
    ],
    '_birthDate': {
      'extension': [
        {
          'url': 'http://hl7.org/fhir/StructureDefinition/data-absent-reason',
          'valueCode': 'unknown',
        },
      ],
    },
    'contained': [
      {'resourceType': 'Patient', 'id': 'c1', 'active': true},
      {'resourceType': 'Practitioner', 'id': 'c1', 'active': true},
      for (var i = 0; i < 2; i++)
        {
          'resourceType': 'Patient',
          'id': 'c2',
          '_birthDate': {
            'extension': [
              {
                'url':
                    'http://hl7.org/fhir/StructureDefinition/data-absent-reason',
                'valueCode': 'unknown',
              },
            ],
          },
        },
      {
        'resourceType': 'Patient',
        'id': 'c2',
        'birthDate': '2000-01-01',
        '_birthDate': {
          'extension': [
            {
              'url':
                  'http://hl7.org/fhir/StructureDefinition/data-absent-reason',
              'valueCode': 'unknown',
            },
          ],
        },
      },
    ],
  });

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  for (final (expression, expected) in const [
    // A negative zero is zero.
    ("'-0.0'.toDecimal() = 0", ['true']),
    ("'-0.00'.toDecimal() = '0.0'.toDecimal()", ['true']),
    ("'-0.0'.toDecimal() != 0", ['false']),
    ("'-0.0'.toDecimal() ~ 0", ['true']),
    // Trailing zeros are ignored; values must still be equal.
    ('1.10 = 1.1', ['true']),
    ('10.0 = 10', ['true']),
    ('1.1 = 1.11', ['false']),
    // ~ rounds to the least precise operand; trailing zeros don't count.
    ('1.10 ~ 1.1', ['true']),
    ('1.10 ~ 1.14', ['true']),
    ('1.10 ~ 1.16', ['false']),
    ('1.2 ~ 1.24', ['true']),
    ('(-1.25) ~ -1.3', ['true']),
    // Child by child: string equivalence ignores case inside a HumanName.
    ('Patient.name[0] ~ Patient.name[1]', ['true']),
    ('Patient.name[0] = Patient.name[1]', ['false']),
    // A nested value of another FHIR type is not equal (string vs code),
    // but is equivalent (both are strings).
    ('Patient.name[2] = Patient.name[3]', ['false']),
    ('Patient.name[2] ~ Patient.name[3]', ['true']),
    ('Patient.name[2] = Patient.name[2]', ['true']),
    // A nested primitive's own extension counts.
    ('Patient.name[0] = Patient.name[4]', ['false']),
    ('Patient.name[0] ~ Patient.name[4]', ['false']),
    // Lists inside are compared in order.
    ('Patient.name[5] = Patient.name[6]', ['false']),
    ('Patient.name[5] = Patient.name[5]', ['true']),
    // Two resources whose date has only an extension (no value) are equal.
    ('Patient.contained[2] = Patient.contained[3]', ['true']),
    ('Patient.contained[2] ~ Patient.contained[3]', ['true']),
    ('(Patient.contained[2] | Patient.contained[3]).count()', ['1']),
    ('Patient = Patient', ['true']),
    // Resources of different types with the same fields are not equal:
    // "they must be of the same type".
    // A value-less nested date does not equal one with a value.
    ('Patient.contained[2] = Patient.contained[4]', ['false']),
    ('Patient.contained[2] ~ Patient.contained[4]', ['false']),
    ('Patient.contained[0] = Patient.contained[1]', ['false']),
    ('Patient.contained[0] ~ Patient.contained[1]', ['false']),
    ('(Patient.contained[0] | Patient.contained[1]).count()', ['2']),
  ]) {
    test(expression, () async {
      expect(await run(expression), expected);
    });
  }
}
