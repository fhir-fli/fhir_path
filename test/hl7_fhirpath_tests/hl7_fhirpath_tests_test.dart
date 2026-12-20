import 'dart:io';

import 'package:collection/collection.dart';
import 'package:test/test.dart';

import 'suite.dart';

/// Runs every test in HL7's FHIRPath test suite for R4B (see suite.dart).
///
/// `known_failures.tsv` lists the tests this engine fails, with the
/// failure seen: from the main file, the `<hacker>` group (hacker_test.dart)
/// and the warnings file (here). Those are not yet
/// fixed and not yet checked one by one; HL7's suite can itself be wrong.
/// A listed test must still fail, the same way, and every other test must
/// pass, so a fix, a regression, a change in how a test fails or a new
/// upstream test each turns this red until the list is updated
/// (`dart run tool/hl7_fhirpath_tests_report.dart out.tsv` writes the
/// current results).
void main() {
  final known = <String, String>{
    for (final line in File('test/hl7_fhirpath_tests/known_failures.tsv')
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty))
      line.split('\t').first: line.split('\t').skip(1).join('\t'),
  };
  final tests = loadSuite();
  final warnings = loadWarnings();

  test('the suite and the known-failure list agree on test names', () {
    final ids = {for (final t in tests) t.id};
    expect(ids, hasLength(tests.length), reason: 'test ids are unique');
    final all = {
      ...ids,
      for (final t in loadHacker()) t.id,
      for (final name in warnings.keys) 'warnings/$name',
    };
    expect(known.keys.where((k) => !all.contains(k)), isEmpty);
  });

  test('the warnings file names only tests in the suite', () {
    final names = {for (final t in tests) t.name};
    expect(warnings.keys.where((n) => !names.contains(n)), isEmpty);
  });

  // HL7's warnings file: the static type warnings checking each named test
  // should give. This engine keeps no type warnings yet (fhir_path_engine
  // checkSingleton, operateTypes), so it reports none for each.
  for (final MapEntry(key: name, value: expected) in warnings.entries) {
    test('warnings/$name', () {
      const got = <String>[];
      final passed = const ListEquality<String>().equals(got, expected);
      final detail = passed
          ? ''
          : 'expected ${expected.length} warnings, got ${got.length}';
      final id = 'warnings/$name';
      if (known.containsKey(id)) {
        expect(passed, isFalse, reason: '$id now passes');
        expect(detail, known[id], reason: '$id fails differently');
      } else {
        expect(passed, isTrue, reason: detail);
      }
    });
  }

  // The runner itself: each way a result can be wrong is caught.
  group('runner', () {
    Future<bool> run(
      String expression,
      List<Hl7FpOutput> outputs, {
      String? invalid,
      bool ordered = true,
      String? input = 'patient-example.xml',
    }) async =>
        (await runTest(
          Hl7FpTest(
            group: 'Runner',
            name: expression,
            index: 1,
            expression: expression,
            invalid: invalid,
            outputs: outputs,
            inputFile: input,
            ordered: ordered,
          ),
        ))
            .passed;

    test('a wrong value, type or count fails', () async {
      expect(await run('1 + 1', [Hl7FpOutput('integer', '2')]), isTrue);
      expect(await run('1 + 1', [Hl7FpOutput('integer', '3')]), isFalse);
      expect(await run('1 + 1', [Hl7FpOutput('string', '2')]), isFalse);
      expect(await run('1 + 1', []), isFalse);
      expect(
        await run('Patient.name.given', [Hl7FpOutput('string', 'Peter')]),
        isFalse,
      );
    });

    test('an expected error that does not happen fails', () async {
      expect(await run('1 +', [], invalid: 'syntax'), isTrue);
      expect(await run('1 + 1', [], invalid: 'syntax'), isFalse);
      expect(await run('1 + 1', [], invalid: 'execution'), isFalse);
      expect(await run('1 + 1', [], invalid: 'semantic'), isFalse);
    });

    test('a check against the input type finds a wrong name', () async {
      expect(await run('Patient.nonsense', [], invalid: 'semantic'), isTrue);
      expect(await run('Patient.nonsense', []), isFalse);
    });

    test('dates carry their @; order counts unless unordered', () async {
      expect(
        await run('Patient.birthDate', [Hl7FpOutput('date', '@1974-12-25')]),
        isTrue,
      );
      expect(
        await run('Patient.birthDate', [Hl7FpOutput('date', '1974-12-25')]),
        isFalse,
      );
      final reversed = [
        Hl7FpOutput('integer', '2'),
        Hl7FpOutput('integer', '1'),
      ];
      expect(await run('1 | 2', reversed), isFalse);
      expect(await run('1 | 2', reversed, ordered: false), isTrue);
    });

    test('a Quantity compares value, unit and code exactly', () async {
      Future<bool> q(String e, String o) =>
          run(e, [Hl7FpOutput('Quantity', o)]);
      expect(await q("2.5 'mg'", "2.5 'mg'"), isTrue);
      expect(await q("2.5 'mg'", "2.50 'mg'"), isFalse);
      expect(await q("1 'g'", "1000 'mg'"), isFalse);
      expect(await q("1 'd'", '1 day'), isFalse);
    });

    test('a decimal keeps its text; integers and strings are kept', () {
      expect(
        decimalsAsText(r'{"a":"x\"1.5","b":9.5E+2,"c":-1,"d":1.0,"e":[2]}'),
        r'{"a":"x\"1.5","b":"9.5E+2","c":-1,"d":"1.0","e":[2]}',
      );
    });

    test("an XML input's decimals keep the XML's text", () {
      const xml = '<P><v value="9.5e2"/><w value="1"/><v value="1.5e-3"/></P>';
      expect(
        withXmlDecimals('{"a":"9.5E+2","b":1,"c":"0.0015"}', xml),
        '{"a":"9.5e2","b":1,"c":"1.5e-3"}',
      );
      expect(
        () => withXmlDecimals('{"a":"9.5E+3","b":1,"c":"0.0015"}', xml),
        throwsStateError,
      );
    });

    test('a test with no input is type-checked too', () async {
      expect(
        await run('1.given', [], invalid: 'semantic', input: null),
        isTrue,
      );
    });

    test('an XML input is read from its converted JSON', () async {
      expect(
        await run(
          'Observation.value.value',
          [Hl7FpOutput('decimal', '185')],
          input: 'observation-example.xml',
        ),
        isTrue,
      );
    });
  });

  for (final t in tests) {
    test(t.id, () async {
      final r = await runTest(t);
      if (known.containsKey(t.id)) {
        expect(
          r.passed,
          isFalse,
          reason: '${t.id} now passes: take it out of known_failures.tsv',
        );
        // The same failure as recorded, so a change in how it fails shows.
        expect(r.detail, known[t.id], reason: '${t.id} fails differently');
      } else {
        expect(r.passed, isTrue, reason: r.detail);
      }
    });
  }
}
