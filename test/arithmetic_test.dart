// The arithmetic operators against HL7's Java engine. Every expected
// result in _cases and _errors is what validator_cli's FHIRPathEngine
// (org.hl7.fhir.core 7.0.10, r5 engine, UCUM service loaded, TZ=UTC)
// printed for the same expression on the same two resources, run
// 2026-12-15: the result's type, whether it is a System value (S.) or a
// FHIR element (F.), and its value (a Quantity as value, unit, code,
// system). The groups after them say where and why the expected value is
// not Java's.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

const _observation =
    '''{"resourceType":"Observation","id":"o1","status":"final","code":{"text":"x"},"valueQuantity":{"value":5.50,"unit":"mg","system":"http://unitsofmeasure.org","code":"mg"},"component":[{"code":{"text":"a"},"valueQuantity":{"value":2,"unit":"years"}},{"code":{"text":"b"},"valueQuantity":{"value":3,"unit":"cm","system":"http://unitsofmeasure.org","code":"cm"}},{"code":{"text":"c"},"valueInteger":7},{"code":{"text":"d"},"valueString":"abc"},{"code":{"text":"e"},"valueQuantity":{"value":1.0,"unit":"d","system":"http://unitsofmeasure.org","code":"d"}}]}''';

const _patient =
    '''{"resourceType":"Patient","id":"p1","active":true,"name":[{"family":"Smith","given":["Ann"]}],"birthDate":"1970-03-04","multipleBirthInteger":2}''';

