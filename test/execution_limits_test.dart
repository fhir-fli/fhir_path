// The limits on one evaluation, ported from org.hl7.fhir.core 7.0.10
// (org.hl7.fhir.utilities.ExecutionLimits, FHIRPathEngine.checkLimits,
// checkLength, MAX_REPEAT_ROUNDS, regexTimeoutMillis; messages as its
// Messages.properties words them): a time limit (60 s), the biggest
// collection (10,000,000 items), the longest string (10,000,000
// characters), 1,000 rounds of repeat(), and 500 ms for a regular
// expression. Each test sets a small limit, so it runs quickly.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJson(
      const {'resourceType': 'Patient', 'id': 'p', 'active': true},
    );
  });

  /// Puts every limit back to its default after each test.
  tearDown(() {
    engine
      ..maxExecutionMillis = ExecutionLimits.defaultMaxMillis
      ..fpContext.maxItems = ExecutionLimits.defaultMaxItems
      ..fpContext.maxStringLength = ExecutionLimits.defaultMaxStringLength
      ..fpContext.regexTimeoutMillis = 500;
  });

  Future<List<String?>> run(String expression) async => [
        for (final x
            in await engine.evaluate(patient, engine.parse(expression)))
          x.primitiveValue,
      ];

  Matcher failsWith(String text) => throwsA(
        isA<PathEngineException>()
            .having((e) => e.message, 'message', contains(text)),
      );

  // A collection of 10 to the power n: n selects over 1 to 10.
  String power(int n) => '(1|2|3|4|5|6|7|8|9|10)'
      '${'.select((1|2|3|4|5|6|7|8|9|10))' * (n - 1)}';

  test('the defaults are those of org.hl7.fhir.core 7.0.10', () {
    expect(ExecutionLimits.defaultMaxMillis, 60000);
    expect(ExecutionLimits.defaultMaxItems, 10000000);
    expect(ExecutionLimits.defaultMaxStringLength, 10000000);
    expect(ExecutionLimits.maxRepeatRounds, 1000);
    expect(engine.maxExecutionMillis, 60000);
    expect(engine.fpContext.regexTimeoutMillis, 500);
  });

  group('time', () {
    test('an evaluation past the time limit is an error', () async {
      engine.maxExecutionMillis = 100;
      await expectLater(
        run('${power(6)}.count()'),
        failsWith("it didn't finish within 0.1 seconds"),
      );
    });

    test('each evaluation has its own budget', () async {
      engine.maxExecutionMillis = 100;
      await expectLater(run('${power(6)}.count()'), throwsA(anything));
      expect(await run('1 + 1'), ['2']);
    });

    test('sort() checks the clock as it compares', () async {
      // The limit is set from how long building the items takes here, so
      // the clock runs out in sort() on a fast or a slow machine: sorting
      // took about four times as long as building (measured 2026-12-20).
      final build = Stopwatch()..start();
      await run('${power(5)}.count()');
      engine.maxExecutionMillis = build.elapsedMilliseconds * 2 + 50;
      final expression = '${power(5)}.sort().count()';
      await expectLater(
        run(expression),
        throwsA(
          isA<PathEngineException>()
              .having((e) => e.message, 'message', contains("didn't finish"))
              .having(
                (e) => e.location?.column,
                'column',
                expression.indexOf('sort()') + 1,
              ),
        ),
      );
    });

    test('no limit at 0', () async {
      engine.maxExecutionMillis = 0;
      expect(await run('${power(3)}.count()'), ['1000']);
    });
  });

  group('collections', () {
    test('select() making too many items is an error', () async {
      engine.fpContext.maxItems = 50;
      await expectLater(
        run('${power(2)}.count()'),
        failsWith('it made a collection of more than 50 items'),
      );
    });

    test('a collection at the limit is not', () async {
      engine.fpContext.maxItems = 100;
      expect(await run('${power(2)}.count()'), ['100']);
    });

    test('combine() making too many items is an error', () async {
      engine.fpContext.maxItems = 15;
      await expectLater(
        run('(1|2|3|4|5|6|7|8|9|10).combine(1|2|3|4|5|6|7|8|9|10)'),
        failsWith('it made a collection of more than 15 items'),
      );
    });

    test('a step after a big collection is checked as Java checks it',
        () async {
      // org.hl7.fhir.core 7.0.10 execute checks the collection an
      // expression ends with, after the steps that follow it: here count()
      // ends with one item, so the four never reach a check.
      engine.fpContext.maxItems = 3;
      expect(
        await run('(1).combine(2).combine(3).combine(4).count()'),
        ['4'],
      );
    });

    test('evaluateToString() is limited as the strings along the way are',
        () async {
      engine.fpContext.maxStringLength = 10;
      final node = engine.parse("('aaaa' | 'bbbb' | 'cccc')");
      await expectLater(
        engine.evaluateToString(Object(), patient, patient, patient, node),
        failsWith('it made a string of more than 10 characters'),
      );
    });

    test('descendants() making too many items is an error', () async {
      engine.fpContext.maxItems = 1;
      await expectLater(
        run('Patient.descendants().count()'),
        failsWith('it made a collection of more than 1 items'),
      );
    });
  });

  group('strings', () {
    setUp(() => engine.fpContext.maxStringLength = 10);

    test('+ making a string too long is an error', () async {
      await expectLater(
        run("'aaaaaa' + 'aaaaaa'"),
        failsWith('it made a string of more than 10 characters'),
      );
      expect(await run("'aaaaa' + 'aaaaa'"), ['aaaaaaaaaa']);
    });

    test('& making a string too long is an error', () async {
      await expectLater(
        run("'aaaaaa' & 'aaaaaa'"),
        failsWith('it made a string of more than 10 characters'),
      );
    });

    test('replace() making a string too long is an error', () async {
      await expectLater(
        run("'aaa'.replace('a', 'aaaa')"),
        failsWith('it made a string of more than 10 characters'),
      );
      // An empty pattern matches before and after each character.
      await expectLater(
        run("'aaa'.replace('', 'xxx')"),
        failsWith('it made a string of more than 10 characters'),
      );
      expect(await run("'aa'.replace('', 'xx')"), ['xxaxxaxx']);
    });

    test('replaceMatches() making a string too long is an error', () async {
      await expectLater(
        run("'aaa'.replaceMatches('a', 'aaaa')"),
        failsWith('it made a string of more than 10 characters'),
      );
      expect(await run("'aaa'.replaceMatches('a', 'bb')"), ['bbbbbb']);
    });

    test('join() making a string too long is an error', () async {
      await expectLater(
        run("('aaaa' | 'bbbb' | 'cccc').join(',')"),
        failsWith('it made a string of more than 10 characters'),
      );
    });

    test('encode() and escape() making a string too long are errors', () async {
      await expectLater(
        run("'aaaaaa'.encode('hex')"),
        failsWith('it made a string of more than 10 characters'),
      );
      await expectLater(
        run("'\"\"\"\"\"\"'.escape('json')"),
        failsWith('it made a string of more than 10 characters'),
      );
    });

    test("trace()'s log stops at the limit and ends with an ellipsis",
        () async {
      engine.fpContext.maxStringLength = 20;
      await run("(1|2|3|4|5|6|7|8|9|10).trace('x').count()");
      expect(engine.fpLog.toString(), 'x: 1,2,3,4,5,6,7,8,…');
      // A second evaluation starts a new log, which is cut again.
      await run("(1|2|3|4|5|6|7|8|9).trace('x').count()");
      expect(engine.fpLog.toString(), 'x: 1,2,3,4,5,6,7,8,…');
    });
  });

  group('repeat()', () {
    test('more than 1,000 rounds is an error', () async {
      await expectLater(
        run(r'1.repeat($this + 1)'),
        failsWith('repeat() was still finding new items after 1000 rounds'),
      );
    });

    test(r'$this is the item, as at the start of an expression', () async {
      expect(
        await run(r'1.repeat(iif($this < 4, $this + 1, {}))'),
        ['2', '3', '4'],
      );
      expect(await run(r'(1|2).repeat($this)'), ['1', '2']);
    });
  });

  group('regular expressions', () {
    const runaway = "'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!'";

    test('matches() running past its time is an error', () async {
      engine.fpContext.regexTimeoutMillis = 200;
      await expectLater(
        run("$runaway.matches('^(a+)+\$')"),
        failsWith(r'Timeout evaluating regex: ^(a+)+$'),
      );
      // The next match runs.
      expect(await run("'abc'.matches('b')"), ['true']);
    });

    test('matchesFull() running past its time is an error', () async {
      engine.fpContext.regexTimeoutMillis = 200;
      await expectLater(
        run("$runaway.matchesFull('(a+)+')"),
        failsWith('Timeout evaluating regex: (a+)+'),
      );
      expect(await run("'abc'.matchesFull('a.c')"), ['true']);
    });

    test('replaceMatches() running past its time is an error', () async {
      engine.fpContext.regexTimeoutMillis = 200;
      await expectLater(
        run("$runaway.replaceMatches('^(a+)+\$', 'x')"),
        failsWith(r'Timeout evaluating regex: ^(a+)+$'),
      );
      expect(await run("'abc'.replaceMatches('b', 'x')"), ['axc']);
    });

    test('any replacement text is a result, never a signal', () async {
      expect(
        await run("'x'.replaceMatches('x', 'fhir_path.regex.tooLong')"),
        ['fhir_path.regex.tooLong'],
      );
    });

    test('matches in parallel evaluations each get their answer', () async {
      final answers = await Future.wait([
        for (var i = 0; i < 20; i++)
          run("'item$i'.matches('${i.isEven ? 'item' : 'none'}')"),
      ]);
      expect(answers, [
        for (var i = 0; i < 20; i++) ['${i.isEven}'],
      ]);
    });
  });

  group('distinct() and isDistinct()', () {
    // Big collections of primitives are keyed by value rather than compared
    // pair by pair; the answers are the same.
    test('keeps the last of equal items, in order', () async {
      expect(
        await run('(1).combine(2).combine(1).combine(3).combine(2).distinct()'),
        ['1', '3', '2'],
      );
      expect(
        await run(
          "('a').combine('b').combine('a').combine('c').distinct()",
        ),
        ['b', 'a', 'c'],
      );
    });

    test('a decimal is compared by number, pair by pair', () async {
      expect(await run('(1.0).combine(1.00).distinct().count()'), ['1']);
      expect(await run('(1.0).combine(1.00).isDistinct()'), ['false']);
    });

    test('isDistinct()', () async {
      expect(await run('(1).combine(2).combine(3).isDistinct()'), ['true']);
      expect(await run('(1).combine(2).combine(1).isDistinct()'), ['false']);
    });

    test('a million values', () async {
      expect(await run('${power(6)}.distinct().count()'), ['10']);
      expect(await run('${power(6)}.isDistinct()'), ['false']);
      expect(
        await run('${power(6)}.select(\$index).isDistinct()'),
        ['true'],
      );
    });
  });
}
