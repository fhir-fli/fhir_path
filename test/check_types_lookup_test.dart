import 'dart:convert';
import 'dart:io';

import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

/// How check() finds the definition of a type it is given by name.
///
/// HL7's Java engine (org.hl7.fhir.core 7.0.10) asks its TypeManager, which
/// holds every non-constraint StructureDefinition by its `type` as each is
/// cached (BaseWorkerContext.java lines 528 and 629; TypeManager.java lines
/// 51-125). So a definition cached later is found, one canonical held in two
/// versions is found (pickMasterDefinition), and a logical model is found by
/// its type name whatever its url.
const _fixture = 'test/fixtures/check_types_r4b';

Map<String, dynamic> _json(String id) {
  final file = File('$_fixture/StructureDefinition-$id.json');
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

CanonicalResourceCache _cache({Set<String> except = const {}}) {
  final cache = CanonicalResourceCache();
  for (final f in Directory(_fixture).listSync().whereType<File>()) {
    final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    if (except.contains(j['id'])) continue;
    cache.see(StructureDefinition.fromJson(j));
  }
  return cache;
}

Future<String> _check(
  FHIRPathEngine engine,
  String context,
  String expression,
) async {
  final t = await engine.check(
    Object(),
    resourceType: context.split('.').first,
    context: context,
    expressionString: expression,
  );
  return t.describe();
}

void main() {
  test('a definition cached after the first check is found', () async {
    final cache = _cache(except: {'Patient'});
    final engine =
        await FHIRPathEngine.create(WorkerContext(resourceCache: cache));
    expect(
      await _check(engine, 'Observation', 'status'),
      '[http://hl7.org/fhir/StructureDefinition/code]',
    );
    cache.see(StructureDefinition.fromJson(_json('Patient')));
    expect(
      await _check(engine, 'Patient', 'gender'),
      '[http://hl7.org/fhir/StructureDefinition/code]',
    );
  });

  test('a type held in two versions of its canonical is found', () async {
    final cache = _cache();
    final v2 = _json('Patient')
      ..['id'] = 'Patient-v2'
      ..['version'] = '4.3.1';
    cache.see(StructureDefinition.fromJson(v2));
    final engine =
        await FHIRPathEngine.create(WorkerContext(resourceCache: cache));
    expect(
      await _check(engine, 'Patient', 'gender'),
      '[http://hl7.org/fhir/StructureDefinition/code]',
    );
  });

  test('a logical model is found by its type name', () async {
    final cache = _cache()
      ..see(
        StructureDefinition.fromJson({
          'resourceType': 'StructureDefinition',
          'id': 'MyModel',
          'url': 'http://example.org/StructureDefinition/MyModel',
          'name': 'MyModel',
          'status': 'draft',
          'kind': 'logical',
          'abstract': false,
          'type': 'MyModel',
          'baseDefinition': 'http://hl7.org/fhir/StructureDefinition/Element',
          'derivation': 'specialization',
          'snapshot': {
            'element': [
              {'id': 'MyModel', 'path': 'MyModel', 'min': 0, 'max': '*'},
              {
                'id': 'MyModel.label',
                'path': 'MyModel.label',
                'min': 0,
                'max': '1',
                'type': [
                  {'code': 'string'},
                ],
              },
            ],
          },
        }),
      );
    final engine =
        await FHIRPathEngine.create(WorkerContext(resourceCache: cache));
    expect(
      await _check(engine, 'MyModel', 'label'),
      '[http://hl7.org/fhir/StructureDefinition/string]',
    );
  });
}
