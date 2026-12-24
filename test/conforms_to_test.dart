import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/stub_model.dart';

/// conformsTo(structure) as the bound FHIR version defines it, read
/// 2026-12-24:
/// - hl7.org/fhir/R4B/fhirpath.html (R4 says the same): "If the structure
///   cannot be resolved to a valid profile, an error is thrown. If the
///   input contains more than one element, an error is thrown. If the
///   input is empty, the result is empty."
/// - hl7.org/fhir/R5/fhirpath.html (6.0.0-ballot2 and -ballot3 say the
///   same): "If the input is not a single item, the structure is empty, or
///   the structure cannot be resolved to a valid profile, the result is
///   empty."
///
/// The host answers true or false for a profile it knows and null for one
/// it cannot find; the engine never turns null into false.
class _Profiles implements IEvaluationContext {
  _Profiles(this.answers);

  /// Profile url -> whether the item conforms; a url not here is unknown.
  final Map<String, bool> answers;
  final List<(String, String)> asked = [];

  @override
  Future<bool?> conformsToProfile(
    FHIRPathEngine engine,
    Object? appContext,
    FhirNode item,
    String url,
  ) async {
    asked.add((item.fhirType, url));
    return answers[url];
  }

  @override
  List<FhirNode>? resolveConstant(
    FHIRPathEngine? engine,
    Object? appContext,
    String? name,
    bool beforeContext,
    bool explicitConstant,
  ) =>
      null;

  @override
  TypeDetails? resolveConstantType(
    FHIRPathEngine engine,
    Object appContext,
    String name,
    bool explicitConstant,
  ) =>
      null;

  @override
  bool fpLog(String argument, List<FhirNode> focus) => false;

  @override
  FunctionDetails? resolveFunction(
    FHIRPathEngine engine,
    String functionName,
  ) =>
      null;

  @override
  TypeDetails? checkFunction(
    FHIRPathEngine engine,
    Object appContext,
    String functionName,
    TypeDetails focus,
    List<TypeDetails> parameters,
  ) =>
      null;

  @override
  List<FhirNode>? executeFunction(
    FHIRPathEngine engine,
    Object? appContext,
    List<FhirNode> focus,
    String? functionName,
    List<List<FhirNode>> parameters,
  ) =>
      null;

  @override
  FhirNode? resolveReference(
    FHIRPathEngine engine,
    Object appContext,
    String url,
    FhirNode refContext,
  ) =>
      null;

  @override
  Future<FhirNode?> resolveValueSet(
    FHIRPathEngine engine,
    Object? appContext,
    String url,
  ) async =>
      null;
}

class _VersionedWorker extends StubWorkerContext {
  _VersionedWorker(this.version);

  final String version;

  @override
  String getVersion() => version;
}

const _patientProfile = 'http://hl7.org/fhir/StructureDefinition/Patient';
const _personProfile = 'http://hl7.org/fhir/StructureDefinition/Person';

StubNode _name(String family) => StubNode(
      'HumanName',
      children: {
        'family': [StubNode('string', value: family)],
      },
    );

final _patient = StubNode(
  'Patient',
  resource: true,
  children: {
    'name': [_name('Chalmers'), _name('Windsor')],
  },
);

final _onePatientName = StubNode(
  'Patient',
  resource: true,
  children: {
    'name': [_name('Chalmers')],
  },
);

Future<List<String>> _eval(
  String version,
  _Profiles host,
  FhirNode input,
  String expression,
) async {
  final engine = await FHIRPathEngine.create(_VersionedWorker(version), host);
  final result = await engine.evaluate(input, engine.parse(expression));
  return [for (final n in result) n.primitiveValue ?? n.fhirType];
}

