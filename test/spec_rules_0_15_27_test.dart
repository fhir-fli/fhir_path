// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19) rules for
// fhir_path 0.15.27: string functions on a non-String, lastIndexOf(),
// single-value arguments, quantity equivalence, a number added to a
// quantity, toQuantity(unit), time-valued addition across unit systems, and
// Date boundaries. Each rule is quoted where it is tested.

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

  Future<List<FhirBase>> run(String expression) async => [
        for (final x
            in await engine.evaluate(patient, engine.parse(expression)))
          x as FhirBase,
      ];

  /// The one result as text: a primitive's value, a Quantity as
  /// `value unit|code`, or null for empty.
  Future<String?> one(String expression) async {
    final result = await run(expression);
    if (result.isEmpty) return null;
    final x = result.single;
    if (x.fhirType == 'Quantity') {
      String? part(String name) => x.getChildByName(name)?.primitiveValue;
      return '${part('value')} ${part('unit')}|${part('code')}';
    }
    return x.primitiveValue;
  }

  void isError(String expression) => test('$expression is an error', () {
        expect(() => run(expression), throwsA(isA<PathEngineException>()));
      });

  void gives(String expression, String? expected) =>
      test('$expression is ${expected ?? 'empty'}', () async {
        expect(await one(expression), expected);
      });

  // String Manipulation: "If there is more than one item, or an item that
  // is not a String, the evaluation of the expression will end and signal
  // an error to the calling environment."
  group('a string function on a non-String is an error', () {
    isError('1.upper()');
    isError('true.length()');
    isError("@2014.startsWith('2')");
    isError('1.substring(0)');
    // Additional String Functions say only "takes a singleton string";
    // Firely, fhirpath.js and fhirpathpy raise an error (run 2026-12-19).
    isError('1.trim()');
    isError("1.split(',')");
    isError("1.encode('hex')");
    isError("1.decode('hex')");
    isError("1.escape('html')");
    isError("1.unescape('html')");
    isError("35.matches('3')");
    isError("1.lastIndexOf('1')");
    gives("'abc'.upper()", 'ABC');
    gives("Patient.id.startsWith('p')", 'true');
  });

  // lastIndexOf(substring : String) : Integer: "Returns the 0-based index of
  // the last position substring is found in the input string, or -1 if it
  // is not found. ... If substring is an empty string (''), the function
  // returns the length of the string. If the input or substring is empty
  // ({ }), the result is empty ({ })." Examples: 'abcdefg'.lastIndexOf('bc')
  // // 1, 'abcdefg'.lastIndexOf('x') // -1.
  group('lastIndexOf()', () {
    gives("'abcdefg'.lastIndexOf('bc')", '1');
    gives("'abcdefg'.lastIndexOf('x')", '-1');
    gives("'abcabc'.lastIndexOf('bc')", '4');
    gives("'abc'.lastIndexOf('')", '3');
    gives("'a😀b😀c'.lastIndexOf('c')", '4');
    gives("{}.lastIndexOf('a')", null);
    gives("'abc'.lastIndexOf({})", null);
    isError("('a' | 'b').lastIndexOf('a')");
  });

  // Functions: "If a function expects the argument passed to a parameter to
  // be a single value (e.g. startsWith(prefix: String)) and it is passed an
  // argument that evaluates to a collection with multiple items, or to a
  // collection with an item that is not of the required type (or cannot be
  // converted to the required type), the evaluation of the expression will
  // end and an error will be signaled to the calling environment."
  group('a single-value argument with several items or a wrong type', () {
    isError("'a,b;c'.split(',' | ';')");
    isError("'abc'.startsWith('a' | 'b')");
    isError("'abc'.indexOf(1)");
    isError("'abc'.substring('1')");
    isError("'abc'.replace('a' | 'b', 'x')");
    isError("('a' | 'b').join(',' | ';')");
    isError("(1 | 2 | 3).skip('1')");
    isError('(1 | 2 | 3).take(1 | 2)');
    isError("2.power('2')");
    isError("16.log('2')");
    isError('1.5.round(1.0)');
    isError("@2014.lowBoundary('a')");
    isError("@2014.highBoundary('a')");
    isError('1.587.lowBoundary(1 | 2)');
    isError("52 'cm'.toQuantity('m' | 'mm')");
    isError("Patient.extension('a' | 'b')");
    gives("'a,b'.split(',').count()", '2');
    gives("'abc'.substring(1, 1)", 'b');
    gives('(1 | 2 | 3).skip(1).count()', '2');
    gives('2.power(2.0) = 4', 'true');
    gives('1.587.lowBoundary(2)', '1.58');
  });

  // Quantity Equivalence: "When the units are different the quantity values
  // must be converted to the least granular unit before comparison." and
  // "comparison is done on values rounded to the precision of the least
  // precise operand"; "1 year ~ 11 months // true ; convert to least
  // granular year (1 ~ 0.9166666), round to least precise and compare (1 =
  // 1)". "If this process returns empty (e.g. because the units are not
  // valid, or not commensurable), then the result of the equivalence
  // comparison is empty ({ })."
  group('quantity equivalence', () {
    gives('1 year ~ 11 months', 'true');
    gives('1 year ~ 13 months', 'true');
    gives('1 year ~ 18 months', 'false');
    gives('1.5 years ~ 18 months', 'true');
    gives('1.5 years ~ 17 months', 'false');
    gives('1 week ~ 8 days', 'true');
    gives('1 week ~ 11 days', 'false');
    gives('1 year ~ 2 years', 'false');
    gives("1 year ~ 1 'a'", 'true');
    gives("1 year ~ 12 'mo'", 'true');
    gives("1 second ~ 1 's'", 'true');
    gives("2.1 'cm' ~ 21 'mm'", 'true');
    gives("4 'g' ~ 4040 'mg'", 'true');
    gives("1 '[in_i]' ~ 2.5 'cm'", 'true');
    gives("23 'Cel' ~ 73.4 '[degF]'", 'true');
    // Quantity Equivalence says "the result of the equivalence comparison
    // is empty", but ~ itself never is ("Returns true if the collections
    // are the same"; "if one input is a value and the other is empty ({ }),
    // the result will be false"). The spec does not settle it; HL7 Java,
    // Firely, fhirpath.js and fhirpathpy all give false (run 2026-12-19).
    gives("1 'cm' ~ 1 'g'", 'false');
  });

  // + (addition): "Performing addition with mixed type parameters of either
  // Integer, Long or Decimal and Quantity will result in an Implicit
  // conversion of the Numeric argument to a Quantity (with the UCUM default
  // unit '1'). This means that unless the unit of the quantity was '1' too,
  // the addition will return empty"; "2 + 2 'cm' // empty", "2 + 2 '1' //
  // 4 '1'". Unary operators: "If the value is a Quantity, the unit remains
  // unchanged."
  group('a number added to a quantity', () {
    gives("2 + 2 'cm'", null);
    gives("2 'cm' - 1", null);
    gives('1 day + 1', null);
    gives("2 + 2 '1'", '4 1|1');
    gives("5 '%' + 1", '105 %|%');
    gives("-(2 'mg')", '-2 mg|mg');
    gives("-5.5 'mg'", '-5.5 mg|mg');
    gives('-(3 days)', '-3 days|d');
    gives("(-5.5 'mg').abs() = 5.5 'mg'", 'true');
  });

  // toQuantity([unit : String]): "If the unit argument is provided, it must
  // be the string representation of a UCUM code (or a FHIRPath calendar
  // duration keyword). If the unit argument is provided and the input can
  // be converted, the result is the converted quantity, otherwise the
  // result is empty." Examples: 52 'cm'.toQuantity('m') // 0.52 'm';
  // 45.toQuantity('m') // { } empty; 24 'm'.toQuantity('kg') // empty;
  // 1 'a'.toQuantity('d') // 365.25 'd'; 1 year.toQuantity('month') + 12
  // months // 24 months. convertsToQuantity([unit : String]): "where an
  // empty result would result, false is returned."
  group('toQuantity(unit)', () {
    gives("52 'cm'.toQuantity('m')", '0.52 m|m');
    gives("45.toQuantity('m')", null);
    gives("24 'm'.toQuantity('kg')", null);
    gives("1 'a'.toQuantity('d')", '365.25 d|d');
    gives("1 year.toQuantity('month')", '12 month|null');
    gives("1 year.toQuantity('month') + 12 months", '24 months|null');
    gives("30 days.toQuantity('month')", '1 month|null');
    gives("2 days.toQuantity('h')", '48 h|h');
    gives("48 'h'.toQuantity('days')", '2 days|d');
    gives("'4 days'.toQuantity('h')", '96 h|h');
    gives("'abc'.toQuantity('m')", null);
    gives("{}.toQuantity('m')", null);
    gives("52 'cm'.convertsToQuantity('m')", 'true');
    gives("52 'cm'.convertsToQuantity('kg')", 'false');
    gives("{}.convertsToQuantity('m')", null);
    // Time-valued Quantities: "When explicitly converting between UCUM
    // definite durations and calendar units of differing magnitudes (e.g.
    // days and weeks), perform the conversion within the unit system of the
    // source, then change the unit to the corresponding target unit": "7
    // days.toQuantity('wk') // 7 days → 1 week → 1 'wk'", "182.5
    // days.toQuantity('a') // 182.5 days → 0.5 year → 0.5 'a'". Quantity
    // Equality: "1 year.toQuantity('a') = 1 'a' // true"; Comparison: "2
    // year.toQuantity('a') > 1 'a' // true".
    gives("7 days.toQuantity('wk')", '1 wk|wk');
    gives("182.5 days.toQuantity('a')", '0.5 a|a');
    gives("182.5 'd'.toQuantity('a') < 0.5 'a'", 'true');
    gives("1 year.toQuantity('a') = 1 'a'", 'true');
    gives("2 year.toQuantity('a') > 1 'a'", 'true');
    gives("30 days.toQuantity('mo')", '1 mo|mo');
    gives("12 months.toQuantity('a')", '1 a|a');
    gives("1 'a'.toQuantity('month')", '12 month|null');
    gives("1 year.toQuantity('g')", null);
    // "the item is a Boolean, where true results in the quantity 1.0 '1',
    // and false results in the quantity 0.0 '1'"
    gives('true.toQuantity()', '1.0 null|1');
    gives('false.toQuantity()', '0.0 null|1');
    gives("true.convertsToQuantity('1')", 'true');
  });

  // + (addition): "When the operands come from different time-valued unit
  // systems, the result is expressed in calendar units." Examples: 60 's' +
  // 2 minutes // 180 seconds; 1 'wk' + 2 days // 9 days; 2 minutes + 60
  // seconds // 180 seconds; 1 week + 14 days // 21 days; 3 'd' + 1 'wk' //
  // 10 'd'.
  group('time-valued addition across unit systems', () {
    gives("60 's' + 2 minutes", '180 seconds|s');
    gives("1 'wk' + 2 days", '9 days|d');
    gives('2 minutes + 60 seconds', '180 seconds|s');
    gives('1 week + 14 days', '21 days|d');
    gives("1 day + 1 'h'", '25 hours|h');
    gives("4 days + 1 'd'", '5 days|d');
    gives("3 'd' + 1 'wk'", '10 d|d');
    // "Quantity addition with month or year units requires explicit
    // conversion, otherwise the result is empty."
    gives("1 'a' + 1 day", null);
    gives("1 day + 1 'mo'", null);
    gives("1 'a'.toQuantity('days') + 1 day", '366.25 days|d');
  });

  // lowBoundary([precision: Integer]) / highBoundary: "returns the same type
  // as the value in the input collection", "If no precision is specified,
  // the greatest precision of the type of the input value is used", "If the
  // precision is greater than the maximum possible precision of the
  // implementation, the result is empty"; "@2014.lowBoundary(6) //
  // @2014-01".
  group('Date boundaries', () {
    gives('@2014.lowBoundary(6)', '2014-01');
    gives('@2014.lowBoundary(6) is Date', 'true');
    gives('@2014-01.highBoundary() is Date', 'true');
    gives('@2014.lowBoundary()', '2014-01-01');
    gives('@2014-01.highBoundary()', '2014-01-31');
    gives('@2014-06.highBoundary(8)', '2014-06-30');
    gives('@2014-01-01.lowBoundary(10)', null);
    gives('@2014-01-01.highBoundary(12)', null);
  });
}
