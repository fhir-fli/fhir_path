// lowBoundary() and highBoundary() on decimals.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read 2026-12-21),
// lowBoundary/highBoundary examples, verbatim: "1.587.lowBoundary(0) // 1",
// "(-1.587).lowBoundary(0) // -2", "1.587.highBoundary(0) // 2". The
// boundary carries and borrows across digits. Values written with an
// exponent keep their mantissa's precision: FHIR R4B
// https://hl7.org/fhir/R4B/datatypes.html (decimal notes, read 2026-12-21),
// verbatim: "Implementations SHALL handle decimal values in ways that
// preserve and respect the precision of the value as represented", as HL7
// Java core 7.0.10 Utilities.boundaryForDecimal does. Expected values are
// HL7 tests-fhir-r4b.xml LowBoundary, HighBoundary and testLargeExponents.

// The string helpers are not exported; they are tested directly for values
// written with an exponent, which FHIRPath literals cannot express.
import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_path/src/utils/path_string_extensions.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  final patient = Resource.fromJson(const {'resourceType': 'Patient'});

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  group('carry and borrow', () {
    for (final (expression, expected) in const [
      ('(-9.96).lowBoundary(1)', '-10.0'),
      ('(-99.96).lowBoundary(1)', '-100.0'),
      ('(-9).lowBoundary(0)', '-10'),
      ('10.lowBoundary(0)', '9'),
      ('100.lowBoundary(2)', '99.50'),
      ('9.95.highBoundary(1)', '10.0'),
      ('0.996.highBoundary(1)', '1.0'),
      ('99.96.highBoundary(1)', '100.0'),
      ('9.highBoundary(0)', '10'),
      // The spec's own examples still hold.
      ('1.587.lowBoundary()', '1.58650000'),
      ('1.587.lowBoundary(2)', '1.58'),
      ('1.587.lowBoundary(0)', '1'),
      ('(-1.587).lowBoundary(2)', '-1.59'),
      ('(-1.587).lowBoundary(0)', '-2'),
      ('1.587.highBoundary(2)', '1.59'),
      ('1.587.highBoundary(0)', '2'),
      ('(-1.587).highBoundary(0)', '-1'),
      ('(-1.587).highBoundary(6)', '-1.586500'),
    ]) {
      test('$expression is $expected', () async {
        expect(await run(expression), [expected]);
      });
    }
  });

  group('precision out of range gives empty', () {
    for (final expression in const [
      '1.5.lowBoundary(999999999)',
      '1.5.highBoundary(-1)',
      "1.5 'kg'.lowBoundary(999999999)",
      "1.5 'kg'.highBoundary(-1)",
      "1.5 'kg'.lowBoundary(17)",
    ]) {
      test(expression, () async {
        expect(await run(expression), isEmpty);
      });
    }
    test("1.5 'kg'.lowBoundary(1) still works", () async {
      expect(await run("1.5 'kg'.lowBoundary(1).value"), ['1.4']);
    });
  });

  group('values written with an exponent', () {
    for (final (value, precision, low, high) in const [
      ('9.5e2', 0, '945', '955'),
      ('9.5e2', 8, '945.00000000', '955.00000000'),
      ('1.5e-3', 8, '0.00145000', '0.00155000'),
      ('-9.5e2', 0, '-955', '-945'),
      ('1.5E2', 1, '145.0', '155.0'),
      ('1.5E+2', 1, '145.0', '155.0'),
    ]) {
      test('$value to $precision places is $low to $high', () {
        expect(
          PathStringExtensions(value).lowBoundaryForDecimal(precision),
          low,
        );
        expect(
          PathStringExtensions(value).highBoundaryForDecimal(precision),
          high,
        );
      });
    }
  });
}
