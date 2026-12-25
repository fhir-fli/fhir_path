// With a worker that cannot tell FHIR data from a value the engine made
// (not a FhirWorkerContext), engine-made quantities are not read as FHIR
// data: the literal 1 'a' stays the UCUM year (FHIRPath 3.0.0, hl7.org/
// fhirpath/STU3, saved text, read 2026-12-25: "1 year = 1 'a' // empty").
// Before the fix in 0.16.4, (1 'a' + 1 'a').toString() was empty here.

import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/stub_model.dart';

void main() {
  test('engine-made UCUM years stay UCUM years', () async {
    final engine = await FHIRPathEngine.create(StubWorkerContext());
    Future<List<String?>> eval(String e) async => [
          for (final x in await engine.evaluate(null, engine.parse(e)))
            x.primitiveValue,
        ];
    expect(await eval("(1 'a' + 1 'a').toString()"), ["2 'a'"]);
    expect(await eval("1 'a'.toQuantity('a').toString()"), ["1 'a'"]);
    expect(await eval("(1 'a').round().toString()"), ["1 'a'"]);
  });
}