void main() {
  for (final version in ['4.0.1', '4.3.0', '5.0.0', '6.0.0']) {
    final r5 = version.startsWith('5') || version.startsWith('6');
    group('FHIR $version', () {
      late _Profiles host;
      setUp(
        () => host = _Profiles({_patientProfile: true, _personProfile: false}),
      );

      test('a known profile the item conforms to is true', () async {
        expect(
          await _eval(
            version,
            host,
            _patient,
            "conformsTo('$_patientProfile')",
          ),
          ['true'],
        );
        expect(host.asked, [('Patient', _patientProfile)]);
      });

      test('a known profile the item fails is false', () async {
        expect(
          await _eval(version, host, _patient, "conformsTo('$_personProfile')"),
          ['false'],
        );
      });

      test('the one item is handed to the host, not its parent', () async {
        await _eval(
          version,
          host,
          _onePatientName,
          "name.conformsTo('$_patientProfile')",
        );
        expect(host.asked, [('HumanName', _patientProfile)]);
      });

      test('empty input is empty and asks the host nothing', () async {
        expect(
          await _eval(
            version,
            host,
            _patient,
            "telecom.conformsTo('$_patientProfile')",
          ),
          isEmpty,
        );
        expect(host.asked, isEmpty);
      });

      const many = "name.conformsTo('$_patientProfile')";
      const unknown = "conformsTo('http://example.org/not-known')";
      if (r5) {
        test('more than one item is empty', () async {
          expect(await _eval(version, host, _patient, many), isEmpty);
          expect(host.asked, isEmpty);
        });
        test('a profile the host cannot find is empty, not false', () async {
          expect(await _eval(version, host, _patient, unknown), isEmpty);
        });
        test('an empty structure is empty', () async {
          expect(
            await _eval(version, host, _patient, "conformsTo('')"),
            isEmpty,
          );
          expect(host.asked, isEmpty);
        });
      } else {
        test('more than one item is an error', () async {
          await expectLater(
            _eval(version, host, _patient, many),
            throwsA(isA<PathEngineException>()),
          );
          expect(host.asked, isEmpty);
        });
        test('a profile the host cannot find is an error, not false', () async {
          await expectLater(
            _eval(version, host, _patient, unknown),
            throwsA(isA<PathEngineException>()),
          );
        });
        test('an empty structure cannot be resolved: an error', () async {
          await expectLater(
            _eval(version, host, _patient, "conformsTo('')"),
            throwsA(isA<PathEngineException>()),
          );
          expect(host.asked, isEmpty);
        });
      }
    });
  }

  // A host whose resolveConstant answers null for a name it does not know
  // gets the same unknown-constant error as no host: a host added for
  // conformsTo() changes nothing else.
  test('a constant the host does not know is the no-host error', () async {
    Future<Object?> errorWith(IEvaluationContext? host) async {
      final engine = await FHIRPathEngine.create(
        _VersionedWorker('4.3.0'),
        host,
      );
      try {
        await engine.evaluate(_patient, engine.parse('%notDefined'));
      } on PathEngineException catch (e) {
        return e.toString();
      }
      return null;
    }

    final withHost = await errorWith(_Profiles({}));
    expect(withHost, isNotNull);
    expect(withHost, await errorWith(null));
  });

  test('an unknown function allowed is the same with or without the host',
      () async {
    Future<Object?> outcome(IEvaluationContext? host) async {
      final engine =
          await FHIRPathEngine.create(_VersionedWorker('4.3.0'), host)
            ..allowUnknownFunctions = true;
      try {
        return (await engine.evaluate(_patient, engine.parse('foo()'))).length;
      } on Object catch (e) {
        return e.toString();
      }
    }

    expect(await outcome(_Profiles({})), await outcome(null));
  });

  test('with no host, conformsTo is an error (Java funcConformsTo)', () async {
    final engine = await FHIRPathEngine.create(_VersionedWorker('4.3.0'));
    await expectLater(
      engine.evaluate(_patient, engine.parse("conformsTo('$_patientProfile')")),
      throwsA(isA<PathEngineException>()),
    );
  });
}
