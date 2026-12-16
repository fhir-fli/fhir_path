// How a sign evaluates. org.hl7.fhir.core 7.0.10 FHIRPathEngine.execute
// evaluates a sign as 0 - x (or 0 + x) through its operators, with
// BigDecimal arithmetic for decimals; the expected values are those.
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

Future<void> main() async {
  final engine = await FHIRPathEngine.create(WorkerContext());
  final patient = Patient();

  Future<List<String?>> eval(String expr) async {
    final result = await engine.evaluate(patient, engine.parse(expr));
    return result.map((e) => e.primitiveValue ?? e.toString()).toList();
  }

  test('a sign binds before the operators', () async {
    expect(await eval('-1 + 2'), ['1']);
    expect(await eval('2 * -3 + 1'), ['-5']);
    expect(await eval('1 - -1'), ['2']);
    expect(await eval('-(1 + 2)'), ['-3']);
  });

  test('a sign keeps a decimal as written', () async {
    expect(await eval('-120.highBoundary(2)'), ['-120.50']);
    expect(await eval('-1.50'), ['-1.50']);
  });

  test('a sign on a quantity', () async {
    expect(await eval("(-5.5 'mg').toString()"), ["-5.5 'mg'"]);
    expect(await eval("-5.5 'mg' < 0 'mg'"), ['true']);
  });

  test('a parsed sign evaluates the same every time', () async {
    final node = engine.parse('-1');
    for (var i = 0; i < 2; i++) {
      final result = await engine.evaluate(patient, node);
      expect(result.single.primitiveValue, '-1');
    }
  });

  test('a sign on a string is an error, as 0 + x is', () async {
    await expectLater(eval("+'a'"), throwsA(isA<PathEngineException>()));
    await expectLater(eval("-'a'"), throwsA(isA<PathEngineException>()));
  });
}
