// String to Integer, and the indexer, at the edges of the Integer range.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text), verbatim:
// - Integer: "The Integer type represents whole numbers in the range -2^31
//   to 2^31-1."
// - toInteger() / convertsToInteger(): a String "not convertible to an
//   integer (using the regex format (\+|-)?\d+)" gives empty / false.
// - Indexer: "If the input collection is empty ({ }), or the index lies
//   outside the boundaries of the input collection, an empty collection is
//   returned."
// HL7 Java (core 7.0.10) Utilities.isInteger checks the range, and funcItem
// checks index >= 0. tests-fhir-r4b.xml testStringLiteralConvertsToInteger
// TooSmall and testIndexer3.

import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  final patient = Resource.fromJson(const {
    'resourceType': 'Patient',
    'name': [
      {'family': 'A'},
      {'family': 'B'},
      {'family': 'C'},
    ],
  });

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  group('convertsToInteger() on a String', () {
    for (final (text, expected) in [
      ('-2147483648', 'true'),
      ('2147483647', 'true'),
      ('-2147483649', 'false'),
      ('2147483648', 'false'),
      ('-9999999999', 'false'),
      ('9999999999', 'false'),
      ('99999999999', 'false'),
      ('+5', 'true'),
      ('0000000000001', 'true'),
      ('-0', 'true'),
      ('-002147483648', 'true'),
      ('-002147483649', 'false'),
      (' 5', 'false'),
      ('5 ', 'false'),
      ('-', 'false'),
      ('+', 'false'),
      ('', 'false'),
      ('1.0', 'false'),
    ]) {
      test("'$text' is $expected", () async {
        expect(await run("'$text'.convertsToInteger()"), [expected]);
      });
    }
  });

  group('toInteger() on a String', () {
    test('in range converts', () async {
      expect(await run("'-2147483648'.toInteger()"), ['-2147483648']);
      expect(await run("'+5'.toInteger()"), ['5']);
      expect(await run("'0000000000001'.toInteger()"), ['1']);
    });
    test('out of range or not the format is empty', () async {
      expect(await run("'-9999999999'.toInteger()"), isEmpty);
      expect(await run("'2147483648'.toInteger()"), isEmpty);
      expect(await run("' 5'.toInteger()"), isEmpty);
    });
  });

  group('toInteger() on a Boolean and on the text true', () {
    // "the item is a Boolean, where true results in a 1 and false results
    // in a 0"; a String not of the format (\+|-)?\d+ is empty. Run
    // 2026-12-24: fhirpath.js, fhirpathpy and Firely agree; HL7 Java gives
    // 1 for 'true'.
    test('a Boolean converts', () async {
      expect(await run('true.toInteger()'), ['1']);
      expect(await run('false.toInteger()'), ['0']);
      final active = Resource.fromJson(const {
        'resourceType': 'Patient',
        'active': true,
      });
      final got = await engine.evaluate(
        active,
        engine.parse('Patient.active.toInteger()'),
      );
      expect([for (final x in got) x.primitiveValue], ['1']);
    });
    test("the text 'true' or 'false' is empty", () async {
      expect(await run("'true'.toInteger()"), isEmpty);
      expect(await run("'false'.toInteger()"), isEmpty);
    });
  });

  group('indexer', () {
    test('in range', () async {
      expect(await run('Patient.name[0].family'), ['A']);
      expect(await run('Patient.name[2].family'), ['C']);
    });
    test('a negative index is empty, not an error', () async {
      expect(await run('Patient.name[-1]'), isEmpty);
      expect(await run('Patient.name[-3]'), isEmpty);
    });
    test('a computed or String index', () async {
      expect(await run('Patient.name[1 + 1].family'), ['C']);
      expect(await run('Patient.name[0 - 1]'), isEmpty);
      expect(await run("Patient.name['1'].family"), ['B']);
    });
    test('past the end is empty', () async {
      expect(await run('Patient.name[3]'), isEmpty);
      expect(await run('Patient.name[2147483648]'), isEmpty);
    });
  });
}
