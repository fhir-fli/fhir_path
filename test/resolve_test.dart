import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/stub_model.dart';

/// `resolve()` on a literal reference hands the reference STRING to the
/// host's `resolveReference`, as the Java reference does
/// (org.hl7.fhir.r4.fhirpath FHIRPathEngine.funcResolve, read 2026-09-14:
/// `Property p = item.getChildByName("reference"); if (p != null &&
/// p.hasValues()) { url = convertToString(p.getValues().get(0)); }`).
/// Until 0.14.2 the port looked for a primitive child OF the reference
/// element, found none, and resolved nothing: this test failed with an
/// empty result before the fix.
class _TypeFromString implements IEvaluationContext {
  final List<String> asked = [];

  @override
  FhirNode resolveReference(
    FHIRPathEngine engine,
    Object appContext,
    String url,
    FhirNode refContext,
  ) {
    asked.add(url);
    final type = url.split('/').first;
    return StubNode(
      type,
      children: {
        'id': [StubNode('id', value: url.split('/').last)],
      },
    );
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

/// A host whose resolve() answers one resource, from outside the tree.
class _Resolves extends _TypeFromString {
  _Resolves(this.target);

  final FhirNode target;

  @override
  FhirNode resolveReference(
    FHIRPathEngine engine,
    Object appContext,
    String url,
    FhirNode refContext,
  ) =>
      target;
}

/// The stub context with the one type question `is` asks.
class _TypedStubWorkerContext extends StubWorkerContext {
  @override
  Future<bool> isSubtypeOf(String type, String superType) async =>
      type == superType;

  @override
  Future<bool> isValueOfType(FhirNode node, String ns, String name) async =>
      ns == 'FHIR' && node.fhirType == name;

  // `is Patient` resolves its type name through the worker first.
  @override
  Future<bool> isKnownType(String typeName) async =>
      const {'Patient', 'Group', 'Observation'}.contains(typeName);
}

void main() {
  StubNode observation(String reference) => StubNode(
        'Observation',
        children: {
          'subject': [
            StubNode(
              'Reference',
              children: {
                'reference': [StubNode('string', value: reference)],
              },
            ),
          ],
        },
      );

  test('resolve() hands the literal reference string to the host', () async {
    final host = _TypeFromString();
    final engine = await FHIRPathEngine.create(_TypedStubWorkerContext(), host);
    final resolved = await engine.evaluate(
      observation('Patient/p1'),
      engine.parse('Observation.subject.resolve()'),
    );
    expect(host.asked, ['Patient/p1']);
    expect(resolved.map((n) => n.fhirType), ['Patient']);
  });

  test('where(resolve() is Type) keeps the references of that type', () async {
    final engine = await FHIRPathEngine.create(
      _TypedStubWorkerContext(),
      _TypeFromString(),
    );
    final node =
        engine.parse('Observation.subject.where(resolve() is Patient)');
    expect(
      (await engine.evaluate(observation('Patient/p1'), node)).length,
      1,
    );
    expect(
      (await engine.evaluate(observation('Group/g1'), node)).length,
      0,
    );
  });

  test('a Reference with no reference element resolves nothing', () async {
    final host = _TypeFromString();
    final engine = await FHIRPathEngine.create(_TypedStubWorkerContext(), host);
    final byDisplay = StubNode(
      'Observation',
      children: {
        'subject': [
          StubNode(
            'Reference',
            children: {
              'display': [StubNode('string', value: 'Someone')],
            },
          ),
        ],
      },
    );
    expect(
      await engine.evaluate(
        byDisplay,
        engine.parse('Observation.subject.resolve()'),
      ),
      isEmpty,
    );
    expect(host.asked, isEmpty);
  });

  test('a #id reference resolves to the contained resource it names', () async {
    // Java engine: funcResolve walks the root resource's contained values
    // and answers the one whose id matches. With two contained resources
    // getChildByName('contained') threw "Too many values"; with one, the
    // answer was a string, not the resource.
    final engine = await FHIRPathEngine.create(
      _TypedStubWorkerContext(),
      _TypeFromString(),
    );
    StubNode patient(String id) => StubNode(
          'Patient',
          children: {
            'id': [StubNode('id', value: id)],
          },
        );
    final withTwo = StubNode(
      'Observation',
      children: {
        'contained': [patient('p1'), patient('p2')],
        'subject': [
          StubNode(
            'Reference',
            resource: false,
            children: {
              'reference': [StubNode('string', value: '#p2')],
            },
          ),
        ],
      },
    );
    final resolved = await engine.evaluate(
      withTwo,
      engine.parse('Observation.subject.resolve()'),
    );
    expect(resolved.map((n) => n.fhirType), ['Patient']);
    expect(resolved.single.getChildByName('id')?.primitiveValue, 'p2');
  });

  group('a #id reference is looked up in the resource holding it', () {
    // HL7's funcResolve (org.hl7.fhir.core 7.0.2) searches the contained
    // resources of hostServices.findContainingResource(item): the nearest
    // resource, climbing from the reference, that is not itself contained
    // (InstanceValidator.ValidatorHostServices). From HL7's
    // bundle-resolve-deep test (fhir-test-cases validator/), which HL7's
    // validator passes.
    const types = {
      '*.device': 'Reference',
      '*.generalPractitioner': 'Reference',
    };
    Map<String, dynamic> device(String id) =>
        {'resourceType': 'Device', 'id': id};

    test("a Bundle entry's reference finds the entry's contained", () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final bundle = JsonNode.resource(
        {
          'resourceType': 'Bundle',
          'entry': [
            {
              'resource': {
                'resourceType': 'Observation',
                'contained': [device('d1')],
                'device': {'reference': '#d1'},
              },
            },
          ],
        },
        elementTypes: types,
      );
      final resolved = await engine.evaluate(
        bundle,
        engine.parse('Bundle.entry.resource.device.resolve()'),
      );
      expect(resolved.map((n) => n.fhirType), ['Device']);
      expect(resolved.single.getChildByName('id')?.primitiveValue, 'd1');
    });

    test("a contained resource's reference finds its container's", () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final bundle = JsonNode.resource(
        {
          'resourceType': 'Bundle',
          'entry': [
            {
              'resource': {
                'resourceType': 'Observation',
                'contained': [
                  {
                    'resourceType': 'Patient',
                    'id': 'p1',
                    'generalPractitioner': [
                      {'reference': '#d1'},
                    ],
                  },
                  device('d1'),
                ],
              },
            },
          ],
        },
        elementTypes: types,
      );
      final resolved = await engine.evaluate(
        bundle,
        engine.parse(
          'Bundle.entry.resource.contained.generalPractitioner.resolve()',
        ),
      );
      expect(resolved.map((n) => n.fhirType), ['Device']);
    });

    test('the reference string and a canonical resolve the same way', () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final bundle = JsonNode.resource(
        {
          'resourceType': 'Bundle',
          'entry': [
            {
              'resource': {
                'resourceType': 'Observation',
                'contained': [device('d1')],
                'device': {'reference': '#d1'},
              },
            },
            {
              'resource': {
                'resourceType': 'Questionnaire',
                'contained': [
                  {'resourceType': 'ValueSet', 'id': 'vs1'},
                ],
                'item': [
                  {'answerValueSet': '#vs1'},
                ],
              },
            },
          ],
        },
        elementTypes: {...types, '*.answerValueSet': 'canonical'},
      );
      final byString = await engine.evaluate(
        bundle,
        engine.parse('Bundle.entry.resource.device.reference.resolve()'),
      );
      expect(byString.map((n) => n.fhirType), ['Device']);
      // children() hands out every child, as path steps do.
      final byChildren = await engine.evaluate(
        bundle,
        engine.parse('Bundle.entry.resource.children().reference.resolve()'),
      );
      expect(byChildren.map((n) => n.fhirType), ['Device']);
      final byCanonical = await engine.evaluate(
        bundle,
        engine.parse('Bundle.entry.resource.item.answerValueSet.resolve()'),
      );
      expect(byCanonical.map((n) => n.fhirType), ['ValueSet']);
    });

    test("another entry's contained resource is not found", () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final bundle = JsonNode.resource(
        {
          'resourceType': 'Bundle',
          'entry': [
            {
              'resource': {
                'resourceType': 'Observation',
                'device': {'reference': '#d1'},
              },
            },
            {
              'resource': {
                'resourceType': 'Observation',
                'contained': [device('d1')],
              },
            },
          ],
        },
        elementTypes: types,
      );
      expect(
        await engine.evaluate(
          bundle,
          engine.parse('Bundle.entry.resource.device.resolve()'),
        ),
        isEmpty,
      );
    });

