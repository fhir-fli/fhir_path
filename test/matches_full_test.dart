// matchesFull(regex : String, [flags : String]) : Boolean. FHIRPath 3.0.0
// (hl7.org/fhirpath/STU3/en, Functions > String Manipulation > matchesFull,
// read 2026-12-18), verbatim:
//
//   "Returns true when the value completely matches the given regular
//   expression (implying that the start/end of line markers ^, $ are always
//   surrounding the regex expression provided). Regular expressions should
//   function consistently, regardless of any culture- and locale-specific
//   settings in the environment, should be case-sensitive, use 'single line'
//   mode and allow Unicode characters."
//   "If the input collection or regex are empty, the result is empty ({ })."
//   "If the input collection contains multiple items, or the flags parameter
//   contains invalid values, the evaluation of the expression will end and
//   signal an error to the calling environment."
//   "The optional flags parameter can be set to: i to perform a
//   case-insensitive search (otherwise is case-sensitive); m - Matches the
//   start and end of each line using ^ and $ (multi-line)(not only
//   begin/end of string)"
//
// The first three cases are the section's own examples; the rest follow
// from the sentences quoted, as each comment says. Not Java's: validator_cli
// (FHIRPathEngine.funcMatchesFull) answers false for an empty input, for
// several items and for the empty string, and takes no flags.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJson(const {
      'resourceType': 'Patient',
      'id': 'p',
      '_active': {
        'extension': [
          {'url': 'http://example.org/x', 'valueBoolean': true},
        ],
      },
      'text': {
        'status': 'generated',
        'div': '<div xmlns="http://www.w3.org/1999/xhtml">hi</div>',
      },
      'name': [
        {'family': 'a'},
        {'family': 'b'},
        {
          '_family': {
            'extension': [
              {'url': 'http://example.org/x', 'valueBoolean': true},
            ],
          },
        },
      ],
    });
  });

  Future<List<String?>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) (x as FhirBase).primitiveValue];
  }

  group("the specification's examples", () {
    for (final (expression, expected) in const [
      (
        "'http://fhir.org/guides/cqf/common/Library/FHIR-ModelInfo|4.0.1'"
            ".matchesFull('Library')",
        ['false'],
      ),
      ("'N8000123123'.matchesFull('N[0-9]{8}')", ['false']),
      ("'N8000123123'.matchesFull('N[0-9]{10}')", ['true']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('the whole value must match', () {
    for (final (expression, expected) in const [
      // FHIR's id pattern (R4B datatypes, id): a match of the first three
      // characters is not a complete match.
      (r"'bad id!'.matchesFull('[A-Za-z0-9\\-\\.]{1,64}')", ['false']),
      (r"'good-id.1'.matchesFull('[A-Za-z0-9\\-\\.]{1,64}')", ['true']),
      ("'abc'.matchesFull('b')", ['false']),
      ("'abc'.matchesFull('ab')", ['false']),
      ("'abc'.matchesFull('bc')", ['false']),
      // An alternative that matches only a prefix does not decide the
      // answer: 'ab' is completely matched by the second alternative.
      ("'ab'.matchesFull('a|ab')", ['true']),
      ("'ab'.matchesFull('ab|a')", ['true']),
      // The alternatives are grouped before the markers go round them:
      // ^b|a$ would match 'ba'.
      ("'ba'.matchesFull('b|a')", ['false']),
      // Markers the pattern already has change nothing.
      (r"'abc'.matchesFull('^abc$')", ['true']),
      // 'single line' mode: . matches a line break.
      (r"'a\nb'.matchesFull('a.b')", ['true']),
      // Without m, ^ and $ are the start and end of the whole value.
      (r"'a\nb'.matchesFull('a')", ['false']),
      (r"'a\nb'.matchesFull('b')", ['false']),
      // The empty string is a value like any other: the regex decides.
      ("''.matchesFull('.*')", ['true']),
      ("''.matchesFull('')", ['true']),
      ("''.matchesFull('a')", ['false']),
      ("'a'.matchesFull('')", ['false']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('flags', () {
    for (final (expression, expected) in const [
      ("'ABC'.matchesFull('abc', 'i')", ['true']),
      ("'ABC'.matchesFull('abc')", ['false']),
      ("'ABC'.matchesFull('abc', '')", ['false']),
      // m: ^ and $ also match at each line's start and end, and they
      // surround the regex, so one whole line is a complete match.
      (r"'first line\nsecond line'.matchesFull('second line', 'm')", ['true']),
      (r"'first line\nsecond line'.matchesFull('second line')", ['false']),
      (r"'first line\nsecond line'.matchesFull('SECOND LINE', 'im')", ['true']),
      (r"'first line\nsecond line'.matchesFull('second', 'm')", ['false']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }

    test('an invalid flag is an error', () async {
      expect(
        () => run("'abc'.matchesFull('abc', 'x')"),
        throwsA(
          isA<PathEngineException>()
              .having((e) => e.message, 'message', contains("'x'")),
        ),
      );
    });
  });

  group('errors', () {
    // String Manipulation: "If there is more than one item, or an item that
    // is not a String, the evaluation of the expression will end and signal
    // an error to the calling environment."
    // A FHIR boolean with no value is not here: it has no value to read, so
    // it is an empty input (test/valueless_primitive_test.dart).
    for (final expression in const [
      "123.matchesFull('1.3')",
      "true.matchesFull('true')",
    ]) {
      test('$expression is an error', () async {
        expect(
          () => run(expression),
          throwsA(
            isA<PathEngineException>()
                .having((e) => e.message, 'message', contains('matchesFull')),
          ),
        );
      });
    }

    test('a FHIR string type is a String', () async {
      expect(await run("Patient.id.matchesFull('p')"), ['true']);
    });

    // xhtml's value is a String: the core definition types it
    // http://hl7.org/fhirpath/System.String (StructureDefinition-xhtml).
    test('Narrative.div is a String', () async {
      expect(await run("Patient.text.div.matchesFull('.*hi.*')"), ['true']);
      expect(await run("Patient.text.div.startsWith('<div')"), ['true']);
    });

    // The same list decides the other string functions and the string
    // forms of + & and <. Each expected value is read off the div text,
    // '<div xmlns="http://www.w3.org/1999/xhtml">hi</div>' (50 characters,
    // 'hi' at 42).
    for (final (expression, expected) in const [
      ('Patient.text.div.length()', ['50']),
      ('Patient.text.div.substring(0, 4)', ['<div']),
      ("Patient.text.div.indexOf('hi')", ['42']),
      ("Patient.text.div.contains('hi')", ['true']),
      ("Patient.text.div.endsWith('</div>')", ['true']),
      ("(Patient.text.div + 'x').endsWith('</div>x')", ['true']),
      ("(Patient.text.div & 'x').endsWith('</div>x')", ['true']),
      // '<' (U+003C) sorts before 'x' (U+0078).
      ("Patient.text.div < 'x'", ['true']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }

    // A pattern that is not valid on its own stays an error: wrapped as
    // ^(?:a)|(b)$ it would compile and match 'xb'.
    for (final expression in const [
      "'xb'.matchesFull('a)|(b')",
      "'a'.matchesFull('(')",
    ]) {
      test('$expression is an error', () async {
        expect(
          () => run(expression),
          throwsA(
            isA<PathEngineException>().having(
              (e) => e.message,
              'message',
              contains('not a valid regular expression'),
            ),
          ),
        );
      });
    }
  });

  group('empty and several items', () {
    test('an empty input gives empty', () async {
      expect(await run("{}.matchesFull('a')"), <String?>[]);
      expect(await run("Patient.gender.matchesFull('a')"), <String?>[]);
    });

    test('an empty input gives empty whatever the flags', () async {
      expect(await run("{}.matchesFull('a', 'x')"), <String?>[]);
    });

    // FHIR R5 fhirpath.html 2.1.9.1.5: getValue() of a primitive with only
    // extensions is empty, so there is no String to match.
    test('a primitive with extensions and no value gives empty', () async {
      expect(
        await run("Patient.name[2].family.matchesFull('.*')"),
        <String?>[],
      );
    });

    test('an empty regex gives empty', () async {
      expect(await run("'a'.matchesFull({})"), <String?>[]);
    });

    test('several items are an error', () async {
      expect(
        () => run("Patient.name.family.where(hasValue()).matchesFull('a')"),
        throwsA(
          isA<PathEngineException>()
              .having((e) => e.message, 'message', contains('matchesFull')),
        ),
      );
    });
  });
}
