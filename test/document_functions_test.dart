// The document functions (section(), entry(), entryIn(), resources(),
// resourcesIn(), sameSubject(), hasCoding(), isKnown(), hasData()), ported
// from HL7 Java's DocumentFunctions (org.hl7.fhir.core master,
// org.hl7.fhir.r5/src/main/java/org/hl7/fhir/r5/fhirpath/
// DocumentFunctions.java, read 2026-12-25). HL7's own cases are the
// documentFunctions group of the FHIRPath suite (test/hl7_fhirpath_tests);
// these cover what that group doesn't: the same document read as JSON
// (fhir_validation's model) and as fhir_r4 classes, references resolved the
// way the HL7 validator resolves them in a Bundle (BaseValidator.
// resolveInBundle: by fullUrl, a relative reference against a RESTful
// Composition fullUrl, a versioned fullUrl, '#id' contained, more than one
// match is no match), a Composition on its own resolved through the host,
// and VersionUtilities.isR4BVer / isR4Plus.

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/engine/document_functions.dart';
import 'package:fhir_r4/fhir_r4.dart' show Bundle, Composition, Observation;
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

const _loinc = 'http://loinc.org';
const _sct = 'http://snomed.info/sct';
const _base = 'http://example.org/fhir/';

/// A JSON tree is typed by the table its maker gives it (fhir_validation
/// builds one from the definitions); these are the R4B types the functions
/// read here: a resource's code is a CodeableConcept, whose codings are
/// Codings.
const _types = {
  'Condition.code': 'CodeableConcept',
  'CodeableConcept.coding': 'Coding',
};

Map<String, dynamic> _condition(String id, String code, {String? subject}) => {
      'resourceType': 'Condition',
      'id': id,
      'code': {
        'coding': [
          {'system': _sct, 'code': code},
        ],
      },
      'subject': {'reference': subject ?? 'Patient/p1'},
    };

Map<String, dynamic> _section(
  String code, {
  List<String> entries = const [],
  Map<String, dynamic>? emptyReason,
  Map<String, dynamic>? focus,
  List<Map<String, dynamic>> sections = const [],
}) =>
    {
      'title': code,
      'code': {
        'coding': [
          {'system': _loinc, 'code': code},
        ],
      },
      if (focus != null) 'focus': focus,
      if (entries.isNotEmpty)
        'entry': [
          for (final e in entries) {'reference': e},
        ],
      if (emptyReason != null) 'emptyReason': emptyReason,
      if (sections.isNotEmpty) 'section': sections,
    };

Map<String, dynamic> _emptyReason(String code) => {
      'coding': [
        {
          'system': 'http://terminology.hl7.org/CodeSystem/list-empty-reason',
          'code': code,
        },
      ],
    };

/// A document whose Composition has a RESTful fullUrl, so relative
/// references resolve against its base.
final Map<String, dynamic> _document = {
  'resourceType': 'Bundle',
  'id': 'doc',
  'type': 'document',
  'entry': [
    {
      'fullUrl': '${_base}Composition/comp1',
      'resource': {
        'resourceType': 'Composition',
        'id': 'comp1',
        'status': 'final',
        'type': {'text': 'summary'},
        'subject': {'reference': 'Patient/p1'},
        'date': '2026-12-25',
        'author': [
          {'reference': 'Patient/p1'},
        ],
        'title': 'Summary',
        'contained': [
          _condition('inner', '1111'),
        ],
        'section': [
          _section(
            '11450-4',
            entries: [
              // relative, against the Composition's base
              'Condition/c1',
              // absolute, by fullUrl
              '${_base}Condition/c2',
              // versioned: fullUrl/_history/[meta.versionId]
              '${_base}Condition/c3/_history/2',
              // contained in the Composition
              '#inner',
              // two entries have this fullUrl: no match
              '${_base}Condition/dup',
              // not in the document: left out, never asked of the host
              '${_base}Condition/missing',
            ],
          ),
          _section(
            '48765-2',
            emptyReason: _emptyReason('nilknown'),
            focus: {'reference': 'Patient/p1'},
          ),
          _section(
            '10160-0',
            emptyReason: _emptyReason('notasked'),
            focus: {'reference': 'Patient/other'},
            sections: [_section('30954-2')],
          ),
        ],
      },
    },
    {
      'fullUrl': '${_base}Patient/p1',
      'resource': {'resourceType': 'Patient', 'id': 'p1'},
    },
    {
      'fullUrl': '${_base}Condition/c1',
      'resource': _condition('c1', '38341003'),
    },
    {
      'fullUrl': '${_base}Condition/c2',
      'resource': _condition('c2', '44054006', subject: 'Patient/other'),
    },
    {
      'fullUrl': '${_base}Condition/c3',
      'resource': {
        ..._condition('c3', '195967001'),
        'meta': {'versionId': '2'},
      },
    },
    {
      'fullUrl': '${_base}Condition/dup',
      'resource': _condition('dup1', '2222'),
    },
    {
      'fullUrl': '${_base}Condition/dup',
      'resource': _condition('dup2', '2222'),
    },
  ],
};