    test("a #id inside a resolved contained resource finds its container's",
        () async {
      // HL7: Patient.generalPractitioner.resolve().organization.resolve()
      // climbs from the PractitionerRole's reference to the Patient.
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final patient = JsonNode.resource(
        {
          'resourceType': 'Patient',
          'contained': [
            {
              'resourceType': 'PractitionerRole',
              'id': 'r1',
              'organization': {'reference': '#o1'},
            },
            {'resourceType': 'Organization', 'id': 'o1'},
          ],
          'generalPractitioner': [
            {'reference': '#r1'},
          ],
        },
        elementTypes: {...types, '*.organization': 'Reference'},
      );
      final resolved = await engine.evaluate(
        patient,
        engine.parse(
          'Patient.generalPractitioner.resolve().organization.resolve()',
        ),
      );
      expect(resolved.map((n) => n.fhirType), ['Organization']);
    });

    test('what one evaluation reached does not change the next', () async {
      // A contained resource evaluated on its own is a root: HL7's climb
      // stops at it, so its own contained resources are searched.
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final p1 = StubNode(
        'Patient',
        children: {
          'id': [StubNode('id', value: 'p1')],
          'generalPractitioner': [
            StubNode(
              'Reference',
              resource: false,
              children: {
                'reference': [StubNode('string', value: '#d1')],
              },
            ),
          ],
        },
      );
      final observation = StubNode(
        'Observation',
        children: {
          'contained': [
            p1,
            StubNode(
              'Organization',
              children: {
                'id': [StubNode('id', value: 'd1')],
              },
            ),
          ],
        },
      );
      final alone = engine.parse('Patient.generalPractitioner.resolve()');
      expect(await engine.evaluate(p1, alone), isEmpty);
      expect(
        (await engine.evaluate(
          observation,
          engine.parse(
            "contained.where(id = 'p1').generalPractitioner.resolve()",
          ),
        ))
            .map((n) => n.fhirType),
        ['Organization'],
      );
      expect(await engine.evaluate(p1, alone), isEmpty);
    });

