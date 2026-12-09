import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/json_stub.dart';

/// Value set filters and imports, checked both ways: membership
/// (ValueSetChecker) and expansion (ValueSetExpanderSimple).
///
/// R4B ValueSet.compose.include (StructureDefinition-ValueSet.json,
/// hl7.fhir.r4b.core#4.3.0): "If one or more filters are listed, all of the
/// filters must apply. If one or more value sets are listed, the codes must
/// be in all the value sets." Operators as R4B CodeSystem-filter-operator
/// defines them: is-a "include descendant codes and self", descendent-of
/// "include descendant codes only", generalizes "include ancestor codes and
/// self". Before: membership admitted every code of the system whatever the
/// filters (all four codes for every value set below), and the expander's
/// is-a selected ancestors and joined filters with OR.
void main() {
  const system = 'http://example.org/cs';
  const codes = ['animal', 'mammal', 'dog', 'bird'];

  Map<String, dynamic> legs(String n) => {'code': 'legs', 'valueString': n};
  final codeSystem = JsonNode.resource({
    'resourceType': 'CodeSystem',
    'url': system,
    'content': 'complete',
    'hierarchyMeaning': 'is-a',
    'concept': [
      {
        'code': 'animal',
        'concept': [
          {
            'code': 'mammal',
            'property': [legs('4')],
            'concept': [
              {
                'code': 'dog',
                'property': [legs('4')],
              },
            ],
          },
          {
            'code': 'bird',
            'property': [legs('2')],
          },
        ],
      },
    ],
  });

  Map<String, dynamic> filter(String property, String op, String value) =>
      {'property': property, 'op': op, 'value': value};

  JsonNode valueSet(
    String name,
    List<Map<String, dynamic>> include, [
    List<Map<String, dynamic>> exclude = const [],
  ]) =>
      JsonNode.resource({
        'resourceType': 'ValueSet',
        'url': 'http://example.org/vs/$name',
        'status': 'active',
        'compose': {
          'include': include,
          if (exclude.isNotEmpty) 'exclude': exclude,
        },
      });

  JsonNode filtered(String name, List<Map<String, dynamic>> filters) =>
      valueSet(name, [
        {'system': system, 'filter': filters},
      ]);

  final mammals = filtered('mammals', [filter('concept', 'is-a', 'mammal')]);
  final dogOrBird =
      filtered('dog-or-bird', [filter('concept', 'in', 'dog,bird')]);

  final cases = <(String, JsonNode, List<String>)>[
    ('is-a', mammals, ['mammal', 'dog']),
    (
      'descendent-of',
      filtered('d', [filter('concept', 'descendent-of', 'mammal')]),
      ['dog'],
    ),
    (
      'generalizes',
      filtered('g', [filter('concept', 'generalizes', 'mammal')]),
      ['animal', 'mammal'],
    ),
    (
      'is-not-a',
      filtered('n', [filter('concept', 'is-not-a', 'mammal')]),
      ['animal', 'bird'],
    ),
    (
      'child-of',
      filtered('c', [filter('concept', 'child-of', 'animal')]),
      ['mammal', 'bird'],
    ),
    ('concept in', dogOrBird, ['dog', 'bird']),
    (
      'code =',
      filtered('e', [filter('code', '=', 'mammal')]),
      ['mammal'],
    ),
    (
      'code regex',
      filtered('r', [filter('code', 'regex', 'b.*')]),
      ['bird'],
    ),
    (
      'two filters, both must hold',
      filtered('and', [
        filter('concept', 'is-a', 'animal'),
        filter('legs', '=', '4'),
      ]),
      ['mammal', 'dog'],
    ),
    (
      'a property that must exist',
      filtered('x', [filter('legs', 'exists', 'true')]),
      ['mammal', 'dog', 'bird'],
    ),
    (
      'every value set imported',
      valueSet('imports', [
        {
          'valueSet': [mammals.json['url'], dogOrBird.json['url']],
        },
      ]),
      ['dog'],
    ),
    (
      'an exclude',
      valueSet(
        'exclude',
        [
          {
            'system': system,
            'filter': [filter('concept', 'is-a', 'animal')],
          },
        ],
        [
          {
            'system': system,
            'filter': [filter('concept', 'descendent-of', 'mammal')],
          },
        ],
      ),
      ['animal', 'mammal', 'bird'],
    ),
  ];

  FhirWorkerContext contextWith(JsonNode vs) => FhirWorkerContext(
        binding: const StubBinding(),
        resourceCache: CanonicalResourceCache()
          ..see(codeSystem)
          ..see(mammals)
          ..see(dogOrBird)
          ..see(vs),
      );

  group('membership', () {
    for (final (label, vs, expected) in cases) {
      test(label, () async {
        final context = contextWith(vs);
        final members = <String>[];
        for (final code in codes) {
          final result = await context.validateCodeForCodeableConceptValue(
            ValidationOptions(),
            JsonNode(
              {
                'coding': [
                  {'system': system, 'code': code},
                ],
              },
              'CodeableConcept',
            ),
            vs,
          );
          if (result.isOk) members.add(code);
        }
        expect(members, unorderedEquals(expected));
      });
    }
  });

  group('expansion', () {
    for (final (label, vs, expected) in cases) {
      test(label, () async {
        final expander = ValueSetExpanderSimple(contextWith(vs));
        final outcome = await expander.expand(vs, null);
        expect(expander.getAllErrors(), isEmpty);
        final contains = outcome.valueSet!
            .getChildByName('expansion')!
            .getChildrenByName('contains');
        expect(
          [for (final c in contains) c.getChildByName('code')!.primitiveValue],
          unorderedEquals(expected),
        );
      });
    }
  });

  // The HL7 v3 code systems list every concept at the top and give the
  // hierarchy by a property whose uri marks it as the parent (v3-ActCode in
  // hl7.terminology.r4b#6.0.2: property `subsumedBy`, uri
  // http://hl7.org/fhir/concept-properties#parent; AMB subsumedBy
  // _ActEncounterCode). Before, is-a _ActEncounterCode left out AMB.
  test('a parent property named by its uri', () {
    final index = ConceptIndex(
      JsonNode.resource({
        'resourceType': 'CodeSystem',
        'url': 'http://example.org/v3',
        'content': 'complete',
        'property': [
          {
            'code': 'subsumedBy',
            'uri': 'http://hl7.org/fhir/concept-properties#parent',
            'type': 'code',
          },
        ],
        'concept': [
          {'code': '_ActEncounterCode'},
          {
            'code': 'AMB',
            'property': [
              {'code': 'subsumedBy', 'valueCode': '_ActEncounterCode'},
            ],
          },
          {'code': 'OTHER'},
        ],
      }),
    );
    const isA = JsonNode(
      {
        'property': 'concept',
        'op': 'is-a',
        'value': '_ActEncounterCode',
      },
      'BackboneElement',
    );
    expect(
      [
        for (final c in index.codes)
          if (codeInFilter(index, isA, c) ?? false) c,
      ],
      ['_ActEncounterCode', 'AMB'],
    );
  });
}
