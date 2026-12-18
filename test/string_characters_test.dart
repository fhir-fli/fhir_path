// FHIRPath strings are sequences of Unicode scalar values, and the string
// functions count those, not UTF-16 code units. FHIRPath 3.0.0
// (hl7.org/fhirpath/STU3/en, String and Unicode and String Operations, read
// 2026-12-17), verbatim: "After processing escapes, a FHIRPath string is
// defined as a sequence of Unicode scalar values, which are referred to
// elsewhere in this specification as characters" and "String functions
// such as length(), indexOf(), substring(), and toChars() operate on
// characters (Unicode scalar values), not on visual characters (grapheme
// clusters)." Every expected value below is one of that page's examples,
// or follows from them as noted. Not Java's: validator_cli 7.0.10 counts
// UTF-16 code units ('\uD83D\uDE00'.length() is 2 there).

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJson(const {'resourceType': 'Patient', 'id': 'p'});
  });

  Future<List<String?>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) (x as FhirBase).primitiveValue];
  }

  group("the specification's examples", () {
    for (final (expression, expected) in const [
      // length()
      ("'abc'.length()", ['3']),
      ("''.length()", ['0']),
      (r"'\u0065\u0301'.length()", ['2']),
      (r"'\uD83D\uDD25'.length()", ['1']),
      ("'🔥'.length()", ['1']),
      (r"'\u00E9'.length()", ['1']),
      // indexOf()
      ("'abcdefg'.indexOf('bc')", ['1']),
      ("'abcdefg'.indexOf('x')", ['-1']),
      ("'abcdefg'.indexOf('abcdefg')", ['0']),
      ("'a🔥b'.indexOf('🔥')", ['1']),
      ("'a🔥b'.indexOf('b')", ['2']),
      (r"'a\uD83D\uDD25b'.indexOf('b')", ['2']),
      // replace() with an empty pattern
      ("'abc'.replace('', 'x')", ['xaxbxcx']),
      (r"'a\uD83D\uDD25c'.replace('', 'x')", ['xax🔥xcx']),
      ("'a🔥c'.replace('', 'x')", ['xax🔥xcx']),
      // toChars()
      ("'abc'.toChars()", ['a', 'b', 'c']),
      (r"'\u0065\u0301'.toChars()", ['e', '́']),
      (r"'a\uD83D\uDD25b'.toChars()", ['a', '🔥', 'b']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('substring() counts characters', () {
    // 3.0.0, substring(): "Both start and length are measured in
    // characters (Unicode scalar values). If start lies outside, or equal
    // to, the length of the string, the function returns empty."
    for (final (expression, expected) in const [
      ("'a🔥b'.substring(1)", ['🔥b']),
      ("'a🔥b'.substring(1, 1)", ['🔥']),
      ("'a🔥b'.substring(2)", ['b']),
      ("'a🔥b'.substring(2, 5)", ['b']),
      ("'a🔥b'.substring(3)", <String>[]),
      ("'🔥🔥🔥'.substring(1, 1)", ['🔥']),
      // The page's own substring() examples.
      ("'abcdefg'.substring(3)", ['defg']),
      ("'abcdefg'.substring(1, 2)", ['bc']),
      ("'abcdefg'.substring(6, 2)", ['g']),
      ("'abcdefg'.substring(7, 1)", <String>[]),
      ("'abcdefg'.substring(-1, 1)", <String>[]),
      ("'abcdefg'.substring(3, 0)", ['']),
      ("'abcdefg'.substring(3, -1)", ['']),
      ("'abcdefg'.substring(-1, -1)", <String>[]),
      ("''.substring(0)", <String>[]),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('ordering, regular expressions, split and encode use characters', () {
    for (final (expression, expected) in const [
      // Comparison: "String ordering is strictly lexical and is based on the
      // Unicode value of the individual characters." U+1F525 > U+FFFF.
      (r"'🔥' < '\uFFFF'", ['false']),
      (r"'🔥' > '\uFFFF'", ['true']),
      ("'a' < 'b'", ['true']),
      (r"('🔥' | '\uFFFF' | 'a').sort()", ['a', '\uFFFF', '🔥']),
      // matches(): regular expressions "allow Unicode characters".
      (r"'🔥ab'.matches('^.ab$')", ['true']),
      ("'🔥ab'.replaceMatches('.', 'x')", ['xxx']),
      // split(''): between characters.
      ("'a🔥b'.split('')", ['a', '🔥', 'b']),
      // encode(): the page's examples, then UTF-8 bytes ('is UTF-8
      // encoded'), hex 'in lowercase', ascii 'replaced with ?'.
      ("'test'.encode('base64')", ['dGVzdA==']),
      ("'test'.encode('hex')", ['74657374']),
      ("'é'.encode('hex')", ['c3a9']),
      ("'🔥'.encode('hex')", ['f09f94a5']),
      ("'🔥'.encode('base64')", ['8J+UpQ==']),
      ("'aé🔥'.encode('ascii')", ['a??']),
      ("'c3a9'.decode('hex')", ['é']),
      ("'8J+UpQ=='.decode('base64')", ['🔥']),
      // decode(): "If the content being decoded is not a valid UTF-8 value,
      // the result will be empty." ff and a lone c3 are not UTF-8; bad hex
      // or base64 input is not content at all.
      ("'ff'.decode('hex')", <String>[]),
      ("'c3'.decode('hex')", <String>[]),
      ("'abc'.decode('hex')", <String>[]),
      ("'zz'.decode('hex')", <String>[]),
      ("'/w=='.decode('base64')", <String>[]),
      ("'_w=='.decode('urlbase64')", <String>[]),
      // Patterns written with Java/PCRE identity escapes or stray brackets
      // (FHIR's sliceName pattern uses \@, eld-19 \', eld-20 a lone ])
      // still treat an emoji as one character, and keep their meaning.
      (r"'🔥'.matches('^.\\@?$')", ['true']),
      (r"'🔥'.matches('^\\-?.$')", ['true']),
      (r"'sl@ce'.matches('^sl\\@ce$')", ['true']),
      (r"'a]b'.matches('^a]b$')", ['true']),
      (r"'a-b.c'.matches('^[\\d\\w-.]+$')", ['true']),
      (r"'a b'.matches('^[\\d\\w-.]+$')", ['false']),
      (r"'2020'.matches('^[0-9]{4}$')", ['true']),
      (r"'{a}'.matches('^{a}$')", ['true']),
      // Unicode-mode escapes keep their braces.
      (r"'é'.matches('^\\p{L}$')", ['true']),
      (r"'p{L}'.matches('^\\p{L}$')", ['false']),
      (r"'José'.replaceMatches('\\p{L}', 'x')", ['xxxx']),
      (r"'1'.matches('^\\P{L}$')", ['true']),
      (r"'🔥'.matches('^\\u{1F525}$')", ['true']),
      (r"'a-é'.matches('^[\\p{L}-]+$')", ['true']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });
}