    test('a contained %resource is held by %rootResource', () async {
      // As HL7's validator evaluates a contained resource's own invariants
      // (forContained: %resource the contained one, %rootResource its
      // container); R4B apd-1 resolves formOf this way.
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final patient = {
        'resourceType': 'Patient',
        'id': 'p1',
        'generalPractitioner': [
          {'reference': '#o1'},
        ],
      };
      final container = JsonNode.resource(
        {
          'resourceType': 'Observation',
          'contained': [
            patient,
            {'resourceType': 'Organization', 'id': 'o1'},
          ],
        },
        elementTypes: types,
      );
      final contained = JsonNode.resource(patient, elementTypes: types);
      final asBase = await engine.evaluateWithContext(
        null,
        contained,
        container,
        contained,
        engine.parse('generalPractitioner.resolve()'),
      );
      expect(asBase.map((n) => n.fhirType), ['Organization']);
      final asVariable = await engine.evaluateWithContext(
        null,
        contained,
        container,
        container,
        engine.parse('%resource.generalPractitioner.resolve()'),
      );
      expect(asVariable.map((n) => n.fhirType), ['Organization']);
    });

    test('a contained resource handed in as the base is in %rootResource',
        () async {
      // HL7 climbs from the contained element to its container, whatever
      // the variables say.
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final container = JsonNode.resource(
        {
          'resourceType': 'Observation',
          'contained': [
            {
              'resourceType': 'Patient',
              'id': 'p1',
              'generalPractitioner': [
                {'reference': '#o1'},
              ],
            },
            {'resourceType': 'Organization', 'id': 'o1'},
          ],
        },
        elementTypes: types,
      );
      final patient = container.getChildrenByName('contained').first;
      final resolved = await engine.evaluateWithContext(
        null,
        container,
        container,
        patient,
        engine.parse('generalPractitioner.resolve()'),
      );
      expect(resolved.map((n) => n.fhirType), ['Organization']);
    });

