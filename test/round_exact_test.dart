// round(), abs() and truncate() on exact decimals, Quantities and values
// too large to write out.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read 2026-12-22,
// confirmed by two separate reads of the released page), round(), verbatim:
// "a decimal value greater than or equal to 0.5 and less than 1.0 will round
// to 1, and a decimal value less than or equal to -0.5 and greater than -1.0
// will round to -1"; "If specified, the number of digits of precision must
// be >= 0 or the evaluation will end and signal an error to the calling
// environment"; "Accepts input types of Decimal, or Quantity." and "When
// used with a Quantity, the result is a Quantity with the same units." The
// spec sets no upper limit on the precision; a precision of 1000 or more, or
// a value too large to write out, gives empty, as HL7 Java 7.0.10 funcRound
// does (MAX_DECIMAL_SIZE, isNormalSizeDecimal). Grey, 2026-12-22.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

import 'hl7_fhirpath_tests/suite.dart' show loadInput;

void main() {
  late FHIRPathEngine engine;
  final patient = Resource.fromJson(const {'resourceType': 'Patient'});

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String expression, [Resource? on]) async {
    final result =
        await engine.evaluate(on ?? patient, engine.parse(expression));
    return [
      for (final x in result)
        if (x.fhirType == 'Quantity')
          '${x.getChildByName('value')?.primitiveValue} '
              '${x.getChildByName('unit')?.primitiveValue}'
        else
          x.primitiveValue ?? x.fhirType,
    ];
  }

  group('round', () {
    for (final (expression, expected) in const [
      // The spec's own examples.
      ('1.round()', ['1']),
      ('3.14159.round(3)', ['3.142']),
      // Halves round away from zero.
      ('(-0.5).round()', ['-1']),
      ('(-1.5).round()', ['-2']),
      ('2.5.round()', ['3']),
      ('(-2.25).round(1)', ['-2.3']),
      // Exact, not through a double (1.005 is 1.00499... as a double).
      ('1.005.round(2)', ['1.01']),
      ('12345678901234567890.5.round()', ['12345678901234567891']),
      // Any precision from 0 up (a double allows 20 places).
      ('1.5.round(21)', ['1.500000000000000000000']),
      ('1.5.round(30)', ['1.500000000000000000000000000000']),
      ('1.5.round(1000)', <String>[]),
      ('1.5.round(2000000000)', <String>[]),
      // Small values round to zero at the kept places.
      ('0.04.round(1)', ['0.0']),
      ('0.0049.round(2)', ['0.00']),
      ('0.05.round(1)', ['0.1']),
      // Quantities keep their unit.
      ("(1.25 'kg').round(1)", ['1.3 kg']),
      ('(2.5 days).round()', ['3 days']),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }

    test('a negative precision is an error', () async {
      await expectLater(
        run('1.5.round(-1)'),
        throwsA(
          isA<PathEngineException>().having(
            (e) => e.message,
            'message',
            contains('must be >= 0'),
          ),
        ),
      );
    });
  });

  group('abs and truncate', () {
    for (final (expression, expected) in const [
      ('(-1.50).abs()', ['1.50']),
      ('(-5).abs()', ['5']),
      ("(-1.5 'kg').abs()", ['1.5 kg']),
      ('2.7.truncate()', ['2']),
      ('(-2.7).truncate()', ['-2']),
      // Outside the Integer range (FHIRPath 3.0.0 saved text line 608:
      // -2^31 to 2^31-1): empty.
      ('2147483647.5.truncate()', ['2147483647']),
      ('2147483648.5.truncate()', <String>[]),
      ('(-2147483649.5).truncate()', <String>[]),
      ('2147483648.5.floor()', <String>[]),
      ('2147483646.5.ceiling()', ['2147483647']),
      ('2147483647.5.ceiling()', <String>[]),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  // HL7 parameters-example-large-exponents: 1e999999999 kg, 1e-999999999
  // kg, 1e999999999, 1e-999999999.
  group('values too large to write out', () {
    late Resource large;
    setUpAll(() {
      large = loadInput('parameters-example-large-exponents.xml') as Resource;
    });
    for (final (expression, expected) in const [
      // HL7 testLargeExponentDecRound.
      ('Parameters.parameter[2].value.round(2)', <String>[]),
      ('Parameters.parameter[2].value.round()', <String>[]),
      ('Parameters.parameter[2].value.truncate()', <String>[]),
      // abs() is exact: the absolute value of 1e999999999 is itself, and
      // of 1e-999999999 kg is not 0 (a double gave Infinity and 0.0).
      ('Parameters.parameter[2].value.abs()', ['1e999999999']),
      ('Parameters.parameter[1].value.abs()', ['1e-999999999 kg']),
      // A tiny value rounds to zero, which needs no digits written out.
      ('Parameters.parameter[3].value.round()', ['0']),
      ('Parameters.parameter[3].value.round(3)', ['0.000']),
      ('Parameters.parameter[1].value.round()', ['0 kg']),
    ]) {
      test(
        expression,
        () async {
          expect(await run(expression, large), expected);
        },
        timeout: const Timeout(Duration(seconds: 20)),
      );
    }
  });
}