/// (expression, Java's result)
const _cases = <(String, String)>[
  ('1 + 2', '[S.integer:3, ]'),
  ('2147483647 + 1', '[]'),
  ('-2147483647 - 2', '[]'),
  ('2147483647 * 2', '[]'),
  ('46341 * 46341', '[]'),
  ('1.5 + 2', '[S.decimal:3.5, ]'),
  ('0.1 + 0.2', '[S.decimal:0.3, ]'),
  ('1.0 + 1.00', '[S.decimal:2.00, ]'),
  ('2.50 * 2', '[S.decimal:5.00, ]'),
  ('-2.50 * 2', '[S.decimal:-5.00, ]'),
  ('1.0 * 1.00', '[S.decimal:1.000, ]'),
  ('0.0000001 * 1.0', '[S.decimal:1.0E-7, ]'),
  ('0.001 * 0.001', '[S.decimal:0.000001, ]'),
  ('10 / 4', '[S.decimal:2.5, ]'),
  ('10 / 0', '[]'),
  ('5 div 2', '[S.integer:2, ]'),
  ('-5 div 2', '[S.integer:-2, ]'),
  ('-7.5 div 2', '[S.integer:-3, ]'),
  ('5.5 div 0.7', '[S.integer:7, ]'),
  ('5 div 0', '[]'),
  ('-2147483648 div -1', '[]'),
  ('10 mod 3', '[S.integer:1, ]'),
  ('-10 mod 3', '[S.integer:-1, ]'),
  ('10 mod -3', '[S.integer:1, ]'),
  ('5.5 mod 0.7', '[S.decimal:0.6, ]'),
  ('-5.5 mod 0.7', '[S.decimal:-0.6, ]'),
  ('1.0 mod 1', '[S.decimal:0.0, ]'),
  ('5 mod 0', '[]'),
  ('5.0 mod 2', '[S.decimal:1.0, ]'),
  ("'a' + 'b'", '[S.string:ab, ]'),
  ("'a' & 'b'", '[S.string:ab, ]'),
  ("'a' & {}", '[S.string:a, ]'),
  ('{} & {}', '[S.string:, ]'),
  ('{} + 1', '[]'),
  ('-1', '[S.integer:-1, ]'),
  ('-1.5', '[S.decimal:-1.5, ]'),
  ('-0', '[S.integer:0, ]'),
  ('-0.0', '[S.decimal:0.0, ]'),
  ('+1', '[S.integer:1, ]'),
  ('-(1+2)', '[S.integer:-3, ]'),
  ('-{}', '[]'),
  ('(-5.5).abs()', '[S.decimal:5.5, ]'),
  ('-1 is Integer', '[S.boolean:true, ]'),
  ('-1.5 is Decimal', '[S.boolean:true, ]'),
  ('(1 + 1) is Integer', '[S.boolean:true, ]'),
  ('(1 + 1) is System.Integer', '[S.boolean:true, ]'),
  ('(1.5 + 1) is Decimal', '[S.boolean:true, ]'),
  ('(0 - 1) is Integer', '[S.boolean:true, ]'),
  ('(10 / 2) is Decimal', '[S.boolean:true, ]'),
  ('(5 div 2) is Integer', '[S.boolean:true, ]'),
  ('(5 mod 2) is Integer', '[S.boolean:true, ]'),
  ("('a' + 'b') is String", '[S.boolean:true, ]'),
  ("('a' & 'b') is String", '[S.boolean:true, ]'),
  ('(-1).type().namespace', '[F.string:System, ]'),
  ('(1 + 1).type().namespace', '[F.string:System, ]'),
  ("5 'mg'", '[S.Quantity:5 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ("5 ''", '[S.Quantity:5 u=null c=null s=http://unitsofmeasure.org, ]'),
  ("5 'mg' + 2 'mg'", '[S.Quantity:7 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ("5 'mg' - 2 'mg'", '[S.Quantity:3 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  (
    "5 'mg' + 2 'g'",
    '[S.Quantity:2005 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  (
    "3 'm' + 3 'cm'",
    '[S.Quantity:303 u=cm c=cm s=http://unitsofmeasure.org, ]'
  ),
  // Not Java's (validator_cli 7.0.10 keeps the unit): FHIRPath 3.0.0
  // (hl7.org/fhirpath/STU3/en, read 2026-12-19), + (addition), verbatim:
  // "unless the unit of the quantity was '1' too, the addition will return
  // empty as the units are not commensurate", "2 + 2 'cm' // empty".
  ("5 'mg' + 2", '[]'),
  ("2 + 5 'mg'", '[]'),
  ("5 'mg' - 2", '[]'),
  ("5 'mg' * 2", '[S.Quantity:10 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ("2 * 5 'mg'", '[S.Quantity:10 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ("5 'mg' / 2", '[S.Quantity:2.5 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ("5 'mg' / 0", '[]'),
  (
    "5 'mg' * 2 'mg'",
    '[S.Quantity:0.00001 u=g2 c=g2 s=http://unitsofmeasure.org, ]'
  ),
  ("5 'mg' + 2 's'", '[]'),
  ('4 days + 1 day', '[S.Quantity:5 u=days c=d s=http://unitsofmeasure.org, ]'),
  // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19), + (addition),
  // verbatim: "When the operands come from different time-valued unit
  // systems, the result is expressed in calendar units."
  (
    "4 days + 1 'd'",
    '[S.Quantity:5 u=days c=d s=http://unitsofmeasure.org, ]',
  ),
  // Not Java's (validator_cli 7.0.10 adds them as months): FHIRPath 3.0.0
  // + (addition) makes "1 year + 12 months // empty"; Grey 2026-12-18.
  ('1 year + 6 months', '[]'),
  ("1 'a' + 1 year", '[]'),
  ('2 years * 3', '[S.Quantity:6 u=years c=null s=null, ]'),
  ("5 '%' + 1", '[S.Quantity:105 u=% c=% s=http://unitsofmeasure.org, ]'),
  ("1 'wk' + 1 'd'", '[S.Quantity:8 u=d c=d s=http://unitsofmeasure.org, ]'),
  ("-(5 'mg')", '[S.Quantity:-5 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ("-5 'mg'", '[S.Quantity:-5 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  // A written 0 - 5 'mg' is subtraction, not a sign: see "5 'mg' - 2".
  ("0 - 5 'mg'", '[]'),
  (
    "value + 1 'mg'",
    '[S.Quantity:6.50 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  ('value * 2', '[S.Quantity:11.0 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ('-value', '[S.Quantity:-5.50 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  (
    'value - value',
    '[S.Quantity:0.00 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  ('value / 2', '[S.Quantity:2.75 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  ('value / value', '[S.Quantity:1.00 u=1 c=1 s=http://unitsofmeasure.org, ]'),
  ('-value.value', '[S.decimal:-5.50, ]'),
  ('value.value + 1', '[S.decimal:6.50, ]'),
  ('value.value * 2', '[S.decimal:11.00, ]'),
  ('component[0].value + 1 year', '[S.Quantity:3 u=years c=null s=null, ]'),
  ("component[0].value + 1 'a'", '[]'),
  (
    "component[1].value + 1 'm'",
    '[S.Quantity:103 u=cm c=cm s=http://unitsofmeasure.org, ]'
  ),
  ('component[2].value + 1', '[S.integer:8, ]'),
  ('component[2].value - 10', '[S.integer:-3, ]'),
  ('component[2].value mod 4', '[S.integer:3, ]'),
  ('component[2].value div 2', '[S.integer:3, ]'),
  ("component[3].value + 'd'", '[S.string:abcd, ]'),
  ("component[3].value & 'd'", '[S.string:abcd, ]'),
  // component[4] and its neighbour are FHIR Quantities with UCUM codes h
  // and d, so they read as hours and days, as the literals `24 hours` and
  // `1.0 day` do (hl7.org/fhir/R4B/fhirpath.html 2.9.1.3 and R5 2.1.9.1.3, read 2026-12-24, "Use of FHIR Quantity"; HL7 Java keeps the UCUM
  // unit).
  (
    "component[4].value + 1 'h'",
    '[S.Quantity:25 u=hours c=h s=http://unitsofmeasure.org, ]'
  ),
  (
    'component[4].value * 2',
    '[S.Quantity:2.0 u=days c=d s=http://unitsofmeasure.org, ]'
  ),
  ('@T10:00 + 30 minutes', '[S.time:10:30:00, ]'),
  ('@T10:00:00 - 1 hour', '[S.time:09:00:00, ]'),
  ('birthDate + 1 year', '[S.date:1971-03-04, ]'),
  ('multipleBirth + 1', '[S.integer:3, ]'),
  ('multipleBirth * 2.5', '[S.decimal:5.0, ]'),
  ('1.5 - 1.5', '[S.decimal:0.0, ]'),
  ('1.50 - 0.5', '[S.decimal:1.00, ]'),
  ('100000000000000000000.0 + 1', '[S.decimal:100000000000000000001.0, ]'),
  ('@T23:30 + 1 hour', '[S.time:00:30:00, ]'),
  ('@T00:10 - 20 minutes', '[S.time:23:50:00, ]'),
  ('@T10:00:00.500 + 1 second', '[S.time:10:00:01.500, ]'),
  ('@T10:00 + 1.5 seconds', '[S.time:10:00:01.500, ]'),
  ("@T10:00:00 + 1.5 's'", '[S.time:10:00:01.500, ]'),
  ('@T10:00 + 90061 seconds', '[S.time:11:01:01, ]'),
  ('@T10 + 1 hour', '[S.time:11:00:00, ]'),
  ("@T10:00:00 + 2 'ms'", '[S.time:10:00:00.002, ]'),
  ("@T10:00:00.123 + 2 'ms'", '[S.time:10:00:00.125, ]'),
  ("@T10:00:00 + 1 'h'", '[S.time:11:00:00, ]'),
  ('@T10:00:00 - 0.5 seconds', '[S.time:09:59:59.500, ]'),
  ('@T10:00:00 + 3000000000 seconds', '[]'),
  ('(@T10:00 + 30 minutes) is Time', '[S.boolean:true, ]'),
  ("@T10:00 + 30 'min'", '[S.time:10:30:00, ]'),
  ('1.2 / 1.8 = 0.66666667', '[S.boolean:false, ]'),
  (
    "1 'm' / 3 's'",
    '[S.Quantity:0.3 u=m.s-1 c=m.s-1 s=http://unitsofmeasure.org, ]'
  ),
  ("10 'mg' / 4", '[S.Quantity:2.5 u=mg c=mg s=http://unitsofmeasure.org, ]'),
  (
    "2.5 'mg' * 2.5",
    '[S.Quantity:6.25 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  ('2.5 * 2.5', '[S.decimal:6.25, ]'),
  (
    "1.1 'mg' * 1.1",
    '[S.Quantity:1.21 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  (
    "0.333 'mg' * 3",
    '[S.Quantity:0.999 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  (
    "2.5 'mg' * 2.5 'mg'",
    '[S.Quantity:0.00000625 u=g2 c=g2 s=http://unitsofmeasure.org, ]'
  ),
  (
    "2.5 'mg' * 2.5 '1'",
    '[S.Quantity:6.25 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  (
    "1.25 'mg' * 1.25",
    '[S.Quantity:1.5625 u=mg c=mg s=http://unitsofmeasure.org, ]'
  ),
  (r"1 'a\'b'", "[S.Quantity:1 u=a'b c=a'b s=http://unitsofmeasure.org, ]"),
  ('-2147483648 - 1', '[S.decimal:-2147483649, ]'),
  ('2147483647 + 0', '[S.integer:2147483647, ]'),
  ('-5 mod 3', '[S.integer:-2, ]'),
  ('-5.5 div 0.7', '[S.integer:-7, ]'),
  ('1.0 mod 1.0', '[S.decimal:0.0, ]'),
  ('0.5 mod 0.75', '[S.decimal:0.5, ]'),
  ('100 div 0.5', '[S.integer:200, ]'),
  ('1 + 1.0', '[S.decimal:2.0, ]'),
  ('1.00 * 1.0', '[S.decimal:1.000, ]'),
  ('7 * 0.1', '[S.decimal:0.7, ]'),
  ('0.1 * 3', '[S.decimal:0.3, ]'),
  (
    "3 'cm' * 2 'cm'",
    '[S.Quantity:0.0006 u=m2 c=m2 s=http://unitsofmeasure.org, ]'
  ),
  ("1 'kg' + 1 'g'", '[S.Quantity:1001 u=g c=g s=http://unitsofmeasure.org, ]'),
  ("1 'g' + 1 'kg'", '[S.Quantity:1001 u=g c=g s=http://unitsofmeasure.org, ]'),
  ("1 year + 1 'a'", '[]'),
  // Not Java's (validator_cli 7.0.10 adds them as months): FHIRPath 3.0.0
  // + (addition) makes "1 year + 12 months // empty"; Grey 2026-12-18.
  ('2 months + 1 year', '[]'),
  ("1 'mo' + 1 month", '[]'),
  ("5 '1' + 1", '[S.Quantity:6 u=1 c=1 s=http://unitsofmeasure.org, ]'),
  // Not Java's (validator_cli 7.0.10 keeps the unit): FHIRPath 3.0.0
  // (hl7.org/fhirpath/STU3/en, read 2026-12-19), + (addition), verbatim:
  // "unless the unit of the quantity was '1' too, the addition will return
  // empty as the units are not commensurate", "2 + 2 'cm' // empty".
  ("5 '1' + 1 'mg'", '[]'),
  ("1 '%' + 1 '%'", '[S.Quantity:2 u=% c=% s=http://unitsofmeasure.org, ]'),
  ('@T10:00:00.500 + 0.5 seconds', '[S.time:10:00:01.000, ]'),
  ('@T00:00:00 - 1 second', '[S.time:23:59:59, ]'),
  ('@T23:59:59 + 1 second', '[S.time:00:00:00, ]'),
  ('@T10:00 - 1.5 seconds', '[S.time:09:59:58.500, ]'),
];

/// Expressions Java refuses with an error.
const _errors = <String>[
  "'a' + 1",
  "1 + 'a'",
  "-'a'",
  "+'a'",
  "@2020-01-01 + 1 'mg'",
  '1e3 + 1',
  '@T10:00:00 + 1 day',
  "@T10:00:00 + 1 'mg'",
  '@T10:00:00 + 1 year',
  "@2020-01-01 + 1 'a'",
];

String _show(FhirBase x) {
  final sys = (x is Element && (x.disallowExtensions ?? false)) ? 'S.' : 'F.';
  if (x is Quantity) {
    String v(FhirBase? p) => p == null ? 'null' : '${p.primitiveValue}';
    return '${sys}Quantity:${v(x.value)} u=${v(x.unit)} '
        'c=${v(x.code)} s=${v(x.system)}';
  }
  return '$sys${x.fhirType}:${x.primitiveValue}';
}

void main() {
  late FHIRPathEngine engine;
  late Resource observation;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    observation = Resource.fromJsonString(_observation);
    patient = Resource.fromJsonString(_patient);
  });

  Future<String> run(String expression) async {
    final base =
        expression.contains('value') || expression.contains('component')
            ? observation
            : patient;
    final result = await engine.evaluate(base, engine.parse(expression));
    return '[${result.map((x) => '${_show(x as FhirBase)}, ').join()}]';
  }

  group('as HL7 Java computes it, except FHIR time-coded Quantities', () {
    for (final (expression, expected) in _cases) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('refused as HL7 Java refuses it', () {
    for (final expression in _errors) {
      test(expression, () async {
        await expectLater(
          run(expression),
          throwsA(isA<PathEngineException>()),
        );
      });
    }
  });

  group('division is exact to 34 significant digits', () {
    // Not Java's. FHIRPath N1 4.1.4 (hl7.org/fhirpath/N1, read
    // 2026-12-15), verbatim: "The Decimal type represents real values in
    // the range (-10^28+1)/10^8 to (10^28-1)/10^8 with a step size of
    // 10-8 ... must provide at least the range and precision defined
    // here." HL7's Java engine divides in UCUM's Decimal, keeping the
    // operands' significant figures: 0.3 for 1 / 3, 0.67 for 1.2 / 1.8,
    // 0.000000003 for 0.00000001 / 3 and 2 'mg' for 5 'mg' / 3. Here it is
    // java.math.BigDecimal.divide with MathContext.DECIMAL128, written
    // without an exponent; the expected values below are what
    // BigDecimal.divide(DECIMAL128).toPlainString() gives (JDK 17).
    for (final (expression, expected) in const [
      ('1 / 3', '[S.decimal:0.3333333333333333333333333333333333, ]'),
      ('1.2 / 1.8', '[S.decimal:0.6666666666666666666666666666666667, ]'),
      ('(1.2 / 1.8).round(2) = 0.67', '[S.boolean:true, ]'),
      ('(1.2 / 1.8).round(8) = 0.66666667', '[S.boolean:true, ]'),
      ('10 / 4', '[S.decimal:2.5, ]'),
      ('0 / 5', '[S.decimal:0, ]'),
      ('0.0 / 3', '[S.decimal:0.0, ]'),
      (
        '100000000000.00000001 / 1',
        '[S.decimal:100000000000.00000001, ]',
      ),
      (
        '123456789012.12345678 / 2',
        '[S.decimal:61728394506.06172839, ]',
      ),
      (
        '0.00000001 / 3',
        '[S.decimal:0.000000003333333333333333333333333333333333, ]',
      ),
      ('-7.5 / 2', '[S.decimal:-3.75, ]'),
      (
        "5 'mg' / 3",
        '[S.Quantity:1.666666666666666666666666666666667 u=mg c=mg '
            's=http://unitsofmeasure.org, ]',
      ),
      (
        "5.0 'mg' / 2",
        '[S.Quantity:2.5 u=mg c=mg s=http://unitsofmeasure.org, ]',
      ),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('a quantity literal is a System.Quantity', () {
    // The 2026-12-15 run above had no FHIR definitions loaded, so Java fell
    // back to System.Quantity for bare `Quantity`. With R4B loaded
    // (validator_cli 7.0.10 `fhirpath` command, -version 4.3, run
    // 2026-12-20) Java gives false for the first two and true for the last
    // two. FHIRPath 3.0.0 (hl7.org/fhirpath/STU3) Models: the context model
    // is searched first, so bare `Quantity` is FHIR.Quantity; and a literal
    // has a System type (Literals).
    for (final (expression, expected) in const [
      ("5 'mg' is Quantity", '[S.boolean:false, ]'),
      ("5 'mg' + 2 'mg' is Quantity", '[S.boolean:false, ]'),
      ("5 'mg' is System.Quantity", '[S.boolean:true, ]'),
      ("(5 'mg' + 2 'mg') is System.Quantity", '[S.boolean:true, ]'),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('a time stays within the day', () {
    // Not Java's. TimeType.add (core 7.0.10) borrows one too many on a
    // negative exact multiple: Java gives 23:58:60, 08:60:00 and 24:00:00
    // below. FHIRPath N1 4.1.6 (hl7.org/fhirpath/N1, read 2026-12-15),
    // verbatim: "The Time type represents time-of-day ... values in the
    // range @T00:00:00.000 to @T23:59:59.999".
    for (final (expression, expected) in const [
      ('@T00:00:00 - 60 seconds', '[S.time:23:59:00, ]'),
      ('@T10:00:00 - 3600 seconds', '[S.time:09:00:00, ]'),
      ('@T10:00 - 60 minutes', '[S.time:09:00:00, ]'),
      ('@T10:30 - 90 minutes', '[S.time:09:00:00, ]'),
      ("@T10:00 - 60 'min'", '[S.time:09:00:00, ]'),
      ('@T00:00 - 24 hours', '[S.time:00:00:00, ]'),
      ('@T00:00 - 48 hours', '[S.time:00:00:00, ]'),
      ('@T00:00 - 1 minute', '[S.time:23:59:00, ]'),
      ('@T01:00 - 61 minutes', '[S.time:23:59:00, ]'),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });

  group('no maths on UCUM special units', () {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, Math, read 2026-12-17),
    // verbatim: "UCUM does not support math operations with "special"
    // units on non-ratio scales in UCUM (e.g. Fahrenheit (degF) or Celsius
    // (Cel)) where a function is required to transform the value.
    // Attempting to operate on quantities with invalid or "special" units
    // will result in empty ({ })." No exception for the same unit or a
    // plain number. Not Java's for the same unit: validator_cli 7.0.10
    // gives 2 'Cel' for 1 'Cel' + 1 'Cel', 4 'Cel' for 2 'Cel' * 2, and
    // throws for 2 'Cel' * 2 'm'. It agrees on the mixed sums ([]).
    for (final expression in const [
      "1 'Cel' + 1 'K'",
      "1 'K' + 1 'Cel'",
      "1 '[degF]' + 1 'Cel'",
      "1 'Cel' - 1 'K'",
      "1 'mCel' + 1 'K'",
      "1 'Cel' + 1 'Cel'",
      "37 'Cel' - 1 'Cel'",
      "4 '[degF]' + 1 '[degF]'",
      "2 '[pH]' + 1 '[pH]'",
      "10 'B' - 1 'B'",
      "2 'Cel' * 2",
      "2 * 2 'Cel'",
      "2 'Cel' * 2 'm'",
      "2 'Cel' * 2 'Cel'",
      "4 'Cel' / 2",
      "4 'Cel' / 2 'Cel'",
      "4 'm' / 2 'Cel'",
      "1 'Cel/h' + 1 'Cel/h'",
    ]) {
      test(expression, () async {
        expect(await run(expression), '[]');
      });
    }
    // Invalid units: the same sentence, and Addition repeats it,
    // "Attempting to operate on quantities with invalid units will result
    // in empty ({ })." Java gives 4 'foo' for the first three and throws
    // for the fourth.
    for (final expression in const [
      "2 'foo' + 2 'foo'",
      "2 'foo' * 2",
      "4 'foo' / 2",
      "2 'foo' * 2 'foo'",
      "2 'foo' - 1 'foo'",
    ]) {
      test(expression, () async {
        expect(await run(expression), '[]');
      });
    }
    // A sign is not maths: 3.0.0, Unary operators, "The - operator will
    // negate the numeric value. If the value is a Quantity, the unit
    // remains unchanged." A written 0 - x is maths (above).
    for (final (expression, expected) in const [
      (
        "-40 'Cel'",
        '[S.Quantity:-40 u=Cel c=Cel s=http://unitsofmeasure.org, ]',
      ),
      (
        "-40 '[degF]'",
        '[S.Quantity:-40 u=[degF] c=[degF] s=http://unitsofmeasure.org, ]',
      ),
      (
        "+37 'Cel'",
        '[S.Quantity:37 u=Cel c=Cel s=http://unitsofmeasure.org, ]',
      ),
      ("-40 'Cel' < 0 'Cel'", '[S.boolean:true, ]'),
      ("0 - 40 'Cel'", '[]'),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
    // The rule covers UCUM quantities: a FHIR Quantity maps to a
    // System.Quantity "only ... if the FHIR Quantity has a UCUM code - i.e.
    // a system of http://unitsofmeasure.org, and a code is present" (FHIR
    // R5 fhirpath.html, read 2026-12-17). A code with no system is not
    // refused as a special unit.
    test('a special-unit code with no system is not refused', () async {
      final obs = Resource.fromJson(const {
        'resourceType': 'Observation',
        'status': 'final',
        'code': {'text': 'x'},
        'valueQuantity': {'value': 37, 'unit': 'Cel', 'code': 'Cel'},
      });
      final r =
          await engine.evaluate(obs, engine.parse('Observation.value * 2'));
      expect(r, hasLength(1));
    });
    // Comparison is not maths: 3.0.0's own example, "23 'Cel' = 73.4
    // '[degF]' // true".
    test("23 'Cel' = 73.4 '[degF]'", () async {
      expect(await run("23 'Cel' = 73.4 '[degF]'"), '[S.boolean:true, ]');
    });
  });

  group('quoted strings and names read their escapes', () {
    // FHIRPath N1 4.1.2 (hl7.org/fhirpath/N1, read 2026-12-15): the
    // listed escapes, and a backslash before anything else is dropped
    // ('\p' is 'p', '\u005' is 'u005'). Java throws for those two; it
    // agrees on the rest, including the delimited identifiers.
    for (final (expression, expected) in const [
      (r"'a\'b'", "[S.string:a'b, ]"),
      (r"'a\\b'", r'[S.string:a\b, ]'),
      (r"'a\u0041b'", '[S.string:aAb, ]'),
      (r"'a\qb'", '[S.string:aqb, ]'),
      (r"'\u005'", '[S.string:u005, ]'),
      ('Patient.`name`.family', '[F.string:Smith, ]'),
      ('`Patient`.name.family', '[F.string:Smith, ]'),
      ('name.`given`', '[F.string:Ann, ]'),
      (r'Patient.`\u006eame`.family', '[F.string:Smith, ]'),
    ]) {
      test(expression, () async {
        expect(await run(expression), expected);
      });
    }
  });
}