/// A Composition on its own: its references go to the host.
final Map<String, dynamic> _composition = {
  'resourceType': 'Composition',
  'id': 'alone',
  'status': 'final',
  'type': {'text': 'summary'},
  'subject': {'reference': 'Patient/p1'},
  'date': '2026-12-25',
  'author': [
    {'reference': 'Patient/p1'},
  ],
  'title': 'Alone',
  'section': [
    _section('11450-4', entries: ['Condition/h1', 'Condition/gone']),
  ],
};

/// Resolves Condition/h1 only, and records what it was asked.
class _Host implements IEvaluationContext {
  final List<String> asked = [];

  @override
  FhirNode? resolveReference(
    FHIRPathEngine engine,
    Object appContext,
    String url,
    FhirNode refContext,
  ) {
    asked.add(url);
    return url == 'Condition/h1'
        ? JsonNode.resource(_condition('h1', '38341003'), elementTypes: _types)
        : null;
  }

  @override
  List<FhirNode> resolveConstant(
    FHIRPathEngine? engine,
    Object? appContext,
    String? name,
    bool beforeContext,
    bool explicitConstant,
  ) =>
      const [];

  @override
  TypeDetails resolveConstantType(
    FHIRPathEngine engine,
    Object appContext,
    String name,
    bool explicitConstant,
  ) =>
      throw UnsupportedError(name);

  @override
  bool fpLog(String argument, List<FhirNode> focus) => false;

  @override
  FunctionDetails resolveFunction(FHIRPathEngine engine, String functionName) =>
      throw UnsupportedError(functionName);

  @override
  TypeDetails checkFunction(
    FHIRPathEngine engine,
    Object appContext,
    String functionName,
    TypeDetails focus,
    List<TypeDetails> parameters,
  ) =>
      throw UnsupportedError(functionName);

  @override
  List<FhirNode> executeFunction(
    FHIRPathEngine engine,
    Object? appContext,
    List<FhirNode> focus,
    String? functionName,
    List<List<FhirNode>> parameters,
  ) =>
      throw UnsupportedError('$functionName');

  @override
  Future<bool?> conformsToProfile(
    FHIRPathEngine engine,
    Object? appContext,
    FhirNode item,
    String url,
  ) async =>
      null;

  @override
  Future<FhirNode?> resolveValueSet(
    FHIRPathEngine engine,
    Object? appContext,
    String url,
  ) async =>
      null;
}

