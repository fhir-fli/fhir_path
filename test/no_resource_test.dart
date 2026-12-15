// Functions evaluated with no resource. HL7's Java engine (validator_cli,
// core 7.0.2, evaluate(null, ...), run 2026-12-14) gives
// `1.combine(2).count()` = 2 and `(1).union(2).count()` = 2. These threw
// a PathEngineException for want of $this: the parameter was evaluated
// against $this, and with no resource there was none.
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

Future<void> main() async {
  final engine = await FHIRPathEngine.create(WorkerContext());

  Future<List<String?>> eval(String expr) async => [
        for (final n in await engine.evaluate(null, engine.parse(expr)))
          n.primitiveValue,
      ];

  test('combine(), union() and contains() need no resource', () async {
    expect(await eval('1.combine(2).count()'), ['2']);
    expect(await eval('(1).union(2).count()'), ['2']);
    expect(await eval("'abc'.contains('b')"), ['true']);
  });
}
