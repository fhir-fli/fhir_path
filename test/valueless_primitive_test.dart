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

  const m = 'Patient.multipleBirth';
  const d = 'Patient.birthDate';
  const a = 'Patient.active';

  // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), each of
  // these functions, verbatim: "If the input collection is empty, the
  // result is empty." fhirpath.js 6.0.0, fhirpathpy 3.0.3 and Firely SDK
  // 5.13.4 give empty here (run 2026-12-18).
  group('a math, conversion or boundary function on it gives empty', () {
    for (final expression in const [
      '$m.abs()',
      '$m.ceiling()',
      '$m.exp()',
      '$m.floor()',
      '$m.ln()',
      '$m.log(10)',
      '$m.power(2)',
      '$m.round()',
      '$m.sqrt()',
      '$m.truncate()',
      '$m.lowBoundary()',
      '$m.highBoundary()',
      '$m.precision()',
      '$d.lowBoundary()',
      '$d.highBoundary()',
      '$d.precision()',
      '$m.toString()',
      '$a.toString()',
      '$d.toString()',
      '$f.toString()',
      '$m.toInteger()',
      '$m.toDecimal()',
      '$m.toQuantity()',
      '$a.toBoolean()',
      '$d.toDate()',
      '$d.toDateTime()',
      '$d.toTime()',
      // A total with an unknown item is unknown (fhirpath.js, fhirpathpy).
      '$m.sum()',
      '($m | 3).sum()',
    ]) {
      test(expression, () async {
        expect(await run(expression), <String?>[]);
      });
    }
  });

  // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
  // Comparison, verbatim: "If one or both of the arguments is an empty
  // collection, a comparison operator will return an empty collection."
  group('a comparison with it gives empty', () {
    for (final expression in const [
      '$m < 3',
      '$m > 3',
      '$m <= 3',
      '$m >= 3',
      '3 < $m',
      '$d < @2020',
      "$f > 'a'",
    ]) {
      test(expression, () async {
        expect(await run(expression), <String?>[]);
      });
    }
  });

  // It converts to nothing: false, as in Firely SDK 5.13.4, fhirpath.js
  // 6.0.0 and fhirpathpy 3.0.3 (run 2026-12-18).
  group('convertsTo... on it is false', () {
    for (final expression in const [
      '$m.convertsToInteger()',
      '$m.convertsToDecimal()',
      '$m.convertsToString()',
      '$m.convertsToQuantity()',
      '$a.convertsToBoolean()',
      '$d.convertsToDate()',
      '$d.convertsToDateTime()',
      '$d.convertsToTime()',
    ]) {
      test(expression, () async {
        expect(await run(expression), ['false']);
      });
    }
  });

  // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), each
  // convertsTo... and precision(), verbatim: "If the input collection is
  // empty, the result is empty."
  group('on a missing element', () {
    for (final expression in const [
      'Patient.gender.convertsToInteger()',
      'Patient.gender.convertsToDecimal()',
      'Patient.gender.convertsToString()',
      'Patient.gender.convertsToQuantity()',
      'Patient.gender.convertsToBoolean()',
      'Patient.gender.convertsToDate()',
      'Patient.gender.convertsToDateTime()',
      'Patient.gender.convertsToTime()',
      'Patient.deceased.precision()',
    ]) {
      test('$expression is empty', () async {
        expect(await run(expression), <String?>[]);
      });
    }
  });

  // Unchanged. Equality treats it as a value that is not 3 (HL7 Java,
  // Firely, fhirpath.js, fhirpathpy all agree, run 2026-12-18). Boolean
  // logic reads it by FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read
  // 2026-12-18), Singleton Evaluation of Collections, verbatim: "ELSE IF
  // the collection contains a single node AND the expected input type is
  // Boolean THEN The collection evaluates to true" (Firely agrees).
  group('kept as before', () {
    for (final (expression, expected) in const [
      ('$m = 3', ['false']),
      ('$m != 3', ['true']),
      ('$m ~ 3', ['false']),
      ('$a.not()', ['false']),
      ('$a and true', ['true']),
      ('$a or false', ['true']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  test('two items, one with no value, are still two for toString()', () {
    expect(
      () => run('Patient.name.take(2).family.toString()'),
      throwsA(isA<PathEngineException>()),
    );
  });

  // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), verbatim:
  // "If a single-input operator or function is passed an empty collection
  // as an argument, the result is an empty collection". Inside a
  // function's argument a bare path starts from the function's input, so
  // the value-less element is reached through %resource.
  group('as a math, boundary or string argument it is empty', () {
    for (final expression in const [
      '1.5.round(%resource.multipleBirth)',
      '1.5.round({})',
      '1.587.lowBoundary(%resource.multipleBirth)',
      '1.587.lowBoundary({})',
      '1.587.highBoundary(%resource.multipleBirth)',
      '1.587.highBoundary({})',
      "'a,b'.split(%resource.name[0].family)",
      "'a,b'.split({})",
      "'ab'.encode(%resource.name[0].family)",
      "'ab'.encode({})",
      "'6162'.decode({})",
      "'a&b'.escape({})",
      "'a&amp;b'.unescape({})",
      "'6162'.decode(%resource.name[0].family)",
      "'a&b'.escape(%resource.name[0].family)",
      "'a&amp;b'.unescape(%resource.name[0].family)",
    ]) {
      test(expression, () async {
        expect(await run(expression), <String?>[]);
      });
    }
  });

  // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), sum(),
  // verbatim: "All items in the input collection SHALL be the same type,
  // otherwise an exception is thrown." A value-less item does not hide
  // that; precision() on several items is an error.
  group('still errors', () {
    for (final expression in const [
      "($m | 'a').sum()",
      'Patient.name.family.sum()',
      "('a' | 'b').sum()",
      '(1.5 | 2.25).precision()',
      "'abc'.lowBoundary({})",
      "'abc'.highBoundary({})",
      'true.lowBoundary(%resource.multipleBirth)',
    ]) {
      test('$expression is an error', () async {
        expect(() => run(expression), throwsA(isA<PathEngineException>()));
      });
    }
  });

  test('sum() of valued numbers is unchanged', () async {
    expect(await run('(1 | 2 | 3).sum()'), ['6']);
  });
}