    test('with no %rootResource, a resource holds its own', () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final patient = JsonNode.resource(
        {
          'resourceType': 'Patient',
          'contained': [
            {'resourceType': 'Organization', 'id': 'o1'},
          ],
          'generalPractitioner': [
            {'reference': '#o1'},
          ],
        },
        elementTypes: types,
      );
      final resolved = await engine.evaluateWithContext(
        null,
        patient,
        null,
        patient,
        engine.parse('generalPractitioner.resolve()'),
      );
      expect(resolved.map((n) => n.fhirType), ['Organization']);
    });

    test('a resource the host resolved holds what is read from it', () async {
      // HL7 climbs from the reference to the resolved resource, the root
      // of its own tree.
      final practitionerHolder = JsonNode.resource(
        {
          'resourceType': 'Patient',
          'contained': [
            {'resourceType': 'Practitioner', 'id': 'pr1'},
          ],
          'generalPractitioner': [
            {'reference': '#pr1'},
          ],
        },
        elementTypes: types,
      );
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _Resolves(practitionerHolder),
      );
      final observation = JsonNode.resource(
        {
          'resourceType': 'Observation',
          'subject': {'reference': 'Patient/x'},
        },
        elementTypes: {...types, '*.subject': 'Reference'},
      );
      final resolved = await engine.evaluate(
        observation,
        engine.parse('subject.resolve().generalPractitioner.resolve()'),
      );
      expect(resolved.map((n) => n.fhirType), ['Practitioner']);
    });

    group(r'through functions that change $this', () {
      late FHIRPathEngine engine;
      late JsonNode bundle;
      setUp(() async {
        engine = await FHIRPathEngine.create(
          _TypedStubWorkerContext(),
          _TypeFromString(),
        );
        bundle = JsonNode.resource(
          {
            'resourceType': 'Bundle',
            'entry': [
              {
                'resource': {
                  'resourceType': 'Observation',
                  'contained': [
                    device('d1'),
                    {
                      'resourceType': 'PractitionerRole',
                      'id': 'r1',
                      'organization': {'reference': '#o1'},
                    },
                    {'resourceType': 'Organization', 'id': 'o1'},
                  ],
                  'device': {'reference': '#d1'},
                  'performer': [
                    {'reference': '#r1'},
                  ],
                },
              },
            ],
          },
          elementTypes: {
            ...types,
            '*.organization': 'Reference',
            '*.performer': 'Reference',
          },
        );
      });
      Future<List<String>> run(String expression) async => [
            for (final n
                in await engine.evaluate(bundle, engine.parse(expression)))
              n.primitiveValue ?? n.fhirType,
          ];

      test('in brackets', () async {
        expect(
          await run('(Bundle.entry.resource.device.resolve()).count()'),
          ['1'],
        );
      });
      test('a parsed tree changed after a run', () async {
        final node = engine.parse('Bundle.entry.resource.device');
        expect(await run('Bundle.entry.resource.device'), ['Reference']);
        await engine.evaluate(bundle, node);
        var last = node;
        while (last.inner != null) {
          last = last.inner!;
        }
        last.inner = engine.parse('resolve()');
        expect(
          [for (final n in await engine.evaluate(bundle, node)) n.fhirType],
          ['Device'],
        );
      });
      test('all', () async {
        expect(
          await run('Bundle.entry.resource.all(device.resolve().exists())'),
          ['true'],
        );
      });
      test('where', () async {
        expect(
          await run(
            'Bundle.entry.resource.where(device.resolve().exists()).count()',
          ),
          ['1'],
        );
      });
      test('select', () async {
        expect(
          await run('Bundle.entry.resource.select(device.resolve())'),
          ['Device'],
        );
      });
      test('a #id inside a resolved contained resource, in an entry', () async {
        expect(
          await run(
            'Bundle.entry.resource.performer.resolve().organization.resolve()',
          ),
          ['Organization'],
        );
      });
    });

    test('with no variables, a resource base holds its own', () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final patient = JsonNode.resource(
        {
          'resourceType': 'Patient',
          'contained': [
            {'resourceType': 'Organization', 'id': 'o1'},
          ],
          'generalPractitioner': [
            {'reference': '#o1'},
          ],
        },
        elementTypes: types,
      );
      final resolved = await engine.evaluateWithContext(
        null,
        null,
        null,
        patient,
        engine.parse('generalPractitioner.resolve()'),
      );
      expect(resolved.map((n) => n.fhirType), ['Organization']);
    });

    test('the last way a node was reached counts', () async {
      // One Reference object in the root Patient and in a Patient the
      // host returns, which has no contained resources: read from the
      // root again, it is the root's.
      final shared = StubNode(
        'Reference',
        resource: false,
        children: {
          'reference': [StubNode('string', value: '#o1')],
        },
      );
      final elsewhere = StubNode(
        'Patient',
        children: {
          'generalPractitioner': [shared],
        },
      );
      final root = StubNode(
        'Patient',
        children: {
          'contained': [
            StubNode(
              'Organization',
              children: {
                'id': [StubNode('id', value: 'o1')],
              },
            ),
          ],
          'generalPractitioner': [shared],
          'link': [
            StubNode(
              'BackboneElement',
              resource: false,
              children: {
                'other': [
                  StubNode(
                    'Reference',
                    resource: false,
                    children: {
                      'reference': [StubNode('string', value: 'Patient/e')],
                    },
                  ),
                ],
              },
            ),
          ],
        },
      );
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _Resolves(elsewhere),
      );
      final resolved = await engine.evaluate(
        root,
        engine.parse(
          'iif(link.other.resolve().generalPractitioner.exists(), '
          "generalPractitioner.resolve(), 'none')",
        ),
      );
      expect(resolved.map((n) => n.fhirType), ['Organization']);
    });

    test('every copy of a context shares its holders', () {
      final context = ExecutionContext();
      final patient = StubNode('Patient');
      expect(identical(context.copyWith().holders, context.holders), isTrue);
      expect(
        identical(
          context.changeThis(patient, StubWorkerContext()).holders,
          context.holders,
        ),
        isTrue,
      );
    });

    test('a contained resource the host returns stays in its container',
        () async {
      final observation = JsonNode.resource(
        {
          'resourceType': 'Observation',
          'contained': [
            {
              'resourceType': 'Patient',
              'id': 'p1',
              'generalPractitioner': [
                {'reference': '#org1'},
              ],
            },
            {'resourceType': 'Organization', 'id': 'org1'},
          ],
          'focus': [
            {'reference': 'Patient/p1'},
          ],
        },
        elementTypes: {...types, '*.focus': 'Reference'},
      );
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _Resolves(observation.getChildrenByName('contained').first),
      );
      final resolved = await engine.evaluate(
        observation,
        engine.parse('focus.resolve().generalPractitioner.resolve()'),
      );
      expect(resolved.map((n) => n.fhirType), ['Organization']);
    });

    test('descendants() and extension() note holders too', () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final bundle = JsonNode.resource(
        {
          'resourceType': 'Bundle',
          'entry': [
            {
              'resource': {
                'resourceType': 'Observation',
                'contained': [device('d1')],
                'extension': [
                  {
                    'url': 'http://e/u',
                    'valueReference': {'reference': '#d1'},
                  },
                ],
              },
            },
          ],
        },
        elementTypes: {...types, '*.valueReference': 'Reference'},
      );
      Future<List<String>> run(String expression) async => [
            for (final n
                in await engine.evaluate(bundle, engine.parse(expression)))
              n.fhirType,
          ];
      expect(
        await run('Bundle.descendants().where(reference.exists()).resolve()'),
        ['Device'],
      );
      expect(
        await run(
          "Bundle.entry.resource.extension('http://e/u').value.resolve()",
        ),
        ['Device'],
      );
    });

    test('a resource the host returns, reached before, keeps its holder',
        () async {
      StubNode reference(String to) => StubNode(
            'Reference',
            resource: false,
            children: {
              'reference': [StubNode('string', value: to)],
            },
          );
      final patient = StubNode(
        'Patient',
        children: {
          'id': [StubNode('id', value: 'p1')],
          'generalPractitioner': [reference('#org1')],
        },
      );
      final bundle = StubNode(
        'Bundle',
        children: {
          'entry': [
            StubNode(
              'BackboneElement',
              resource: false,
              children: {
                'resource': [
                  StubNode(
                    'Observation',
                    children: {
                      'contained': [
                        patient,
                        StubNode(
                          'Organization',
                          children: {
                            'id': [StubNode('id', value: 'org1')],
                          },
                        ),
                      ],
                      'focus': [reference('Patient/p1')],
                    },
                  ),
                ],
              },
            ),
          ],
        },
      );
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _Resolves(patient),
      );
      final resolved = await engine.evaluate(
        bundle,
        engine.parse(
          'Bundle.entry.resource.contained.exists() and '
          'Bundle.entry.resource.focus.resolve().generalPractitioner'
          '.resolve().exists()',
        ),
      );
      expect(resolved.map((n) => n.primitiveValue), ['true']);
    });

    group('what the host returns', () {
      StubNode reference(String to) => StubNode(
            'Reference',
            resource: false,
            children: {
              'reference': [StubNode('string', value: to)],
            },
          );
      final patient = StubNode(
        'Patient',
        children: {
          'id': [StubNode('id', value: 'p1')],
          'generalPractitioner': [reference('#org1')],
        },
      );
      final subject = reference('#p1');
      final observation = StubNode(
        'Observation',
        children: {
          'contained': [
            patient,
            StubNode(
              'Organization',
              children: {
                'id': [StubNode('id', value: 'org1')],
              },
            ),
          ],
          'subject': [subject],
          'focus': [reference('Ref/x')],
        },
      );

      test('the same object as a contained resource stays in its container',
          () async {
        final engine = await FHIRPathEngine.create(
          _TypedStubWorkerContext(),
          _Resolves(patient),
        );
        final resolved = await engine.evaluate(
          observation,
          engine.parse('focus.resolve().generalPractitioner.resolve()'),
        );
        expect(resolved.map((n) => n.fhirType), ['Organization']);
      });

      test('an element, not a resource, is in %rootResource', () async {
        final engine = await FHIRPathEngine.create(
          _TypedStubWorkerContext(),
          _Resolves(subject),
        );
        final resolved = await engine.evaluate(
          observation,
          engine.parse('focus.resolve().resolve()'),
        );
        expect(resolved.map((n) => n.fhirType), ['Patient']);
      });
    });

    test('with no %rootResource, an element is held by %resource', () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final patient = JsonNode.resource(
        {
          'resourceType': 'Patient',
          'contained': [
            {'resourceType': 'Organization', 'id': 'o1'},
          ],
          'generalPractitioner': [
            {'reference': '#o1'},
          ],
        },
        elementTypes: types,
      );
      final reference = patient.getChildrenByName('generalPractitioner').first;
      final resolved = await engine.evaluateWithContext(
        null,
        patient,
        null,
        reference,
        engine.parse('resolve()'),
      );
      expect(resolved.map((n) => n.fhirType), ['Organization']);
    });

    test('a modifierExtension notes holders too', () async {
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final bundle = JsonNode.resource(
        {
          'resourceType': 'Bundle',
          'entry': [
            {
              'resource': {
                'resourceType': 'Observation',
                'contained': [device('d1')],
                'modifierExtension': [
                  {
                    'url': 'http://e/u',
                    'valueReference': {'reference': '#d1'},
                  },
                ],
              },
            },
          ],
        },
        elementTypes: {...types, '*.valueReference': 'Reference'},
      );
      final resolved = await engine.evaluate(
        bundle,
        engine.parse(
          "Bundle.entry.resource.extension('http://e/u').value.resolve()",
        ),
      );
      expect(resolved.map((n) => n.fhirType), ['Device']);
    });

    test('the longest operator chain is scanned and evaluated', () async {
      // 1,000 operators in a row is the most the parser takes
      // (org.hl7.fhir.core 7.0.10 MAX_OPERATOR_CHAIN).
      final engine = await FHIRPathEngine.create(
        _TypedStubWorkerContext(),
        _TypeFromString(),
      );
      final chain = List.filled(1001, '1').join(' + ');
      final result = await engine.evaluate(
        JsonNode.resource({'resourceType': 'Patient'}),
        engine.parse(chain),
      );
      expect(result.single.primitiveValue, '1001');
    });
  });
}
