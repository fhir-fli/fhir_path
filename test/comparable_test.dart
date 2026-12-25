// comparable() as FHIRPath 3.0.0 says it (hl7.org/fhirpath/STU3, saved
// text, read 2026-12-25), verbatim: "Comparable means that both have
// values, and the units are the same (irrespective of the system), or both
// have code and system values, and the system is recognized by the
// FHIRPath implementation, and the codes are comparable within that
// system" and "If either or both inputs are empty, or either input is not
// a single Quantity value, the result is empty ({ })." Before 0.16.5 the
// same free-text units gave false, and an empty or non-Quantity input
// gave false. HL7 Java and fhirpath.js give false for both; Firely gives
// true for the same units (run 2026-12-25).

import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  final p = Resource.fromJson({
    'resourceType': 'Parameters',
    'parameter': [
      {
        'name': 'tab3',
        'valueQuantity': {'value': 3, 'unit': 'tablets'},
      },
      {
        'name': 'tab4',
        'valueQuantity': {'value': 4, 'unit': 'tablets'},
      },
      {
        'name': 'noValue',
        'valueQuantity': {
          'unit': 'mg',
          'system': 'http://unitsofmeasure.org',
          'code': 'mg',
        },
      },
      {
        'name': 'mg',
        'valueQuantity': {
          'value': 4,
          'system': 'http://unitsofmeasure.org',
          'code': 'mg',
        },
      },
    ],
  });
  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });
  Future<List<String?>> eval(String e) async => [
        for (final x in await engine.evaluate(p, engine.parse(e)))
          x.primitiveValue,
      ];
  String v(String n) => "Parameters.parameter.where(name='$n').value";

  test('the same units, without a system, are comparable', () async {
    expect(await eval("${v('tab3')}.comparable(${v('tab4')})"), ['true']);
    expect(await eval("${v('tab3')} < ${v('tab4')}"), ['true']);
  });

  test('both need values', () async {
    expect(await eval("${v('noValue')}.comparable(${v('mg')})"), ['false']);
  });

  test('empty or not a single Quantity is empty', () async {
    for (final e in [
      "{}.comparable(1 'mg')",
      "(1 'mg').comparable({})",
      "'1'.comparable(1 'mg')",
      "(1 'mg').comparable(true)",
      "(1 'mg' | 2 'mg').comparable(1 'mg')",
      "(1 'mg').comparable(1 'mg' | 2 'mg')",
    ]) {
      expect(await eval(e), isEmpty, reason: e);
    }
  });

  test('a number is a Quantity of unit 1', () async {
    // The section's examples, verbatim: "2 '1'.comparable(3) // true ; the
    // integer will implicitly convert to a Quantity with unit `'1'`" and
    // "1.comparable(2) // true".
    expect(await eval("2 '1'.comparable(3)"), ['true']);
    expect(await eval('1.comparable(2)'), ['true']);
    expect(await eval("1.0.comparable(2 '1')"), ['true']);
    expect(await eval("1.comparable(1 'mg')"), ['false']);
    expect(await eval("(1 'mg').comparable(1)"), ['false']);
  });

  test('codes in one system compare when commensurable', () async {
    expect(await eval("(1 'mg').comparable(1 'g')"), ['true']);
    expect(await eval("(1 'mg').comparable(1 'cm')"), ['false']);
    expect(await eval("1 'd'.comparable(1 'h')"), ['true']);
    expect(await eval("1 year.comparable(1 'a')"), ['false']);
  });
}
