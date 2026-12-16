import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

import 'support/stub_model.dart';

/// Engine-repo parser/lexer tests over a stub FhirNode model — no FHIR
/// model package involved. Conformance (the official FHIRPath suite) runs
/// in the fhir_r4/r5/r6_path bindings; these tests cover the parser
/// contract itself so the engine repo has its own gate.
Future<void> main() async {
  final engine = await FHIRPathEngine.create(StubWorkerContext());

  // org.hl7.fhir.core 7.0.10 (and master) FHIRPathEngine.parseExpression
  // sets each node's start to a copy of the lexer's current start
  // location; FHIRLexer.next copies the location it starts from and moves
  // it on by the token's length, and skipWhitespaceAndComments by each
  // character skipped; an unknown function is "The name X is not a known
  // function name"; ExpressionNode.toString prints a sign with its
  // operand.
  group('where each node starts (Java parity)', () {
    test('each step starts where its token does', () {
      final node = engine.parse('code.coding.system');
      expect(node.start?.column, 1);
      expect(node.inner?.start?.column, 6);
      expect(node.inner?.inner?.start?.column, 13);
    });

    test('a function and a group start at their first character', () {
      final node = engine.parse('name.where(given.exists()).family');
      expect(node.inner?.start?.column, 6);
      expect(node.inner?.parameters.single.start?.column, 12);
      expect(node.inner?.inner?.start?.column, 28);
      expect(engine.parse('(name).family').start?.column, 1);
    });

    test('an indexer starts at its bracket', () {
      expect(engine.parse('identifier[0].value').inner?.start?.column, 11);
    });

    test('a sign prints with its operand', () {
      expect(engine.parse('-1').toString(), '-1');
    });

    test('a block comment moves the location by its characters', () {
      expect(engine.parse('/* ab */ name.given').inner?.start?.column, 15);
    });

    test('an unknown function is named as Java names it', () {
      expect(
        () => engine.parse('nosuch()'),
        throwsA(
          isA<FHIRLexerException>().having(
            (e) => e.message,
            'message',
            'Error @1, 8: The name nosuch is not a known function name',
          ),
        ),
      );
    });
  });

  // Expected values are what the validator_cli 7.0.2 jar (built on
  // org.hl7.fhir.core 7.0.10) gives for the same expression: its
  // FHIRPathEngine.parse, each node's start, end and operator place
  // dumped, and its PathEngineException.rep.
  group('the parse tree HL7 builds (Java parity)', () {
    test('a sign and its operand are one value before the operators', () {
      expect(engine.parse('-1 + 2').toString(), '(-1) + 2');
      expect(engine.parse('5 * -2').toString(), '5 * (-2)');
      expect(engine.parse('nosuch = -1').toString(), 'nosuch = (-1)');
      expect(engine.parse('2 * -3 + 1').toString(), '(2 * (-3)) + 1');
    });

    test('a sign must be followed by a number', () {
      expect(
        () => engine.parse('--1'),
        throwsA(
          isA<FHIRLexerException>().having(
            (e) => e.message,
            'message',
            'Error @1, 3: Found -- expecting a number',
          ),
        ),
      );
    });

    test('an operator after an indexer applies to the whole expression', () {
      final node = engine.parse("name[0].family = 'x'");
      expect(node.operation, FpOperation.Equals);
      expect(node.opStart?.column, 16);
      expect(node.inner?.operation, isNull);
    });

    test('a node ends where its first token does', () {
      final node = engine.parse('name.where(given.exists()).family');
      expect(node.end?.column, 5);
      expect(node.inner?.end?.column, 11);
      expect(node.inner?.inner?.end?.column, 34);
      expect(
        engine
            .parse('identifier[0].value')
            .inner
            ?.parameters
            .single
            .end
            ?.column,
        13,
      );
    });

    test('a group built for precedence keeps its operator place', () {
      final node = engine.parse("code = 'x' and system = 'y'");
      expect(node.kind, ExpressionNodeKind.group);
      expect(node.operation, FpOperation.And);
      expect(node.opStart?.column, 12);
      expect(node.opEnd?.column, 15);
    });

    test('more than 100 levels of nesting is an error', () {
      final deepest = '${'(' * 100}1${')' * 100}';
      expect(engine.parse(deepest).kind, ExpressionNodeKind.group);
      expect(
        () => engine.parse('${'(' * 101}1${')' * 101}'),
        throwsA(
          isA<FHIRLexerException>().having(
            (e) => e.message,
            'message',
            'Error @1, 103: The expression is nested too deeply (more than '
                '100 levels)',
          ),
        ),
      );
    });

    test('a wrong parameter count is reported where the function starts', () {
      expect(
        () => engine.parse('name.given.substring()'),
        throwsA(
          isA<FHIRLexerException>().having(
            (e) => e.message,
            'message',
            'Error @1, 12: The function "substring" requires between 1 and 2 '
                'parameters',
          ),
        ),
      );
    });

    test('constants print as HL7 prints them', () {
      expect(engine.parse("5 'mg'").toString(), "5 'mg'");
      expect(engine.parse(r"'a\'b'.x").toString(), r"'a\'b'.x");
    });

    test('a quantity prints its unit only when it has one', () {
      // validator_cli (core 7.0.10) prints `5 ''` as 5: Java's
      // hasUnit/hasCode read '' as absent.
      expect(engine.parse("5 ''").toString(), '5');
      expect(engine.parse("5.0 ''").toString(), '5.0');
      expect(engine.parse("-5.50 'mg'").toString(), "-5.50 'mg'");
      expect(engine.parse('4 days').toString(), "4 'days'");
    });

    test("a unit's escapes are read as HL7 reads them", () {
      // FHIRLexer.processConstant moves past the escaped character.
      expect(engine.parse(r"1 'a\'b'").toString(), r"1 'a\'b'");
      expect(engine.parse(r"1 'a\tb'").toString(), r"1 'a\tb'");
      expect(engine.parse(r"1 'a\\b'").toString(), r"1 'a\\b'");
      expect(engine.parse(r"1 'a\u0041b'").toString(), "1 'aAb'");
      // FHIRPath N1 4.1.2 (hl7.org/fhirpath/N1, read 2026-12-15): a
      // backslash before a non-escape is dropped ('\u005' is 'u005'). Java
      // throws "Invalid FHIRPath unicode escape \u00" here.
      expect(engine.parse(r"1 'a\u00'").toString(), "1 'au00'");
    });

    test('a lexer error gives its place once', () {
      // Java's FHIRLexerException passes the message up as it is.
      expect(
        () => engine.parse('--1'),
        throwsA(
          isA<FHIRLexerException>().having(
            (e) => e.toString(),
            'toString',
            'FHIRLexerException: Error @1, 3: Found -- expecting a number',
          ),
        ),
      );
    });

    test('more than 1,000 operators in a row is refused', () {
      // org.hl7.fhir.core 7.0.10 MAX_OPERATOR_CHAIN; validator_cli gives
      // this text for 1,002 terms.
      final ok = List.filled(1001, '1').join(' + ');
      expect(engine.parse(ok).toString(), ok);
      expect(
        () => engine.parse(List.filled(1002, '1').join(' + ')),
        throwsA(
          isA<FHIRLexerException>().having(
            (e) => e.message,
            'message',
            'Error @1, 4004: The expression has too many operators in a row '
                '(more than 1000)',
          ),
        ),
      );
    });

    test('a place is written as HL7 writes it', () {
      expect(
        PathEngineException.rep(SourceLocation(2, 2), 'x'),
        ' (@line 2 char 2)',
      );
      expect(PathEngineException.rep(SourceLocation(1, 7), 'x'), ' (@char 7)');
      // An expression with no place adds nothing; Java adds the expression
      // only when there is none (Utilities.noString).
      expect(PathEngineException.rep(null, 'code = 1'), '');
      expect(PathEngineException.rep(null, ''), ' (@~)');
      expect(PathEngineException.rep(null, null), ' (@~null)');
    });
  });

  group('allowUnknownFunctions (Java allowUknownFunctions)', () {
    test('off: an unknown function is a parse error', () {
      expect(
        () => engine.parse('name.frobnicate(1, 2)'),
        throwsA(isA<FHIRLexerException>()),
      );
    });

    test('on: an unknown function parses as a Custom node', () {
      engine.allowUnknownFunctions = true;
      try {
        final node = engine.parse('name.frobnicate(1, 2, 3)');
        expect(node.inner?.kind, ExpressionNodeKind.function);
        expect(node.inner?.function, FpFunction.Custom);
        expect(node.inner?.name, 'frobnicate');
        expect(node.inner?.parameters, hasLength(3));
      } finally {
        engine.allowUnknownFunctions = false;
      }
    });

    test('on: a known function still has its parameters checked', () {
      engine.allowUnknownFunctions = true;
      try {
        expect(
          () => engine.parse('name.count(1)'),
          throwsA(isA<FHIRLexerException>()),
        );
      } finally {
        engine.allowUnknownFunctions = false;
      }
    });
  });

  group('parse shapes', () {
    test('simple path chain', () {
      final node = engine.parse('Patient.name.given');
      expect(node.name, 'Patient');
      expect(node.inner?.name, 'name');
      expect(node.inner?.inner?.name, 'given');
    });

    test('operator precedence', () {
      // 5 + 3 * 2: '+' is the top-level operation; the tighter-binding
      // '3 * 2' is regrouped into a group node on the right of '+'.
      final node = engine.parse('5 + 3 * 2');
      expect(node.constant?.primitiveValue, '5');
      expect(node.operation, FpOperation.Plus);
      final grouped = node.opNext;
      expect(grouped?.kind, ExpressionNodeKind.group);
      expect(grouped?.group?.constant?.primitiveValue, '3');
      expect(grouped?.group?.operation, FpOperation.Times);
    });

    test('function with arguments', () {
      final node = engine.parse("name.where(use = 'official')");
      expect(node.name, 'name');
      expect(node.inner?.function, FpFunction.Where);
      expect(node.inner?.parameters, hasLength(1));
    });

    test('quantity literal', () {
      final node = engine.parse("4.5 'mg'");
      expect(node.constant, isNotNull);
    });
  });

  group('parse errors', () {
    test('empty path throws', () {
      expect(() => engine.parse(''), throwsA(isA<FHIRLexerException>()));
    });

    test('trailing tokens are rejected (Java parity)', () {
      // Before 2026-07-05 the end-of-input check was commented out and the
      // garbage was silently dropped.
      expect(
        () => engine.parse('name.given garbage'),
        throwsA(isA<FHIRLexerException>()),
      );
      expect(() => engine.parse('1 + 1)'), throwsA(isA<FHIRLexerException>()));
      expect(engine.isValid('name.given garbage'), isFalse);
      expect(engine.isValid('name.given'), isTrue);
    });

    test('unterminated string throws', () {
      expect(
        () => engine.parse("name = 'unterminated"),
        throwsA(isA<PathEngineException>()),
      );
    });

    test('all expression failures share the PathEngineException root', () {
      // FHIRLexerException extends PathEngineException (Java: both under
      // FHIRException), so one catch clause covers parsing failures.
      for (final bad in <String>['', '1 + 1)', "x = 'oops"]) {
        Object? caught;
        try {
          engine.parse(bad);
        } on PathEngineException catch (e) {
          caught = e;
        }
        expect(caught, isNotNull, reason: 'expected throw for <$bad>');
      }
    });
  });

  group('parseLexer stays lenient for embedded parsing', () {
    test('stops at first unconsumable token without throwing', () {
      final lexer = FHIRLexer(source: '1 + 1 then more');
      final node = engine.parseLexer(lexer);
      expect(node.constant?.primitiveValue, '1');
      expect(lexer.done(), isFalse); // 'more' still unconsumed
    });
  });

  group('basic evaluation over the stub model', () {
    final patient = StubNode(
      'Patient',
      children: {
        'name': [
          StubNode(
            'HumanName',
            children: {
              'given': [
                StubNode('string', value: 'Peter'),
                StubNode('string', value: 'James'),
              ],
              'family': [StubNode('string', value: 'Chalmers')],
            },
          ),
        ],
        'active': [StubNode('boolean', value: 'true')],
      },
    );

    test('navigation', () async {
      final result = await engine.evaluate(patient, engine.parse('name.given'));
      expect(result.map((n) => n.primitiveValue), ['Peter', 'James']);
    });

    test('exists() and count()', () async {
      expect(
        await engine.evaluateToBoolean(
          Object(),
          patient,
          patient,
          patient,
          engine.parse('name.exists()'),
        ),
        isTrue,
      );
      final count =
          await engine.evaluate(patient, engine.parse('name.given.count()'));
      expect(count.single.primitiveValue, '2');
    });

    test('where() over stub nodes', () async {
      final result = await engine.evaluate(
        patient,
        engine.parse(r"name.given.where($this = 'Peter')"),
      );
      expect(result.map((n) => n.primitiveValue), ['Peter']);
    });

    // Regression. funcDefineVariable did not await engine.execute for the
    // two-parameter form, so the variable held a Future rather than the value
    // it resolved to. setDefinedVariable takes `dynamic`, so nothing
    // complained and every use of defineVariable(name, expression) was
    // quietly wrong — a variable compared against anything was never equal to
    // it, and the expression simply returned nothing.
    test('defineVariable binds the value, not the Future that produced it',
        () async {
      final result = await engine.evaluate(
        patient,
        engine.parse(
          r"name.given.defineVariable('g', $this).where(%g = %g).count()",
        ),
      );
      expect(
        result.single.primitiveValue,
        '2',
        reason: 'the variable has to hold a value that can be compared',
      );
    });

    // Belt to the above's braces: if a Future is ever bound again — by another
    // un-awaited call, or by a caller passing one in `environment` — the
    // lookup must say so rather than answer with an empty collection, which is
    // what made the original bug invisible.
    test('a variable bound to a Future is an error, not an empty answer',
        () async {
      await expectLater(
        engine.evaluateWithContext(
          null,
          patient,
          patient,
          patient,
          engine.parse('%pending'),
          environment: <String, dynamic>{
            'pending': Future<List<Object>>.value(<Object>[]),
          },
        ),
        throwsA(
          isA<PathEngineException>().having(
            (e) => e.toString(),
            'names the missing await',
            contains('missing await'),
          ),
        ),
      );
    });

    test('a defined variable carries the expression it was given', () async {
      final result = await engine.evaluate(
        patient,
        engine.parse(
          "name.defineVariable('surname', family).select(%surname)",
        ),
      );
      expect(result.map((n) => n.primitiveValue), ['Chalmers']);
    });
  });
}