void main() {
  late FHIRPathEngine engine;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(FhirNode on, String expression) async {
    final result = await engine.evaluate(on, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  const problems = "Bundle.section('$_loinc', '11450-4')";
  final cases = <(String, List<String>)>[
    // c1 relative against the RESTful base, c2 absolute, c3 versioned,
    // inner contained; dup is two entries, missing isn't there.
    ('$problems.entry({}, {}).id', ['c1', 'c2', 'c3', 'inner']),
    ("$problems.entry('$_sct', '195967001').id", ['c3']),
    ("$problems.entry('$_sct', '2222').empty()", ['true']),
    ("$problems.entry({}, {}, 5, '*').empty()", ['true']),
    // nested sections are found too
    ("Bundle.section('$_loinc', '30954-2').title", ['30954-2']),
    ("Bundle.section('$_loinc', {}, 0, '*').count()", ['4']),
    // resources() is every resource of the document, the contained one not
    ("Bundle.resources('$_sct', {}).id", ['c1', 'c2', 'c3', 'dup1', 'dup2']),
    ("Bundle.resources({}, {}, 'Patient').empty()", ['true']),
    (
      "Bundle.entry.resource.ofType(Condition).first().resources('$_sct', "
          "'44054006').id",
      ['c2']
    ),
    // isKnown() and hasData() know a section by identity
    ("Bundle.section('$_loinc', '48765-2').isKnown()", ['true']),
    ("Bundle.section('$_loinc', '10160-0').isKnown()", ['false']),
    ("Bundle.section('$_loinc', '30954-2').isKnown()", ['true']),
    ("Bundle.section('$_loinc', '30954-2').hasData()", ['false']),
    ('$problems.hasData()', ['true']),
    ('Bundle.entry.resource.ofType(Patient).hasData()', ['false']),
    // sameSubject()
    ("Bundle.section('$_loinc', '48765-2').sameSubject()", ['true']),
    ("Bundle.section('$_loinc', '10160-0').sameSubject()", ['false']),
    ('$problems.sameSubject()', ['true']),
    ("$problems.entry({}, {}).where(id = 'c2').sameSubject()", ['false']),
    ("$problems.entry({}, {}).where(id = 'c1').sameSubject()", ['true']),
    // hasCoding()
    (
      'Bundle.entry.resource.ofType(Condition).code.'
          "hasCoding('$_sct', '38341003')",
      ['true'],
    ),
  ];

  group('a document read as JSON', () {
    final doc = JsonNode.resource(_document, elementTypes: _types);
    for (final (expression, expected) in cases) {
      test(expression, () async {
        expect(await run(doc, expression), expected);
      });
    }
  });

  group('a document read as fhir_r4 classes', () {
    final doc = Bundle.fromJson(_document);
    for (final (expression, expected) in cases) {
      test(expression, () async {
        expect(await run(doc, expression), expected);
      });
    }
  });

  group('a Composition on its own', () {
    for (final (label, node) in [
      ('as JSON', JsonNode.resource(_composition, elementTypes: _types)),
      ('as fhir_r4 classes', Composition.fromJson(_composition)),
    ]) {
      test('resolves its references through the host, $label', () async {
        final host = _Host();
        final hosted = await FHIRPathEngine.create(WorkerContext(), host);
        final result = await hosted.evaluate(
          node,
          hosted.parse(
            [
              "Composition.section('$_loinc', '11450-4')",
              "entry('$_sct', '38341003')",
              'id',
            ].join('.'),
          ),
        );
        expect([for (final x in result) x.primitiveValue], ['h1']);
        expect(host.asked, ['Condition/h1', 'Condition/gone']);
      });
    }
  });

  test('in a document, references are never passed to the host', () async {
    final host = _Host();
    final hosted = await FHIRPathEngine.create(WorkerContext(), host);
    await hosted.evaluate(
      JsonNode.resource(_document),
      hosted.parse('$problems.entry({}, {})'),
    );
    expect(host.asked, isEmpty);
  });

  group('value sets', () {
    final codeSystem = JsonNode.resource(const {
      'resourceType': 'CodeSystem',
      'id': 'cs',
      'url': 'http://example.org/cs',
      'content': 'complete',
      'concept': [
        {'code': 'a'},
        {'code': 'z'},
      ],
    });
    final listed = JsonNode.resource(const {
      'resourceType': 'ValueSet',
      'id': 'listed',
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
    // is-a on SNOMED CT, which isn't here: membership can't be decided.
    final undecidable = JsonNode.resource(const {
      'resourceType': 'ValueSet',
      'id': 'snomed',
      'url': 'http://example.org/vs-snomed',
      'status': 'active',
      'compose': {
        'include': [
          {
            'system': _sct,
            'filter': [
              {'property': 'concept', 'op': 'is-a', 'value': '404684003'},
            ],
          },
        ],
      },
    });
    Map<String, dynamic> observation(List<String> codes) => {
          'resourceType': 'Observation',
          'id': 'o',
          'status': 'final',
          'code': {
            'coding': [
              for (final c in codes)
                {'system': 'http://example.org/cs', 'code': c},
            ],
          },
        };
    late FHIRPathEngine tx;
    setUpAll(() async {
      tx = await FHIRPathEngine.create(
        WorkerContext(
          resourceCache: CanonicalResourceCache()
            ..see(codeSystem)
            ..see(listed)
            ..see(undecidable),
        ),
      );
    });
    Future<List<String?>> eval(FhirNode on, String e) async => [
          for (final x in await tx.evaluate(on, tx.parse(e))) x.primitiveValue,
        ];
    const types = {
      'Observation.code': 'CodeableConcept',
      'CodeableConcept.coding': 'Coding',
    };

    // FHIR memberOf (hl7.org/fhir/R4B/fhirpath.html, read
    // 2026-12-25): "returns true if any code in the concept is a member of
    // the given valueset". Before 0.16.6 the coding z made it false, and a
    // JSON CodeableConcept threw in the R4 binding.
    for (final (label, node) in [
      (
        'as JSON',
        JsonNode.resource(observation(['z', 'a']), elementTypes: types),
      ),
      (
        'as fhir_r4 classes',
        Observation.fromJson(observation(['z', 'a'])),
      ),
    ]) {
      test('memberOf: any coding of a concept, $label', () async {
        expect(
          await eval(
            node,
            "Observation.code.memberOf('http://example.org/vs')",
          ),
          ['true'],
        );
        expect(
          await eval(
            node,
            "Observation.code.coding.first().memberOf('http://example.org/vs')",
          ),
          ['false'],
        );
      });
    }

    // A concept with no coding is not in a value set (Java's
    // ValueSetValidator starts from false and adds an error when no coding
    // matched); before this, the checker found nothing wrong and said true.
    for (final (label, node) in [
      (
        'as JSON',
        JsonNode.resource(
          {
            'resourceType': 'Observation',
            'status': 'final',
            'code': {'text': 'chest pain'},
          },
          elementTypes: types,
        ),
      ),
      (
        'as fhir_r4 classes',
        Observation.fromJson(const {
          'resourceType': 'Observation',
          'status': 'final',
          'code': {'text': 'chest pain'},
        }),
      ),
    ]) {
      test('memberOf: a concept with only text is not a member, $label',
          () async {
        expect(
          await eval(
            node,
            "Observation.code.memberOf('http://example.org/vs')",
          ),
          ['false'],
        );
        expect(
          await eval(node, "Observation.code memberOf 'http://example.org/vs'"),
          ['false'],
        );
      });
    }

    // HL7 Java FHIRPathEngine.membership: a membership that couldn't be
    // decided (here SNOMED CT is-a, without SNOMED CT) is empty, not false;
    // the operator is true when any item is a member, else empty when any
    // was undecided, else false.
    test('memberOf: undecided is empty', () async {
      final condition = Bundle.fromJson({
        'resourceType': 'Bundle',
        'type': 'collection',
        'entry': [
          {'resource': _condition('c1', '38341003')},
          {
            'resource': observation(['a']),
          },
        ],
      });
      const snomed = "'http://example.org/vs-snomed'";
      const listed = "'http://example.org/vs'";
      const conditionCode = 'Bundle.entry.resource.ofType(Condition).code';
      const observationCode = 'Bundle.entry.resource.ofType(Observation).code';
      expect(
        await eval(condition, '$conditionCode.memberOf($snomed)'),
        <String>[],
      );
      expect(
        await eval(condition, '$conditionCode.coding.memberOf($snomed)'),
        <String>[],
      );
      expect(
        await eval(
          condition,
          '($conditionCode | $observationCode) memberOf $listed',
        ),
        ['true'],
      );
      expect(
        await eval(
          condition,
          '($conditionCode | $observationCode) memberOf $snomed',
        ),
        <String>[],
      );
      // Not a code, Coding or CodeableConcept: empty, as Java's funcMemberOf.
      expect(
        await eval(condition, 'Bundle.type.extension.memberOf($listed)'),
        <String>[],
      );
    });

    test('resourcesIn and entryIn on a JSON document', () async {
      final doc = JsonNode.resource(
        {
          'resourceType': 'Bundle',
          'type': 'document',
          'entry': [
            {
              'fullUrl': 'urn:uuid:c',
              'resource': {
                'resourceType': 'Composition',
                'id': 'c',
                'section': [
                  _section('8716-3', entries: ['urn:uuid:o']),
                ],
              },
            },
            {
              'fullUrl': 'urn:uuid:o',
              'resource': observation(['a']),
            },
          ],
        },
        elementTypes: types,
      );
      expect(
        await eval(doc, "Bundle.resourcesIn('http://example.org/vs').id"),
        ['o'],
      );
      expect(
        await eval(
          doc,
          [
            "Bundle.section('$_loinc', '8716-3')",
            "entryIn('http://example.org/vs')",
            'id',
          ].join('.'),
        ),
        ['o'],
      );
    });

    // The documentFunctions notes: "A value set that can't be found, or a
    // membership the terminology services can't decide, is an error."
    test('a membership that cannot be decided is an error', () async {
      final doc = Bundle.fromJson({
        'resourceType': 'Bundle',
        'type': 'document',
        'entry': [
          {
            'fullUrl': 'urn:uuid:c1',
            'resource': _condition('c1', '38341003'),
          },
        ],
      });
      await expectLater(
        eval(doc, "Bundle.resourcesIn('http://example.org/vs-snomed')"),
        throwsA(isA<PathEngineException>()),
      );
      await expectLater(
        eval(doc, "Bundle.resourcesIn('http://example.org/not-here')"),
        throwsA(isA<PathEngineException>()),
      );
    });
  });

  test('canonical URLs, letters and spaces as Java reads them', () {
    // DocumentFunctions.isCanonical uses Character.isLetter and
    // Character.isWhitespace: a no-break space is not whitespace there.
    expect(DocumentFunctions.isCanonical('éx:y'), isTrue);
    expect(DocumentFunctions.isCanonical('http://x y'), isTrue);
    expect(DocumentFunctions.isCanonical('http://x y'), isFalse);
    expect(DocumentFunctions.isCanonical('http://x\ty'), isFalse);
    expect(DocumentFunctions.isCanonical('http://x|1|2'), isFalse);
    expect(DocumentFunctions.isCanonical('1x:y'), isFalse);
  });

  test('the version tests the document functions use', () {
    // org.hl7.fhir.utilities VersionUtilities.isR4BVer: 4.1 or 4.3.
    expect(VersionUtilities.isR4BVer('4.3.0'), isTrue);
    expect(VersionUtilities.isR4BVer('4.1.0'), isTrue);
    expect(VersionUtilities.isR4BVer('4.0.1'), isFalse);
    // isR4Plus: R4 and its pre-releases 3.2, 3.3 and 3.5, R4B, R5, R6.
    // isR5Ver counts 4.5, R5's pre-release, as Java's does.
    expect(VersionUtilities.isR5Ver('4.5.0'), isTrue);
    for (final v in ['4.0.1', '3.3.0', '4.3.0', '4.5.0', '5.0.0', '6.0.0']) {
      expect(VersionUtilities.isR4Plus(v), isTrue, reason: v);
    }
    for (final v in ['3.0.2', '1.0.2', '1.4.0']) {
      expect(VersionUtilities.isR4Plus(v), isFalse, reason: v);
    }
  });
}
