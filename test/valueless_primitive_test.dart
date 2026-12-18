// A FHIR primitive with extensions and no value, such as JSON
// "_family": {"extension": [...]} with no "family", has no FHIRPath value.
// FHIR R5 fhirpath.html (2.1.9.1.2, read 2026-12-18), verbatim: "The
// evaluation engine will automatically convert the value of FHIR types
// representing primitives to FHIRPath types when they are used in
// expressions"; and getValue() (2.1.9.1.5): "Return the underlying system
// value for the FHIR primitive if the input collection contains a single
// value which is a FHIR primitive, and it has a primitive value ...
// Otherwise the return value is empty." So where a string function or a
// math operator reads the value, such an element is an empty collection,
// and FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en) gives the result for an
// empty one: each string function's "If the input collection is empty, the
// result is empty"; Math: "the math operators will return an empty
// collection if one or both of the operands are empty"; & (String
// concatenation): "an empty operand is taken to be the empty string".
//
// The element itself is still there: exists() is true.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

const Map<String, Object> _ext = {
  'extension': [
    {'url': 'http://example.org/x', 'valueBoolean': true},
  ],
};

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJson(const {
      'resourceType': 'Patient',
      'id': 'p',
      '_active': _ext,
      '_birthDate': _ext,
      '_multipleBirthInteger': _ext,
      'name': [
        {'_family': _ext},
        {'family': 'b'},
        {'family': 'c'},
      ],
    });
  });

  Future<List<String?>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) (x as FhirBase).primitiveValue];
  }

  const f = 'Patient.name[0].family';

  test('the element is there', () async {
    expect(await run('$f.exists()'), ['true']);
    expect(await run('$f.count()'), ['1']);
  });

  group('a string function on it gives empty', () {
    for (final expression in const [
      "$f.indexOf('')",
      '$f.substring(0)',
      "$f.startsWith('')",
      "$f.endsWith('')",
      "$f.contains('')",
      '$f.upper()',
      '$f.lower()',
      "$f.replace('', 'x')",
      "$f.matches('.*')",
      "$f.matchesFull('.*')",
      "$f.replaceMatches('.*', 'x')",
      '$f.length()',
      '$f.toChars()',
      "$f.encode('hex')",
      "$f.decode('hex')",
      "$f.escape('html')",
      "$f.unescape('html')",
      '$f.trim()',
      "$f.split(',')",
      "$f.join(',')",
      // A FHIR boolean with no value has no value to read either.
      "Patient.active.matchesFull('x')",
    ]) {
      test(expression, () async {
        expect(await run(expression), <String?>[]);
      });
    }
  });

  // FHIRPath 3.0.0 (Functions, empty collections), verbatim: "If a
  // single-input operator or function is passed an empty collection as an
  // argument, the result is an empty collection".
  group('as an argument it is empty', () {
    for (final expression in const [
      "'abc'.indexOf($f)",
      "'abc'.startsWith($f)",
      "'abc'.endsWith($f)",
      "'abc'.contains($f)",
      "'abc'.matches($f)",
      "'abc'.matchesFull($f)",
      "'abc'.replace($f, 'x')",
      "'abc'.replace('a', $f)",
      "'abc'.replaceMatches($f, 'x')",
      "'abc'.replaceMatches('a', $f)",
      "'abc'.substring(Patient.multipleBirth)",
    ]) {
      test(expression, () async {
        expect(await run(expression), <String?>[]);
      });
    }

    // Where a section says otherwise, that wins.
    for (final (expression, expected) in const [
      // substring: "If an empty length is provided, the behavior is the
      // same as if length had not been provided."
      ("'abcdef'.substring(2, Patient.multipleBirth)", ['cdef']),
      // matchesFull: the flags parameter is optional, and the section does
      // not say an empty one empties the result; HL7's fhirpath.js
      // (resolveRegexFlags) reads an empty flags argument as no flags.
      ("'abc'.matchesFull('abc', $f)", ['true']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('a math operator with it gives empty', () {
    for (final expression in const [
      "$f + 'x'",
      "'x' + $f",
      'Patient.multipleBirth + 1',
      '1 + Patient.multipleBirth',
      'Patient.multipleBirth - 1',
      'Patient.multipleBirth * 2',
      'Patient.multipleBirth / 2',
      'Patient.multipleBirth div 2',
      'Patient.multipleBirth mod 2',
      "Patient.birthDate + 1 'day'",
      // A sign. Unary operators: "If the input collection is empty, the
      // result is empty ({ }).".
      '-Patient.multipleBirth',
    ]) {
      test(expression, () async {
        expect(await run(expression), <String?>[]);
      });
    }
  });

  // With another item it is still an item: more than one is an error
  // (FHIRPath 3.0.0 Math, "If there is more than one item ... the
  // evaluation of the expression will end and signal an error"; String
  // Manipulation says the same).
  group('two items, one with no value, are still two', () {
    for (final expression in const [
      "Patient.name.take(2).family + 'x'",
      "'x' + Patient.name.take(2).family",
      "Patient.name.take(2).family & 'x'",
      "Patient.name.take(2).family.matchesFull('b')",
    ]) {
      test('$expression is an error', () async {
        expect(() => run(expression), throwsA(isA<PathEngineException>()));
      });
    }
  });

  group('& reads it as the empty string', () {
    for (final (expression, expected) in const [
      ("$f & 'x'", ['x']),
      ("'x' & $f", ['x']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('join', () {
    for (final (expression, expected) in const [
      // The specification's examples.
      ("('A' | 'B' | 'C').join()", ['ABC']),
      ("('A' | 'B' | 'C').join(',')", ['A,B,C']),
      // "If the input is empty, the result is empty."
      ("{}.join(',')", <String>[]),
      // An item with no value adds nothing.
      ("Patient.name.family.join(',')", ['b,c']),
      ("Patient.name.take(1).family.join(',')", <String>[]),
      ('Patient.name.take(1).family.join()', <String>[]),
      // A value-less boolean among strings adds nothing either.
      ("(Patient.active | Patient.name.family).join(',')", ['b,c']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }

    // "The join function takes a collection of strings."
    for (final expression in const [
      "(1 | 2).join(',')",
      "Patient.name.join(',')",
    ]) {
      test('$expression is an error', () async {
        expect(() => run(expression), throwsA(isA<PathEngineException>()));
      });
    }
  });
}
