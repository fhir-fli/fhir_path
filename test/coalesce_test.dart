// coalesce() against HL7's Java engine. Every expected result is what
// validator_cli's FHIRPathEngine (org.hl7.fhir.core 7.0.10, r5 engine)
// printed for the same expression on the same two resources, run
// 2026-12-16, shown as in arithmetic_test.dart: the result's type, whether
// it is a System value (S.) or a FHIR element (F.), and its value. The first
// nine are the five examples under coalesce() in the FHIRPath 3.0
// specification (github.com/HL7/FHIRPath, input/pages/index.md) and
// variants of them; the telecom example adds .value to show which item it
// picked.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

const _patient = <String, dynamic>{
  'resourceType': 'Patient',
  'id': 'p1',
  'identifier': [
    {
      'system': 'http://example.org/other',
      'value': 'X1',
    },
    {
      'system': 'http://example.org/identifier',
      'value': 'ID-7',
    },
  ],
  'name': [
    {
      'use': 'usual',
      'family': 'Smith',
      'given': [
        'Ann',
        'Marie',
      ],
    },
    {
      'use': 'nickname',
      'text': 'Annie',
    },
    {
      'family': 'Jones',
      'text': 'A. Jones',
    },
  ],
  'telecom': [
    {
      'system': 'phone',
      'use': 'work',
      'value': '555-0100',
    },
    {
      'system': 'phone',
      'use': 'home',
      'value': '555-0199',
    },
  ],
  'active': true,
};

const _observation = <String, dynamic>{
  'resourceType': 'Observation',
  'id': 'o1',
  'status': 'final',
  'code': {
    'coding': [
      {
        'system': 'http://loinc.org',
        'code': '8867-4',
      },
      {
        'system': 'http://snomed.info/sct',
        'code': '364075005',
      },
    ],
  },
};

/// (expression, Java's result)
const _cases = <(String, String)>[
  (
    "Patient.coalesce(name.where(use='official'), "
        "name.where(use='usual'), name.first()).text",
    '[]',
  ),
  (
    "Patient.coalesce(name.where(use='official'), "
        "name.where(use='usual'), name.first()).family",
    '[F.string:Smith, ]',
  ),
  (
    "Patient.name.select(coalesce(family & ' ' & given.join(', "
        "'), text, 'unknown'))",
    '[S.string:Smith Ann, Marie, S.string: , S.string:Jones , ]',
  ),
  (
    "Patient.name.select(coalesce(family, text, 'unknown'))",
    '[F.string:Smith, F.string:Annie, F.string:Jones, ]',
  ),
  (
    'coalesce(Patient.identifier.where(system = '
        "'http://example.org/identifier').value.first(), 'unknown')",
    '[F.string:ID-7, ]',
  ),
  (
    'coalesce(Patient.identifier.where(system = '
        "'http://example.org/none').value.first(), 'unknown')",
    '[S.string:unknown, ]',
  ),
  (
    "coalesce(telecom.where(use='mobile'), "
        "telecom.where(use='home'), telecom.where(use='work'), "
        'telecom).first().value',
    '[F.string:555-0199, ]',
  ),
  (
    "coalesce(code.coding.where(system='http://snomed.info/sct'), "
        'code.coding).first().code',
    '[F.code:364075005, ]',
  ),
  (
    "coalesce(code.coding.where(system='http://example.org/none'), "
        'code.coding).first().code',
    '[F.code:8867-4, ]',
  ),
  ('coalesce({})', '[]'),
  ('coalesce({}, {})', '[]'),
  ('coalesce({}, 1)', '[S.integer:1, ]'),
  ('coalesce(1, 2)', '[S.integer:1, ]'),
  ('coalesce({}, 1 | 2 | 3)', '[S.integer:1, S.integer:2, S.integer:3, ]'),
  ("coalesce({}, {}, 'c')", '[S.string:c, ]'),
  ("coalesce('a', 1 / 0)", '[S.string:a, ]'),
  ("coalesce('a', (1 | 2).single())", '[S.string:a, ]'),
  ("coalesce(name.given, 'x').count()", '[S.integer:2, ]'),
  (
    "coalesce(name.where(use='none').given, name.given).count()",
    '[S.integer:2, ]',
  ),
  ("coalesce(1, 'a') is Integer", '[S.boolean:true, ]'),
  ('Patient.coalesce(active)', '[F.boolean:true, ]'),
  ('name.first().coalesce(family, text)', '[F.string:Smith, ]'),
  (r'name.coalesce($this.family)', '[]'),
  ('coalesce(%resource.active, false)', '[F.boolean:true, ]'),
];

String _show(FhirBase x) {
  final sys = (x is Element && (x.disallowExtensions ?? false)) ? 'S.' : 'F.';
  return '$sys${x.fhirType}:${x.primitiveValue}';
}

void main() {
  late FHIRPathEngine engine;
  late Resource observation;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    observation = Resource.fromJson(_observation);
    patient = Resource.fromJson(_patient);
  });

  Future<String> run(String expression) async {
    final base = expression.contains('code.coding') ? observation : patient;
    final result = await engine.evaluate(base, engine.parse(expression));
    return '[${result.map((x) => '${_show(x as FhirBase)}, ').join()}]';
  }

  group('coalesce() as HL7 Java computes it', () {
    for (final (expression, expected) in _cases) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  // FHIRPath 3.0: "arguments after the first non-empty argument are not
  // evaluated". (1 | 2).single() is an error whenever it runs.
  test('an argument after the first non-empty one is not evaluated', () async {
    expect(await run("coalesce('a', (1 | 2).single())"), '[S.string:a, ]');
    await expectLater(
      run('coalesce({}, (1 | 2).single())'),
      throwsA(isA<PathEngineException>()),
    );
  });

  // Java: checkParamCount(lexer, location, exp, 1, Integer.MAX_VALUE).
  test('coalesce() needs at least one argument', () {
    expect(
      () => engine.parse('coalesce()'),
      throwsA(
        predicate(
          (e) => '$e'.contains(
            'The function "coalesce" requires between 1 and 2147483647 '
            'parameters',
          ),
        ),
      ),
    );
  });
}
