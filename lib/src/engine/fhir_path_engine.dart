// ignore_for_file: public_member_api_docs, avoid_positional_boolean_parameters

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/context/fhir_worker_context.dart';
import 'package:fhir_path/src/engine/document_functions.dart';
import 'package:fhir_path/src/internal.dart';
import 'package:fhir_path/src/types/evaluation_clock.dart';
import 'package:fhir_path/src/utils/path_string_extensions.dart';

class FHIRPathEngine {
  /// Constructor
  FHIRPathEngine._(IWorkerContext worker, [IEvaluationContext? hostServices])
      : fpContext = FhirPathContext(worker, hostServices);

  static Future<FHIRPathEngine> create(
    IWorkerContext worker, [
    IEvaluationContext? hostServices,
  ]) async {
    final engine = FHIRPathEngine._(worker, hostServices);
    await engine.fpContext.initialize();
    engine
      ..utilities = FhirPathUtilities(engine.fpContext)
      ..operations =
          FhirPathOperations(engine.fpContext, engine.utilities, engine)
      ..functions = FhirPathFunctions(
        engine.fpContext,
        engine.utilities,
        engine.operations,
        engine,
      );
    return engine;
  }

  /// Reads the canonical `url` of a StructureDefinition node exactly the way
  /// the model-bound code did (`sd.url!.toString()`: throws when the field is
  /// absent, `'null'` when its value is).
  static String _sdUrl(FhirNode sd) =>
      sd.getChildByName('url')!.primitiveValue ?? 'null';

  FhirPathContext fpContext;

  /// Java's allowUknownFunctions: when true, [parse] accepts a call to a
  /// function neither FHIRPath nor the host services know, as a
  /// [FpFunction.Custom] node with unchecked parameters. HL7's
  /// ProfileUtilities sets it while it reads a constraint's shape
  /// (processConstraint); evaluating such a node still fails.
  bool allowUnknownFunctions = false;
  late final FhirPathUtilities utilities;
  late final FhirPathOperations operations;
  late final FhirPathFunctions functions;

  StringBuffer get fpLog => fpContext.fpLog;

  /// How long an evaluation can take, in milliseconds (0 or less: no limit).
  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.get/setMaxExecutionMillis;
  /// 60,000 unless set. An evaluation that runs longer is an error.
  int get maxExecutionMillis => fpContext.maxExecutionMillis;
  set maxExecutionMillis(int value) => fpContext.maxExecutionMillis = value;

  /// Runs an evaluation from [context] with a fresh budget (Java's
  /// limitsFor: a run inside another spends the outer budget) and one
  /// instant for now().
  Future<List<FhirNode>> _limited(
    ExecutionContext context,
    Future<List<FhirNode>> Function() body,
  ) {
    final outer = ExecutionLimits.current;
    // An evaluation started inside another that is already out of time is
    // refused at once (org.hl7.fhir.core 7.0.10 limitsFor reads the clock
    // with isOutOfTimeNow).
    if (outer != null) fpContext.checkLimitsNow(null, limits: outer);
    final limits = outer ?? fpContext.makeExecutionLimits();
    context.holders.limits = limits;
    return ExecutionLimits.run(limits, () => EvaluationClock.run(body));
  }

  ///
  /// ***************************************
  /// PARSING AND PRECEDENCE MANAGEMENT
  /// ***************************************
  ///
  /// Check if an Expression is valid FHIRPath
  bool isValid(String path) {
    try {
      parse(path);
      return true;
    } on PathEngineException catch (_) {
      return false;
    }
  }

  /// Parse a FHIRPath expression
  ExpressionNode parse(String path, [String? name]) {
    final lexer = FHIRLexer(
      source: path,
      name: name,
      allowDoubleQuotes: fpContext.allowDoubleQuotes,
    );

    if (lexer.done()) {
      throw lexer.error('Path cannot be empty');
    }
    final result = _parseExpression(lexer, true, 0);
    // Java parity: parse(String) rejects trailing input — without this,
    // parse('name.given garbage') silently drops the garbage and isValid()
    // reports such expressions valid. parseLexer stays lenient for embedded
    // parsing (Java's parse(FHIRLexer) overload), as parsePartial does.
    if (!lexer.done()) {
      throw lexer
          .error('Premature ExpressionNode termination at unexpected token '
              '"${lexer.current}"');
    }
    return result..check();
  }

  ExpressionNodeWithOffset parsePartial(String path, int i) {
    final lexer = FHIRLexer(
      source: path,
      cursor: i,
      allowDoubleQuotes: fpContext.allowDoubleQuotes,
    );
    if (lexer.done()) {
      throw lexer.error('Path cannot be empty');
    }
    final result = _parseExpression(lexer, true, 0)..check();
    return ExpressionNodeWithOffset(lexer.currentStart, result);
  }

  /// Parses from an existing lexer WITHOUT requiring end-of-input — the
  /// lenient overload for embedded/partial parsing (Java's
  /// parse(FHIRLexer)). Whole-expression parsing goes through [parse],
  /// which rejects trailing tokens.
  ExpressionNode parseLexer(FHIRLexer lexer) {
    return _parseExpression(lexer, true, 0)..check();
  }

  /// The deepest an expression may nest: org.hl7.fhir.core 7.0.10
  /// FHIRPathEngine.MAX_PARSE_DEPTH. Without it a deeply nested
  /// expression overflows the stack.
  static const int maxParseDepth = 100;

  /// The most operators in a row: org.hl7.fhir.core 7.0.10
  /// FHIRPathEngine.MAX_OPERATOR_CHAIN. ExpressionNode.check, toString and
  /// evaluation recurse along a chain, so without it 20,001 terms overflow
  /// the stack.
  static const int maxOperatorChain = 1000;

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.checkWithHostServicesBeforeHand:
  /// when a name fails to resolve, the engine asks the host services whether
  /// it is an implicit constant; when this is true it asks first, so such a
  /// constant overrides an element of the same name. Default false, as in
  /// Java. Only check() reads it so far: evaluation still always asks first.
  bool checkWithHostServicesBeforeHand = false;

  /// Java's Integer.MAX_VALUE: the parameter limit of a function that takes
  /// any number of parameters, such as coalesce().
  static const int _javaMaxInt = 2147483647;

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.parseExpression, as written:
  /// where each node starts and ends, how a sign is read, the operators
  /// and their precedence, and the limits on nesting and on operators in a
  /// row.
  ExpressionNode _parseExpression(
    FHIRLexer lexer,
    bool proximal,
    int depth,
  ) {
    if (depth > maxParseDepth) {
      throw lexer.error(
        'The expression is nested too deeply (more than $maxParseDepth '
        'levels)',
      );
    }
    var result = ExpressionNode(lexer.nextId().toString());
    ExpressionNode? wrapper;
    final c = lexer.currentStartLocation.copy();
    result.start = lexer.currentStartLocation.copy();

    // A sign is a unary operation here; the lexer can't know that, since
    // + and - are not always signs. A sign written apart from its operand.
    if (lexer.current == '-' || lexer.current == '+') {
      wrapper = ExpressionNode(lexer.nextId().toString())
        ..kind = ExpressionNodeKind.unary
        ..operation = FpOperation.fromCode(lexer.take())
        ..start = lexer.currentLocation.copy()
        ..proximal = proximal;
    }

    if (lexer.current == null) {
      throw lexer.error('Expression terminated unexpectedly');
    } else if (lexer.isConstant()) {
      final isString = lexer.isStringConstant();
      if (!isString &&
          (lexer.current!.startsWith('-') || lexer.current!.startsWith('+'))) {
        // A sign written as part of a number: still a unary operation, as
        // the grammar says, so that it binds before the operators do.
        wrapper = ExpressionNode(lexer.nextId().toString())
          ..kind = ExpressionNodeKind.unary
          ..operation = FpOperation.fromCode(lexer.current!.substring(0, 1))
          ..proximal = proximal
          ..start = lexer.currentLocation.copy();
        final unsigned = lexer.current!.substring(1);
        if (unsigned.isEmpty ||
            unsigned.codeUnitAt(0) < 0x30 ||
            unsigned.codeUnitAt(0) > 0x39) {
          throw lexer.error('Found ${lexer.current} expecting a number');
        }
        lexer.current = unsigned;
      }
      result
        ..end = lexer.currentLocation.copy()
        ..constant = _processConstant(lexer)
        ..kind = ExpressionNodeKind.constant;

      // Possibly a quantity (e.g., "5 years")
      if (!isString &&
          !lexer.done() &&
          const {'integer', 'decimal'}.contains(result.constant?.fhirType) &&
          (lexer.isStringConstant() || lexer.hasTokenList(_calendarUnits))) {
        String? ucum;
        String? unit;
        if (lexer.hasTokenList(_calendarUnits)) {
          final s = lexer.take();
          unit = s;
          // year and month have no UCUM equivalent
          ucum = FhirPathArithmetic.calendarWordUcum(s);
        } else {
          result.end = lexer.currentLocation.copy();
          ucum = lexer.readConstant('units');
        }
        // A quantity literal is a System.Quantity; its unit is the calendar
        // word, or the UCUM code (core 7.0.10 parseExpression).
        result.constant = operations.arithmetic.makeSystemQuantity(
          value: result.constant?.primitiveValue ?? '',
          unit: unit ?? ucum,
          system: ucum == null ? null : 'http://unitsofmeasure.org',
          code: ucum,
        );
      }
    } else if (lexer.current == '(') {
      lexer.next();
      result
        ..kind = ExpressionNodeKind.group
        ..group = _parseExpression(lexer, true, depth + 1);
      if (lexer.current != ')') {
        throw lexer.error('Found ${lexer.current} expecting a ")"');
      }
      result.end = lexer.currentLocation.copy();
      lexer.next();
    } else {
      if (!lexer.isToken() && !lexer.current!.startsWith('`')) {
        throw lexer.error('Found ${lexer.current} expecting a token name');
      }
      result.end = lexer.currentLocation.copy();
      if (lexer.isFixedName()) {
        result.name = lexer.readFixedName('Path Name');
      } else {
        result.name = lexer.take();
      }
      if (!result.checkName()) {
        throw lexer.error('Found ${result.name} expecting a valid token name');
      }
      if (lexer.current == '(') {
        var f = FpFunction.fromCode(result.name!);
        FunctionDetails? details;
        if (f == null) {
          if (fpContext.hostServices != null) {
            details =
                fpContext.hostServices!.resolveFunction(this, result.name!);
          }
          if (details == null && !allowUnknownFunctions) {
            throw lexer
                .error('The name ${result.name} is not a known function name');
          }
          f = FpFunction.Custom;
        }
        result
          ..kind = ExpressionNodeKind.function
          ..function = f;
        lexer.next();
        while (lexer.current != ')') {
          result.parameters.add(_parseExpression(lexer, true, depth + 1));
          if (lexer.current == ',') {
            lexer.next();
          } else if (lexer.current != ')') {
            throw lexer.error(
              'The token ${lexer.current} is not expected here - '
              'either a "," or a ")" expected',
            );
          }
        }
        lexer.next();
        _checkParameters(lexer, c, result, details);
      } else {
        result.kind = ExpressionNodeKind.name;
      }
    }

    var focus = result;
    if (lexer.current == '[') {
      // The indexer starts at its '[' and ends at its ']'.
      final item = ExpressionNode(lexer.nextId().toString())
        ..kind = ExpressionNodeKind.function
        ..function = FpFunction.Item
        ..start = lexer.currentStartLocation.copy();
      lexer.next();
      item.parameters.add(_parseExpression(lexer, true, depth + 1));
      if (lexer.current != ']') {
        throw lexer.error(
          'The token ${lexer.current} is not expected here - a "]" expected',
        );
      }
      item.end = lexer.currentLocation.copy();
      lexer.next();
      result.inner = item;
      focus = item;
    }
    if (lexer.current == '.') {
      lexer.next();
      focus.inner = _parseExpression(lexer, false, depth + 1);
    }
    if (wrapper != null && proximal && lexer.isOp()) {
      // A sign applies to its operand, not to the operators after it:
      // -1 + 2 is (-1) + 2, not -(1 + 2). The sign and its operand become
      // one group before the operators are read, so that their precedence
      // can't take it apart.
      wrapper.opNext = result;
      result.proximal = false;
      final group = _newGroup(lexer, wrapper)
        ..start = wrapper.start
        ..end = result.end;
      result = group;
      wrapper = null;
    }
    result.proximal = proximal;
    if (proximal) {
      // The operators apply to the whole expression so far, not to an
      // indexer on it (name[0].family = 'x').
      focus = result;
      var operators = 0;
      while (lexer.isOp()) {
        if (++operators > maxOperatorChain) {
          // A chain of operators is parsed in a loop, not nested, so
          // maxParseDepth does not limit it; checking, printing and
          // evaluating it recurse along it, and a very long one
          // (1 + 1 + 1 + ...) overflows the stack.
          throw lexer.error(
            'The expression has too many operators in a row (more than '
            '$maxOperatorChain)',
          );
        }
        focus
          ..operation = FpOperation.fromCode(lexer.current)
          ..opStart = lexer.currentStartLocation.copy()
          ..opEnd = lexer.currentLocation.copy();
        lexer.next();
        focus.opNext = _parseExpression(lexer, false, depth + 1);
        focus = focus.opNext!;
      }
      result = _organisePrecedence(lexer, result);
    }
    if (wrapper != null) {
      wrapper.opNext = result;
      result.proximal = false;
      result = wrapper;
      if (!proximal) {
        // The operand of another operator (5 * -2): the sign and its
        // operand stay one value, or the precedence would make it
        // 5 * 0 - 2.
        final group = _newGroup(lexer, wrapper)
          ..start = wrapper.start
          ..end = wrapper.opNext!.end;
        result = group;
      }
    }
    return result;
  }

  static const List<String> _calendarUnits = [
    'year',
    'years',
    'month',
    'months',
    'week',
    'weeks',
    'day',
    'days',
    'hour',
    'hours',
    'minute',
    'minutes',
    'second',
    'seconds',
    'millisecond',
    'milliseconds',
  ];

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.organisePrecedence: implies is
  /// last, and left as the chain it is.
  ExpressionNode _organisePrecedence(FHIRLexer lexer, ExpressionNode node) {
    var n = node;
    for (final ops in const [
      {
        FpOperation.Times,
        FpOperation.DivideBy,
        FpOperation.Div,
        FpOperation.Mod,
      },
      {FpOperation.Plus, FpOperation.Minus, FpOperation.Concatenate},
      {FpOperation.Is, FpOperation.As},
      {FpOperation.Union},
      {
        FpOperation.LessThan,
        FpOperation.Greater,
        FpOperation.LessOrEqual,
        FpOperation.GreaterOrEqual,
      },
      {
        FpOperation.Equals,
        FpOperation.Equivalent,
        FpOperation.NotEquals,
        FpOperation.NotEquivalent,
      },
      {FpOperation.In, FpOperation.Contains, FpOperation.MemberOf},
      {FpOperation.And},
      {FpOperation.Xor, FpOperation.Or},
    ]) {
      n = _gatherPrecedence(lexer, n, ops);
    }
    return n;
  }

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.gatherPrecedence, as written.
  ExpressionNode _gatherPrecedence(
    FHIRLexer lexer,
    ExpressionNode oldStart,
    Set<FpOperation> ops,
  ) {
    assert(oldStart.proximal, 'Start must be proximal');
    var start = oldStart;

    // is there anything to do?
    var work = false;
    var focus = start.opNext;
    if (ops.contains(start.operation)) {
      while (focus != null && focus.operation != null) {
        work = work || !ops.contains(focus.operation);
        focus = focus.opNext;
      }
    } else {
      while (focus != null && focus.operation != null) {
        work = work || ops.contains(focus.operation);
        focus = focus.opNext;
      }
    }
    if (!work) {
      return start;
    }

    // entry point: tricky
    ExpressionNode group;
    if (ops.contains(start.operation)) {
      group = _newGroup(lexer, start)..proximal = true;
      focus = start;
      start = group;
    } else {
      var node = start;
      focus = node.opNext;
      while (!ops.contains(focus!.operation)) {
        node = focus;
        focus = focus.opNext;
      }
      group = _newGroup(lexer, focus);
      node.opNext = group;
    }

    // now, at this point:
    //   group is the group we are adding to, it already has a .group
    //   property filled out.
    //   focus points at the group.group
    do {
      // run until we find the end of the sequence
      while (ops.contains(focus!.operation)) {
        focus = focus.opNext;
      }
      if (focus.operation != null) {
        group
          ..operation = focus.operation
          ..opNext = focus.opNext
          ..opStart = focus.opStart
          ..opEnd = focus.opEnd;
        focus
          ..operation = null
          ..opNext = null;
        // now look for another sequence, and start it
        var node = group;
        focus = group.opNext;
        if (focus != null) {
          while (focus != null && !ops.contains(focus.operation)) {
            node = focus;
            focus = focus.opNext;
          }
          if (focus != null) {
            group = _newGroup(lexer, focus);
            node.opNext = group;
          }
        }
      }
    } while (focus != null && focus.operation != null);
    return start;
  }

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.newGroup.
  ExpressionNode _newGroup(FHIRLexer lexer, ExpressionNode next) {
    next.proximal = true;
    return ExpressionNode(lexer.nextId().toString())
      ..kind = ExpressionNodeKind.group
      ..group = next;
  }

  ///
  /// ***************************************
  /// CORE EVALUATION METHODS
  /// ***************************************
  ///
  /// Whether [node] calls resolve() anywhere: only then are the holders of
  /// children noted (ResourceHolders.noting). Read afresh each evaluation:
  /// a parsed tree's fields are public and may be changed between runs.
  /// Walked with a list, not by recursion: an operator chain links its
  /// terms one after another through opNext, and recursion overflowed the
  /// stack at 4,500 terms that evaluation itself handles.
  bool _callsResolve(ExpressionNode node) {
    final pending = <ExpressionNode>[node];
    while (pending.isNotEmpty) {
      final n = pending.removeLast();
      if (n.function == FpFunction.Resolve) return true;
      pending.addAll(n.parameters);
      for (final next in [n.inner, n.group, n.opNext]) {
        if (next != null) pending.add(next);
      }
    }
    return false;
  }

  /// Evaluation with base and ExpressionNode
  Future<List<FhirNode>> evaluate(FhirNode? base, ExpressionNode node) async {
    final list = <FhirNode>[];
    if (base != null) {
      list.add(base);
    }
    fpLog.clear();
    final context = ExecutionContext(
      // FhirNode.isResource — the contract's equivalent of the Java
      // reference's Base.isResource().
      focusResource: base != null && base.isResource ? base : null,
      rootResource: base != null && base.isResource ? base : null,
      context: base,
      thisItem: base,
    );
    context.holders.noting = _callsResolve(node);
    return _limited(context, () => execute(context, list, node, true));
  }

  // Evaluation with base and FHIRPath expression (String)
  Future<List<FhirNode>> evaluateFromPath(FhirNode? base, String path) async {
    final node = parse(path); // Assume `parse` is implemented
    return evaluate(base, node);
  }

  Future<String> evaluateToString(
    Object appInfo,
    FhirNode? focusResource,
    FhirNode? rootResource,
    FhirNode base,
    ExpressionNode node,
  ) async {
    final text = utilities.convertListToString(
      await evaluateWithContext(
        appInfo,
        focusResource,
        rootResource,
        base,
        node,
      ),
    );
    // As org.hl7.fhir.core 7.0.10 evaluateToString: the string the run
    // makes is limited as the strings it makes along the way are
    // (convertToString(items, maxStringLength)).
    final max = fpContext.maxStringLength;
    if (max > 0 && text.length > max) {
      throw fpContext.stringTooLong(null, max);
    }
    return text;
  }

  Future<bool> evaluateToBoolean(
    Object appInfo,
    FhirNode? focusResource,
    FhirNode? rootResource,
    FhirNode base,
    ExpressionNode node,
  ) async {
    return utilities.convertToBoolean(
      await evaluateWithContext(
        appInfo,
        focusResource,
        rootResource,
        base,
        node,
      ),
    );
  }

  // Evaluation with appContext and additional parameters
  Future<List<FhirNode>> evaluateWithContext(
    Object? appContext,
    FhirNode? focusResource,
    FhirNode? rootResource,
    FhirNode? base,
    ExpressionNode node, {
    Map<String, dynamic>? environment,
  }) async {
    final list = <FhirNode>[];
    if (base != null) {
      list.add(base);
    }
    fpLog.clear();
    final context = ExecutionContext(
      appInfo: appContext,
      focusResource: focusResource,
      rootResource: rootResource,
      context: base,
      thisItem: base,
    )..definedVariables = environment;
    context.holders.noting = _callsResolve(node);

    return _limited(context, () => execute(context, list, node, true));
  }

  // Evaluation with appContext and path (String)
  Future<List<FhirNode>> evaluateWithPath(
    Object? appContext,
    FhirNode? focusResource,
    FhirNode? rootResource,
    FhirNode? base,
    String path,
  ) async {
    final node = parse(path); // Assume `parse` is implemented
    return evaluateWithContext(
      appContext,
      focusResource,
      rootResource,
      base,
      node,
    );
  }

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.evaluateFunctionType: the
  /// parameters' types (each in the context its function gives it), then
  /// the type of the function's result. Functions Java does not have are
  /// marked with the specification rule they follow.
  Future<TypeDetails> evaluateFunctionType(
    ExecutionTypeContext context,
    TypeDetails? inFocus,
    ExpressionNode exp,
  ) async {
    // With no focus (a function at the start of a check() that has no
    // context) a function that never reads its input is typed, as in Java;
    // one that reads it is FHIRPATH_NO_FOCUS where Java would fail on the
    // missing value.
    late final focus = inFocus ??
        (throw fpContext.makeException(exp, 'FHIRPATH_NO_FOCUS', ['']));
    final f = exp.function;
    final paramTypes = <TypeDetails>[];
    if (f == FpFunction.Is || f == FpFunction.As || f == FpFunction.OfType) {
      paramTypes.add(
        TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_String]),
      );
    } else if (f == FpFunction.Repeat && exp.parameters.length == 1) {
      // As Java: grow the focus by what the parameter reaches until that
      // adds nothing. Java appends each round's types and compares the
      // first round's, so this does too.
      final base = TypeDetails.empty();
      var lFocus = inFocus;
      bool changed;
      do {
        await _evaluateParameters(context, lFocus, exp, paramTypes, true);
        changed = false;
        if (!base.contains(paramTypes[0])) {
          changed = true;
          base.addTypesFrom(paramTypes[0]);
          lFocus = base;
        }
      } while (changed);
      paramTypes
        ..clear()
        ..add(base);
    } else if (f == FpFunction.Iif) {
      await _evaluateIifParameters(context, focus, exp, paramTypes);
    } else if (f == FpFunction.Where ||
        f == FpFunction.Select ||
        f == FpFunction.Exists ||
        f == FpFunction.All ||
        f == FpFunction.AllTrue ||
        f == FpFunction.AnyTrue ||
        f == FpFunction.AllFalse ||
        f == FpFunction.AnyFalse) {
      await _evaluateParameters(
        context,
        focus.toSingleton(),
        exp,
        paramTypes,
        false,
      );
    } else {
      await _evaluateParameters(context, inFocus, exp, paramTypes, false);
    }

    TypeDetails single(String type) =>
        TypeDetails(CollectionStatus.singleton, [type]);
    TypeDetails boolean() => single(TypeDetails.FP_Boolean);
    final name = f?.toCode() ?? exp.name ?? '';
    Future<void> params(List<TypeDetails> typeSet) =>
        checkParamTypes(exp, name, paramTypes, typeSet);

    switch (f) {
      case FpFunction.Empty:
      case FpFunction.Not:
      case FpFunction.IsDistinct:
        return boolean();
      case FpFunction.Exists:
        await params([boolean()]);
        return boolean();
      case FpFunction.SubsetOf:
        await params([await _comparableTypes(focus.toUnordered())]);
        return boolean();
      case FpFunction.SupersetOf:
        await params([await _comparableTypes(focus)]);
        return boolean();
      case FpFunction.Distinct:
        return focus;
      case FpFunction.Count:
        return single(TypeDetails.FP_Integer);
      case FpFunction.Where:
        await params([boolean()]);
        // Where the focus is Reference and the parameter is `resolve() is
        // X`, the result's targets are X.
        if (focus.hasType('Reference')) {
          final p = exp.parameters.isEmpty ? null : exp.parameters.first;
          if (p != null &&
              p.kind == ExpressionNodeKind.function &&
              p.name == 'resolve' &&
              p.operation == FpOperation.Is &&
              p.opNext?.name != null) {
            final td = focus.copy();
            td.targets?.clear();
            td.addTarget(p.opNext!.name!);
            return td;
          }
        }
        return focus;
      case FpFunction.Select:
        return paramTypes[0];
      case FpFunction.All:
        await params([boolean()]);
        return boolean();
      case FpFunction.Repeat:
        return paramTypes[0];
      case FpFunction.Aggregate:
        return anything(focus.collectionStatus);
      case FpFunction.Item:
        checkOrdered(focus, 'item', exp);
        await params([single(TypeDetails.FP_Integer)]);
        return focus.toSingleton();
      case FpFunction.As:
      case FpFunction.OfType:
        await params([single(TypeDetails.FP_String)]);
        final td = single(await _checkType(focus, exp));
        if (td.typesHaveTargets()) td.addTargets(focus.getTargets());
        return td;
      case FpFunction.Type:
        var s = false;
        var c = false;
        for (final pt in focus.types) {
          s = s || pt.isSystemType();
          c = c || !pt.isSystemType();
        }
        if (s && c) {
          return TypeDetails(
            CollectionStatus.singleton,
            [TypeDetails.FP_SimpleTypeInfo, TypeDetails.FP_ClassInfo],
          );
        } else if (s) {
          return single(TypeDetails.FP_SimpleTypeInfo);
        } else {
          return single(TypeDetails.FP_ClassInfo);
        }
      case FpFunction.Is:
        await params([single(TypeDetails.FP_String)]);
        return boolean();
      case FpFunction.Single:
        return focus.toSingleton();
      case FpFunction.First:
      case FpFunction.Last:
        checkOrdered(focus, name, exp);
        return focus.toSingleton();
      case FpFunction.Tail:
        checkOrdered(focus, 'tail', exp);
        return focus;
      case FpFunction.Skip:
      case FpFunction.Take:
        checkOrdered(focus, name, exp);
        await params([single(TypeDetails.FP_Integer)]);
        return focus;
      case FpFunction.Union:
      case FpFunction.Combine:
        return focus.union(paramTypes[0]);
      case FpFunction.Intersect:
        return focus.intersect(paramTypes[0]);
      case FpFunction.Exclude:
        return focus;
      case FpFunction.Iif:
        final types = TypeDetails(null);
        checkSingleton(focus, 'iif', exp);
        await params([boolean()]);
        types.update(paramTypes[1]);
        if (paramTypes.length > 2) types.update(paramTypes[2]);
        return types;
      case FpFunction.Lower:
      case FpFunction.Upper:
        await checkContextString(focus, name, exp, true);
        return single(TypeDetails.FP_String);
      case FpFunction.ToChars:
        await checkContextString(focus, 'toChars', exp, true);
        return TypeDetails(CollectionStatus.ordered, [TypeDetails.FP_String]);
      case FpFunction.IndexOf:
        await checkContextString(focus, 'indexOf', exp, true);
        await params([single(TypeDetails.FP_String)]);
        return single(TypeDetails.FP_Integer);
      case FpFunction.LastIndexOf:
        await checkContextString(focus, 'lastIndexOf', exp, true);
        await params([single(TypeDetails.FP_String)]);
        return single(TypeDetails.FP_Integer);
      case FpFunction.Substring:
        await checkContextString(focus, 'subString', exp, true);
        await params([
          single(TypeDetails.FP_Integer),
          single(TypeDetails.FP_Integer),
        ]);
        return single(TypeDetails.FP_String);
      case FpFunction.StartsWith:
      case FpFunction.EndsWith:
      case FpFunction.Matches:
      case FpFunction.Contains:
        await checkContextString(focus, name, exp, true);
        await params([single(TypeDetails.FP_String)]);
        return boolean();
      case FpFunction.MatchesFull:
        await checkContextString(focus, 'matchesFull', exp, true);
        await params([
          single(TypeDetails.FP_String),
          single(TypeDetails.FP_String),
        ]);
        return boolean();
      case FpFunction.ReplaceMatches:
      case FpFunction.Replace:
        await checkContextString(focus, name, exp, true);
        await params([
          single(TypeDetails.FP_String),
          single(TypeDetails.FP_String),
        ]);
        return single(TypeDetails.FP_String);
      case FpFunction.Length:
        checkContextPrimitive(focus, 'length', false, exp);
        return single(TypeDetails.FP_Integer);
      case FpFunction.Children:
        return childTypes(focus, '*', exp);
      case FpFunction.Descendants:
        return childTypes(focus, '**', exp);
      case FpFunction.MemberOf:
        await checkContextCoded(focus, 'memberOf', exp);
        await params([single(TypeDetails.FP_String)]);
        return boolean();
      case FpFunction.Trace:
      case FpFunction.Check:
        await params([single(TypeDetails.FP_String)]);
        return focus;
      case FpFunction.DefineVariable:
        await params([
          TypeDetails(CollectionStatus.unordered, [TypeDetails.FP_String]),
        ]);
        // The variable's type, when its name is a constant.
        final p = exp.parameters.first;
        if (p.kind == ExpressionNodeKind.constant && p.constant != null) {
          final varName = p.constant!.primitiveValue;
          if (varName != null) {
            context.setDefinedVariable(
              varName,
              paramTypes.length > 1 ? paramTypes[1] : focus,
            );
          }
        }
        return focus;
      case FpFunction.Today:
      case FpFunction.Now:
        return single(TypeDetails.FP_DateTime);
      case FpFunction.TimeOfDay:
        // Not in Java. FHIRPath N1 5.9.2 timeOfDay() : Time.
        return single(TypeDetails.FP_Time);
      case FpFunction.Resolve:
        await checkContextReference(focus, 'resolve', exp);
        return TypeDetails(focus.collectionStatus, ['Resource']);
      case FpFunction.Extension:
        await params([single(TypeDetails.FP_String)]);
        final p = exp.parameters.first;
        if (p.kind == ExpressionNodeKind.constant && p.constant != null) {
          final url = p.constant!.primitiveValue ?? '';
          if (!url.isAbsoluteUrl() && focus.hasType('Extension')) {
            // A relative url names a part of a complex extension: the
            // `extension:<url>` slice of the extensions the focus is.
            final res = TypeDetails(CollectionStatus.ordered);
            for (final pt in focus.getProfiles('Extension')) {
              final hash = pt.indexOf('#');
              final extn = hash < 0 ? pt : pt.substring(0, hash);
              final subExtn = hash < 0 ? null : pt.substring(0, hash);
              final sd = await fpContext.worker.fetchTypeDefinitionByUrl(extn);
              if (sd == null) continue;
              final id = subExtn == null
                  ? 'Extension.extension:$url'
                  : '$subExtn.extension:$url';
              final hasElement = (sd
                          .getChildByName('snapshot')
                          ?.getChildrenByName('element') ??
                      const <FhirNode>[])
                  .any((e) => _nodeString(e, 'id') == id);
              if (hasElement) {
                res.addTypeWithProfile(
                  'Extension',
                  '${_nodeString(sd, 'url')}#$id',
                );
              }
            }
            if (!res.isEmpty()) return res;
          } else {
            final sdUrl = await _findExtensionDefinition(inFocus, url, exp);
            if (sdUrl != null) {
              return TypeDetails(CollectionStatus.ordered, [sdUrl]);
            }
          }
        }
        // Which extension isn't known, but they are extensions.
        return TypeDetails(CollectionStatus.ordered, ['Extension']);
      case FpFunction.AnyTrue:
      case FpFunction.AllTrue:
      case FpFunction.AnyFalse:
      case FpFunction.AllFalse:
      case FpFunction.HasValue:
      case FpFunction.HtmlChecks1:
      case FpFunction.HtmlChecks2:
      case FpFunction.Comparable:
        return boolean();
      case FpFunction.Encode:
      case FpFunction.Decode:
      case FpFunction.Escape:
      case FpFunction.Unescape:
      case FpFunction.Join:
        await params([single(TypeDetails.FP_String)]);
        return single(TypeDetails.FP_String);
      case FpFunction.Trim:
        return single(TypeDetails.FP_String);
      case FpFunction.Split:
        await params([single(TypeDetails.FP_String)]);
        return TypeDetails(CollectionStatus.ordered, [TypeDetails.FP_String]);
      case FpFunction.ToInteger:
        checkContextPrimitive(focus, 'toInteger', true, exp);
        return single(TypeDetails.FP_Integer);
      case FpFunction.ToDecimal:
        checkContextPrimitive(focus, 'toDecimal', true, exp);
        return single(TypeDetails.FP_Decimal);
      case FpFunction.ToString:
        checkContextPrimitive(focus, 'toString', true, exp);
        return single(TypeDetails.FP_String);
      case FpFunction.ToQuantity:
        checkContextPrimitive(focus, 'toQuantity', true, exp);
        await params([single(TypeDetails.FP_String)]);
        return single(TypeDetails.FP_Quantity);
      case FpFunction.ToBoolean:
        checkContextPrimitive(focus, 'toBoolean', false, exp);
        return boolean();
      case FpFunction.ToDate:
        checkContextPrimitive(focus, 'toDate', false, exp);
        await params([single(TypeDetails.FP_String)]);
        return single(TypeDetails.FP_DateTime);
      case FpFunction.ToDateTime:
        checkContextPrimitive(focus, 'ToDateTime', false, exp);
        await params([single(TypeDetails.FP_String)]);
        return single(TypeDetails.FP_DateTime);
      case FpFunction.ToTime:
        checkContextPrimitive(focus, 'ToTime', false, exp);
        return single(TypeDetails.FP_Time);
      case FpFunction.ConvertsToString:
        checkContextPrimitive(focus, name, true, exp);
        return boolean();
      case FpFunction.ConvertsToQuantity:
        checkContextPrimitive(focus, name, true, exp);
        await params([single(TypeDetails.FP_String)]);
        return boolean();
      case FpFunction.ConvertsToDateTime:
      case FpFunction.ConvertsToDate:
        checkContextPrimitive(focus, name, false, exp);
        await params([single(TypeDetails.FP_String)]);
        return boolean();
      case FpFunction.ConvertsToInteger:
      case FpFunction.ConvertsToDecimal:
      case FpFunction.ConvertsToTime:
      case FpFunction.ConvertsToBoolean:
        checkContextPrimitive(focus, name, false, exp);
        return boolean();
      case FpFunction.IsBoolean:
      case FpFunction.IsInteger:
      case FpFunction.IsString:
      case FpFunction.IsDecimal:
      case FpFunction.IsQuantity:
      case FpFunction.IsDateTime:
      case FpFunction.IsDate:
      case FpFunction.IsTime:
        // Not in Java: the older names of convertsToX(), which give a
        // Boolean (FHIRPath N1 5.5).
        checkContextPrimitive(focus, name, false, exp);
        return boolean();
      case FpFunction.ConformsTo:
        await params([single(TypeDetails.FP_String)]);
        return boolean();
      case FpFunction.Abs:
        _checkContextNumerical(focus, 'abs', exp);
        return TypeDetails(
          CollectionStatus.singleton,
          focus.getTypes().toList(),
        );
      case FpFunction.Sort:
        return TypeDetails(CollectionStatus.ordered, focus.getTypes().toList());
      case FpFunction.Coalesce:
        // FHIRPath 3.0 coalesce(value : collection, ...): the union of the
        // parameters' types (Java, case Coalesce).
        final types = TypeDetails(null);
        paramTypes.forEach(types.update);
        return types;
      case FpFunction.Truncate:
      case FpFunction.Floor:
      case FpFunction.Ceiling:
        _checkContextDecimal(focus, name, exp);
        return single(TypeDetails.FP_Integer);
      case FpFunction.Round:
        // round([precision]) : Decimal | Quantity (FHIRPath 3.0.0).
        _checkContextNumerical(focus, 'round', exp);
        if (paramTypes.isNotEmpty) {
          await params([single(TypeDetails.FP_Integer)]);
        }
        // A Quantity (or Age, Duration, ...) stays itself; anything else
        // rounds to a Decimal. Observation.value can be both.
        final quantities = [
          for (final t in focus.getTypes())
            if (_quantityTypeUris.contains(t)) t,
        ];
        return TypeDetails(CollectionStatus.singleton, [
          ...quantities,
          if (quantities.isEmpty || focus.getTypes().length > quantities.length)
            TypeDetails.FP_Decimal,
        ]);
      case FpFunction.Exp:
      case FpFunction.Ln:
      case FpFunction.Sqrt:
        _checkContextNumerical(focus, name, exp);
        return single(TypeDetails.FP_Decimal);
      case FpFunction.Log:
        _checkContextNumerical(focus, name, exp);
        await params([
          TypeDetails(
            CollectionStatus.singleton,
            TypeDetails.FP_NUMBERS.toList(),
          ),
        ]);
        return single(TypeDetails.FP_Decimal);
      case FpFunction.Power:
        _checkContextNumerical(focus, name, exp);
        await params([
          TypeDetails(
            CollectionStatus.singleton,
            TypeDetails.FP_NUMBERS.toList(),
          ),
        ]);
        return TypeDetails(
          CollectionStatus.singleton,
          focus.getTypes().toList(),
        );
      case FpFunction.Sum:
        // Not in Java. FHIRPath 3.0 sum(): the sum of the numbers (or
        // quantities) in the input, of their type.
        _checkContextNumerical(focus, 'sum', exp);
        return TypeDetails(
          CollectionStatus.singleton,
          focus.getTypes().toList(),
        );
      case FpFunction.LowBoundary:
      case FpFunction.HighBoundary:
        _checkContextContinuous(focus, name, exp, true);
        if (paramTypes.isNotEmpty) {
          await params([single(TypeDetails.FP_Integer)]);
        }
        if (focus.hasType('date') ||
            focus.hasType('datetime') ||
            focus.hasType('instant')) {
          return TypeDetails(
            CollectionStatus.singleton,
            [TypeDetails.FP_Decimal, TypeDetails.FP_DateTime],
          );
        } else if (focus.hasType('time')) {
          return single(TypeDetails.FP_Time);
        } else if (focus.hasType('decimal') || focus.hasType('integer')) {
          return single(TypeDetails.FP_Decimal);
        } else {
          return single(TypeDetails.FP_DateTime);
        }
      case FpFunction.Precision:
        _checkContextContinuous(focus, name, exp, false);
        return single(TypeDetails.FP_Integer);
      case FpFunction.HasTemplateIdOf:
        await params([single(TypeDetails.FP_String)]);
        return boolean();
      // org.hl7.fhir.core master FHIRPathEngine.evaluateFunctionType, the
      // document functions (see DocumentFunctions).
      case FpFunction.Section:
      case FpFunction.Entry:
      case FpFunction.EntryIn:
        await params([
          if (f != FpFunction.EntryIn) single(TypeDetails.FP_String),
          single(TypeDetails.FP_String),
          single(TypeDetails.FP_Integer),
          TypeDetails(
            CollectionStatus.singleton,
            [TypeDetails.FP_Integer, TypeDetails.FP_String],
          ),
        ]);
        return TypeDetails(CollectionStatus.ordered, [
          if (f == FpFunction.Section)
            '${TypeDetails.FHIR_NS}Composition#Composition.section'
          else
            'Resource',
        ]);
      case FpFunction.Resources:
      case FpFunction.ResourcesIn:
        final typeIndex = f == FpFunction.Resources ? 2 : 1;
        await params([
          for (var i = 0; i <= typeIndex; i++) single(TypeDetails.FP_String),
        ]);
        return TypeDetails(
          CollectionStatus.ordered,
          [await _documentResourceType(exp, typeIndex)],
        );
      case FpFunction.SameSubject:
      case FpFunction.IsKnown:
      case FpFunction.HasData:
        return boolean();
      case FpFunction.HasCoding:
        await params([
          single(TypeDetails.FP_String),
          single(TypeDetails.FP_String),
          single(TypeDetails.FP_String),
        ]);
        if (!focus.hasNoTypes() &&
            !await focus.hasTypeFromWorker(fpContext.worker, ['Coding']) &&
            !await focus
                .hasTypeFromWorker(fpContext.worker, ['CodeableConcept'])) {
          throw fpContext.makeException(
            exp,
            'FHIRPATH_DOC_CODING_ONLY',
            [name, focus.describe()],
          );
        }
        return boolean();
      case FpFunction.Custom:
        // A host that does not know the function answers null: the same
        // error as no host.
        final checked = fpContext.hostServices?.checkFunction(
          this,
          context.appInfo,
          exp.name ?? 'custom',
          focus,
          paramTypes,
        );
        if (checked == null) {
          throw fpContext.makeException(
            exp,
            'FHIRPATH_NO_HOST_SERVICES',
            ['Custom Function'],
          );
        }
        return checked;
      case null:
        throw ArgumentError('not Implemented yet');
    }
  }

  ///
  /// ***************************************
  /// CORE EXECUTION FUNCTIONS
  /// ***************************************
  ///
  /// Core method to execute evaluation logic
  Future<List<FhirNode>> execute(
    ExecutionContext inContext,
    List<FhirNode> focus,
    ExpressionNode exp,
    bool atEntry,
  ) async {
    // org.hl7.fhir.core 7.0.10 FHIRPathEngine.execute checks the run's
    // budget as each expression starts and ends.
    fpContext.checkLimits(exp, null, limits: inContext.limits);
    // Acquire context for special variables ($this, $total, $index, etc.)
    var context = contextForParameter(inContext);

    // This will hold the evaluated results for the current node
    var work = <FhirNode>[];

    // Main switch to evaluate this node based on its kind
    switch (exp.kind) {
      case ExpressionNodeKind.unary:
        // A sign is 0 - x or 0 + x (org.hl7.fhir.core 7.0.10
        // FHIRPathEngine.execute, case Unary: an IntegerType(0), System, and
        // its operator chain). Its operand never carries operators: the
        // parser groups a sign and its operand before reading them.
        final operand = await execute(context, focus, exp.opNext!, true);
        work = await operations.operate(
          context,
          [fpContext.factory.integer(0)],
          exp.operation,
          operand,
          exp,
        );
        // The sign is applied: there is no operator chain to run.
        fpContext.checkLimits(exp, work, limits: inContext.limits);
        return work;

      case ExpressionNodeKind.name:
        // Handle a named reference
        if (atEntry && exp.name == r'$this') {
          work.add(context.thisItem!);
        } else if (atEntry && exp.name == r'$total') {
          work.addAll(context.total ?? []);
        } else if (atEntry && exp.name == r'$index') {
          work.add(
            fpContext.factory.integer(context.index),
          );
        } else {
          for (final item in focus) {
            final outcome =
                await executeForItem(context, item, exp, atEntry: true);

            work.addAll(outcome);
          }
        }

      case ExpressionNodeKind.function:
        // Evaluate a function call
        work.addAll(await functions.evaluateFunction(context, focus, exp));

      case ExpressionNodeKind.constant:
        // Evaluate a literal constant
        final constants = functions.resolveConstantWithBase(
          context,
          exp.constant,
          false,
          exp,
          true,
        );

        work.addAll(constants);

      case ExpressionNodeKind.group:
        // Evaluate the sub-expression inside the group
        work.addAll(await execute(context, focus, exp.group!, atEntry));

      case null:
        // No node kind: do nothing or throw
        break;
    }

    // If there's an inner expression (dot or bracket indexing), evaluate that
    // next
    if (exp.inner != null) {
      work = await execute(context, work, exp.inner!, false);
    }

    // If the node is proximal and has an operation, evaluate the chain of
    // operations
    if (exp.proximal && exp.operation != null) {
      var next = exp.opNext;
      var last = exp;

      while (next != null) {
        // If there's no operation on 'last', we've exhausted the chain
        if (last.operation == null) {
          break;
        }

        // Re-fetch context for each operation
        context = contextForParameter(inContext);

        // Optional pre-operation logic
        var work2 = operations.preOperate(work, last.operation, exp);

        if (work2 != null) {
          // If preOperate returns a value, use it
          work = work2;
        } else if (last.operation == FpOperation.Is ||
            last.operation == FpOperation.As) {
          // Evaluate a type check or cast
          work2 = await executeContextTypeName(context, focus, next, false);
          work = await operations.operate(
            context,
            work,
            last.operation,
            work2,
            last,
          );
        } else {
          // Evaluate the 'next' node, then apply the operation

          work2 = await execute(context, focus, next, true);
          work = await operations.operate(
            context,
            work,
            last.operation,
            work2,
            last,
          );
        }

        // Move on to the next operation
        last = next;
        next = next.opNext;
      }
    }

    fpContext.checkLimits(exp, work, limits: inContext.limits);
    return work;
  }

  Future<List<FhirNode>> executeForItem(
    ExecutionContext context,
    FhirNode item,
    ExpressionNode exp, {
    required bool atEntry,
  }) async {
    final result = <FhirNode>[];
    // Step 1: Resolve constants if at entry
    if (atEntry && context.appInfo != null && fpContext.hostServices != null) {
      final temp = fpContext.hostServices!
              .resolveConstant(this, context.appInfo, exp.name, true, false) ??
          const <FhirNode>[];

      if (temp.isNotEmpty) {
        result.addAll(temp);
        return result;
      }
    }

    // Step 2: Special case for type checks
    if (atEntry &&
        exp.name != null &&
        exp.name!.isNotEmpty &&
        exp.name![0].toUpperCase() == exp.name![0]) {
      // Handle constant items
      if (item.isPrimitive) {
        final itemType = item.fhirType;

        if (itemType == exp.name) {
          result.add(item);
          return result;
        }
      }

      // Handle resources: match when the item's type is, or descends from,
      // the named type (the logical-model case falls out of the identity check
      // inside isSubtypeOf).
      if (await fpContext.worker.isSubtypeOf(item.fhirType, exp.name!)) {
        result.add(item);
      }
    } else {
      // Step 3: Default case - Get children by name
      getChildrenByName(item, exp.name!, result, holders: context.holders);
    }

    // Step 4: Fallback to resolve constants if result is empty
    if (atEntry &&
        context.appInfo != null &&
        fpContext.hostServices != null &&
        result.isEmpty) {
      result.addAll(
        fpContext.hostServices!.resolveConstant(
              this,
              context.appInfo,
              exp.name,
              false,
              false,
            ) ??
            const <FhirNode>[],
      );
    }
    return result;
  }

  Future<TypeDetails> executeType(
    dynamic contextOrType, // Can be String or ExecutionTypeContext
    dynamic focusOrExp, // Can be TypeDetails or ExpressionNode
    ExpressionNode exp,
    bool atEntry, {
    bool canBeNone = false,
  }) async {
    // Determine whether the first parameter is a String or ExecutionTypeContext
    if (contextOrType is String && focusOrExp is ExpressionNode) {
      return _executeTypeOfName(
        contextOrType,
        focusOrExp,
        atEntry,
        null,
        null,
      );
    } else if (contextOrType is ExecutionTypeContext &&
        focusOrExp is TypeDetails?) {
      // org.hl7.fhir.core 7.0.10 FHIRPathEngine.executeType(
      // ExecutionTypeContext, TypeDetails, ExpressionNode, ..., atEntry,
      // canBeNone, container).
      final inContext = contextOrType;
      var context = typeContextForParameter(inContext);
      final focus = focusOrExp;
      var result = TypeDetails(null);

      switch (exp.kind) {
        case ExpressionNodeKind.name:
          if (atEntry && exp.name == r'$this') {
            if (context.thisItem == null) {
              throw fpContext.makeException(exp, 'FHIRPATH_NO_THIS', ['']);
            }
            result.update(context.thisItem!);
          } else if (atEntry && exp.name == r'$total') {
            result.update(anything(CollectionStatus.unordered));
          } else if (atEntry && exp.name == r'$index') {
            result.addType(TypeDetails.FP_Integer);
          } else if (atEntry && focus == null) {
            result.update(executeContextType(context, exp.name!, exp, false));
          } else {
            // Each type NAME of the focus, through executeType(String, ...).
            for (final s in focus?.getTypes() ?? const <String>{}) {
              result.update(
                await _executeTypeOfName(s, exp, atEntry, focus, inContext),
              );
            }
            if (result.hasNoTypes() && !canBeNone) {
              throw fpContext.makeException(exp, 'FHIRPATH_UNKNOWN_NAME', [
                exp.name ?? '',
                focus?.describe() ?? '',
              ]);
            }
          }

        case ExpressionNodeKind.function:
          // Java (executeType, case Function) calls evaluateFunctionType
          // even with no focus: today() needs none.
          result.update(await evaluateFunctionType(context, focus, exp));

        case ExpressionNodeKind.unary:
          result
            ..addType(TypeDetails.FP_Integer)
            ..addType(TypeDetails.FP_Decimal)
            ..addType(TypeDetails.FP_Quantity);

        case ExpressionNodeKind.constant:
          result.update(resolveConstantType(context, exp.constant, exp, true));

        case ExpressionNodeKind.group:
          result.update(
            await executeType(
              context,
              focus,
              exp.group!,
              atEntry,
              canBeNone: canBeNone,
            ),
          );
        case null:
          throw ArgumentError('Invalid arguments passed to executeType');
      }

      exp.types = result;

      if (exp.inner != null) {
        result = await executeType(context, result, exp.inner!, false);
      }

      if (exp.proximal && exp.operation != null) {
        var next = exp.opNext;
        var last = exp;
        // Type guards: in a chain of and / or / implies, an operand only
        // matters for some of the types $this might have (e.g. `$this is
        // dateTime implies ...`), so it is checked against those only.
        final guardSubject = _isLogicalOperation(exp.operation!)
            ? _typeGuardSubject(inContext)
            : null;
        var guard = guardSubject == null
            ? null
            : await _typeGuardForOperand(exp, guardSubject, focus);
        while (next != null) {
          context = typeContextForParameter(inContext);
          TypeDetails work;
          if (last.operation == FpOperation.Is ||
              last.operation == FpOperation.As) {
            work = executeTypeContextTypeName(context, focus, next, atEntry);
          } else {
            final narrowed = guardSubject == null
                ? null
                : _narrowedTypesForOperand(last.operation!, guard);
            if (narrowed == null) {
              work = await executeType(
                context,
                focus,
                next,
                atEntry,
                canBeNone: canBeNone,
              );
            } else if (narrowed.isEmpty) {
              // The operand can't affect the outcome for any type $this
              // might have, so it is not type checked.
              work = TypeDetails(
                CollectionStatus.singleton,
                [TypeDetails.FP_Boolean],
              );
            } else {
              final nThis = _narrowTypes(context.thisItem!, narrowed);
              work = await executeType(
                changeThisTypeContext(context, nThis),
                _isSameTypes(focus, context.thisItem) ? nThis : focus,
                next,
                atEntry,
                canBeNone: canBeNone,
              );
            }
          }
          result = await operateTypes(result, last.operation!, work, last);
          if (guardSubject != null) {
            guard = _combineTypeGuards(
              last.operation!,
              guard,
              await _typeGuardForOperand(next, guardSubject, focus),
              guardSubject,
            );
          }
          last = next;
          next = next.opNext;
        }
        exp.opTypes = result;
      }
      return result;
    } else {
      throw ArgumentError('Invalid arguments passed to executeType');
    }
  }

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.executeType(String type,
  /// ExpressionNode exp, boolean atEntry, TypeDetails focus, ...): the types
  /// of the name [exp] on one type of the focus.
  Future<TypeDetails> _executeTypeOfName(
    String type,
    ExpressionNode exp,
    bool atEntry,
    TypeDetails? focus,
    ExecutionTypeContext? inContext,
  ) async {
    final name = exp.name!;
    final host = fpContext.hostServices;
    final appInfo = inContext?.appInfo;
    // A name the host knows as a constant, asked before the model when
    // checkWithHostServicesBeforeHand is set (Java
    // FHIRPathConstantEvaluationMode.IMPLICIT_BEFORE).
    if (atEntry &&
        appInfo != null &&
        host != null &&
        checkWithHostServicesBeforeHand) {
      final td = host.resolveConstantType(this, appInfo, name, false);
      if (td != null && !td.hasNoTypes()) return td;
    }
    // Special case for start up: the context type's own name, or the name
    // of a type it descends from (Patient.name, Resource.id).
    if (atEntry &&
        name.isNotEmpty &&
        name[0].isUpperCase() &&
        (type.hashTail() == name || await _isAncestor(type, name))) {
      return TypeDetails(CollectionStatus.singleton, [type]);
    }
    final result = TypeDetails(focus?.collectionStatus);
    await fpContext.worker.getChildTypesByName(
      type,
      name,
      result,
      exp,
      allowPolymorphicNames: fpContext.allowPolymorphicNames,
      focus: focus,
    );
    // No match in the model: maybe a constant the host knows (Java
    // FHIRPathConstantEvaluationMode.IMPLICIT_AFTER).
    if (atEntry && appInfo != null && host != null && result.hasNoTypes()) {
      final td = host.resolveConstantType(this, appInfo, name, false);
      if (td != null && !td.hasNoTypes()) return td;
    }
    return result;
  }

  /// Java FHIRPathEngine.isAncestor(wanted, stated): whether the type
  /// [wanted] is, or descends from, the type named [stated]. [wanted] may
  /// be an element of a type (`.../Patient#Patient.contact`): Java's
  /// fetchTypeDefinition drops the fragment (BaseWorkerContext.java line
  /// 2902), so the walk starts at the type that holds the element.
  Future<bool> _isAncestor(String wanted, String stated) async {
    try {
      var sd = await _typeDefinition(wanted);
      final seen = <String>{};
      while (sd != null) {
        final type = _nodeString(sd, 'type') ?? '';
        // StructureDefinition.getTypeName: the type's tail.
        final typeName = type.contains('/')
            ? type.substring(type.lastIndexOf('/') + 1)
            : type;
        if (stated == typeName) return true;
        final base = _nodeString(sd, 'baseDefinition');
        if (base == null || !seen.add(base)) return false;
        sd = await fpContext.worker.fetchTypeDefinitionByUrl(base);
      }
      return false;
    } on Exception {
      return false;
    }
  }

  TypeDetails executeContextType(
    ExecutionTypeContext context,
    String name,
    ExpressionNode expr,
    bool explicitConstant,
  ) {
    // A host that does not know the name answers null: the same error as
    // no host.
    final td = fpContext.hostServices
        ?.resolveConstantType(this, context.appInfo, name, explicitConstant);
    if (td == null) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_NO_HOST_SERVICES',
        ['Context Reference'],
      );
    }
    return td;
  }

  Future<List<FhirNode>> executeContextTypeName(
    ExecutionContext context,
    List<FhirNode> focus,
    ExpressionNode next,
    bool atEntry,
  ) async {
    final result = <FhirNode>[];

    if (next.inner != null) {
      // Handle inner nodes by constructing the fully qualified name
      result.add(
        fpContext.factory.string(
          '${next.name}.${next.inner!.name}',
        ),
      );
    } else if (next.name != null) {
      // Handle nodes with a name
      result.add(fpContext.factory.string(next.name));
    } else if (next.kind == ExpressionNodeKind.group) {
      // Process group nodes recursively

      result.addAll(await execute(context, focus, next.group!, atEntry));
    }

    return result;
  }

  TypeDetails executeTypeContextTypeName(
    ExecutionTypeContext context,
    TypeDetails? focus,
    ExpressionNode exp,
    bool atEntry,
  ) {
    return TypeDetails(
      CollectionStatus.singleton,
      exp.name == null ? <String>[] : [exp.name!],
    );
  }

  /// Static type-analysis entry point. [structureDefinition], when supplied,
  /// must be a `StructureDefinition` resource node of the bound FHIR model;
  /// the engine reads only its canonical `url` and passes it opaquely to the
  /// worker's type queries.
  Future<TypeDetails> check(
    Object appContext, {
    String? resourceType,
    FhirNode? structureDefinition,
    String? context,
    ExpressionNode? expressionNode,
    String? expressionString,
  }) async {
    if (expressionString != null && resourceType != null && context != null) {
      // Case 4: resourceType, context, and expressionString provided
      return check(
        appContext,
        resourceType: resourceType,
        context: context,
        expressionNode: parse(expressionString),
      );
    } else if (structureDefinition != null && expressionNode != null) {
      if (context != null) {
        // Case 2: structureDefinition, context, and expressionNode provided
        TypeDetails types;
        if (!context.contains('.')) {
          types = TypeDetails(
            CollectionStatus.singleton,
            [_sdUrl(structureDefinition)],
          );
        } else {
          final resolved = await fpContext.worker.resolveContextTypeDetails(
            structureDefinition,
            context,
            _sdUrl(structureDefinition),
            expressionNode,
          );
          if (resolved == null) {
            throw fpContext.makeException(
              expressionNode,
              'FHIRPATH_UNKNOWN_CONTEXT_ELEMENT',
              [context],
            );
          }
          types = resolved;
        }
        return executeType(
          ExecutionTypeContext(
            appContext,
            _sdUrl(structureDefinition),
            types,
            types,
          ),
          types,
          expressionNode,
          true,
        );
      } else {
        // Case 3: structureDefinition and expressionNode provided
        return executeType(
          ExecutionTypeContext(
            appContext,
            _sdUrl(structureDefinition),
            null,
            null,
          ),
          null,
          expressionNode,
          true,
        );
      }
    } else if (resourceType != null &&
        context != null &&
        expressionNode != null) {
      // Case 1: resourceType, context, and expressionNode provided
      TypeDetails? types;
      // As Java's check() (org.hl7.fhir.core 7.0.10 FHIRPathEngine.java
      // lines 525-560).
      if (!context.contains('.')) {
        final sd = await _typeDefinition(context);
        if (sd == null) {
          throw fpContext.makeException(
            expressionNode,
            'FHIRPATH_UNKNOWN_CONTEXT',
            [context],
          );
        }
        types = TypeDetails(
          CollectionStatus.singleton,
          [_nodeString(sd, 'url') ?? context],
        );
      } else {
        var ctxt = context.substring(0, context.indexOf('.'));
        if (resourceType.isAbsoluteUrl()) ctxt = resourceType;
        final sd = await _findType(ctxt);
        if (sd == null) {
          throw fpContext.makeException(
            expressionNode,
            'FHIRPATH_UNKNOWN_CONTEXT',
            [context],
          );
        }
        final resolved = await fpContext.worker.resolveContextTypeDetails(
          sd,
          context,
          ctxt,
          expressionNode,
        );
        if (resolved == null) {
          throw fpContext.makeException(
            expressionNode,
            'FHIRPATH_UNKNOWN_CONTEXT_ELEMENT',
            [context],
          );
        }
        types = resolved;
      }
      return executeType(
        ExecutionTypeContext(appContext, resourceType, types, types),
        types,
        expressionNode,
        true,
      );
    } else {
      throw ArgumentError(
        'Insufficient or incorrect arguments provided to the check method.',
      );
    }
  }

  TypeDetails resolveConstantType(
    ExecutionTypeContext context,
    dynamic constant,
    ExpressionNode expr,
    bool explicitConstant,
  ) {
    if (constant is FhirNode && constant.fhirType == 'boolean') {
      return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_Boolean]);
    } else if (constant is FhirNode && constant.fhirType == 'integer') {
      return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_Integer]);
    } else if (constant is FhirNode && constant.fhirType == 'decimal') {
      return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_Decimal]);
    } else if (constant is FhirNode && constant.fhirType == 'Quantity') {
      return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_Quantity]);
    } else if (constant is FHIRConstant) {
      return resolveConstantType(
        context,
        constant.value,
        expr,
        explicitConstant,
      );
    } else if (constant == null) {
      return TypeDetails(CollectionStatus.singleton);
    } else if (constant is String) {
      return resolveStringConstantType(
        context,
        constant,
        expr,
        explicitConstant,
      );
    } else {
      return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_String]);
    }
  }

  TypeDetails resolveStringConstantType(
    ExecutionTypeContext context,
    String s,
    ExpressionNode expr,
    bool explicitConstant,
  ) {
    if (s.startsWith('@')) {
      if (s.startsWith('@T')) {
        return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_Time]);
      } else {
        return TypeDetails(
          CollectionStatus.singleton,
          [TypeDetails.FP_DateTime],
        );
      }
    } else if (s == '%sct' ||
        s == '%loinc' ||
        s == '%ucum' ||
        s == '%map-codes' ||
        s == '%us-zip' ||
        s.startsWith('%`vs-') ||
        s.startsWith('%`cs-') ||
        s.startsWith('%`ext-')) {
      return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_String]);
    } else if (s == '%resource') {
      if (context.resource == null) {
        throw fpContext.makeException(
          expr,
          'FHIRPATH_CANNOT_USE',
          ['%resource', 'no focus resource'],
        );
      }
      return TypeDetails(
        CollectionStatus.singleton,
        context.resource == null ? <String>[] : [context.resource!],
      );
    } else if (s == '%rootResource') {
      if (context.resource == null) {
        throw fpContext.makeException(
          expr,
          'FHIRPATH_CANNOT_USE',
          [
            '%rootResource',
            'no focus resource',
          ],
        );
      }
      return TypeDetails(
        CollectionStatus.singleton,
        context.resource == null ? <String>[] : [context.resource!],
      );
    } else if (s == '%context') {
      return context.context!;
    } else {
      return resolveVariableOrHostService(context, s, expr, explicitConstant);
    }
  }

  TypeDetails resolveVariableOrHostService(
    ExecutionTypeContext context,
    String s,
    ExpressionNode expr,
    bool explicitConstant,
  ) {
    final varName = s.substring(1);
    if (context.hasDefinedVariable(varName)) {
      return context.getDefinedVariable(varName)!;
    }
    // A host that does not know the name answers null: the same unknown
    // constant as no host.
    final td = fpContext.hostServices
        ?.resolveConstantType(this, context.appInfo, s, explicitConstant);
    if (td == null) {
      throw fpContext.makeException(expr, 'FHIRPATH_UNKNOWN_CONSTANT', [s]);
    }
    return td;
  }

  Future<TypeDetails> childTypes(
    TypeDetails focus,
    String mask,
    ExpressionNode expr,
  ) async {
    final result = TypeDetails(CollectionStatus.unordered);
    for (final f in focus.getTypes()) {
      await fpContext.worker.getChildTypesByName(
        f,
        mask,
        result,
        expr,
        allowPolymorphicNames: fpContext.allowPolymorphicNames,
      );
    }
    return result;
  }

  TypeDetails anything(CollectionStatus? status) {
    return TypeDetails(status, fpContext.allTypeNames.toList());
  }

  ///
  /// ***************************************
  /// CHILD AND CONTEXT HANDLING
  /// ***************************************
  ///
  /// The children of [item] named [oldName] (`*` for all), added to
  /// [result]; each noted in [holders], when given, with what holds it.
  void getChildrenByName(
    FhirNode item,
    String oldName,
    List<FhirNode> result, {
    ResourceHolders? holders,
  }) {
    if (oldName == '*') {
      for (final name in item.listChildrenNames()) {
        for (final child in item.getChildrenByName(name)) {
          holders?.handOut(item, name, child);
          result.add(child);
        }
      }
    } else {
      String? tn;
      var name = oldName;

      if (fpContext.allowPolymorphicNames) {
        // we'll look to see whether we have a polymorphic name
        for (final p in item.listChildrenNames()) {
          if (p.endsWith('X')) {
            final n = p.substring(0, p.length - 1);
            if (name.startsWith(n)) {
              tn = name.substring(n.length);
              name = n;
              break;
            }
          }
        }
      }

      final list = item.getChildrenByName(name);
      if (list.isNotEmpty) {
        for (final v in list) {
          if (tn == null || tn.isEmpty || v.fhirType.equalsIgnoreCase(tn)) {
            holders?.handOut(item, name, v);
            result.add(v);
          }
        }
      } else if (name == 'value' &&
          item.isPrimitive &&
          item.fhirType != 'xhtml') {
        // A primitive's `value` is its text, as a FHIR string, when it has
        // text: HL7's element model, org.hl7.fhir.core 7.0.2
        // Element.getProperty (line 426): `if (isPrimitive() && (hash ==
        // "value".hashCode()) && !Utilities.noString(value))`, then
        // `b[0] = new StringType(value)`. Measured with validator_cli 7.0.2
        // (`fhirpath` command, R4): `birthDate.value` gives `2000-01-01`,
        // `name.given.where(value = 'A').exists()` true, and
        // `birthDate.value is System.String` false. HL7's validator picks a
        // slice by a primitive pattern with `where(value = '…')`
        // (InstanceValidator 7.0.2, line 6831). Narrative.div, type xhtml,
        // has no `value`: measured with validator_cli 7.0.2,
        // `text.div.value.exists()` is false and `text.div.exists()` true.
        // HL7's element model holds a div's content as xhtml (Element.java
        // 7.0.2: setValue refuses an xhtml element, lines 268 to 271).
        final text = item.primitiveValue;
        if (text != null && text.isNotEmpty) {
          result.add(fpContext.factory.string(text, disallowExtensions: false));
        }
      }
    }
  }

  ExecutionContext contextForParameter(ExecutionContext context) {
    final newContext = ExecutionContext(
      appInfo: context.appInfo,
      focusResource: context.focusResource,
      rootResource: context.rootResource,
      context: context.context,
      thisItem: context.thisItem,
      holders: context.holders,
    )
      ..total = context.total
      ..index = context.index;

    // append all of the defined variables from the context into the new context
    if (context.definedVariables != null) {
      for (final s in context.definedVariables!.keys) {
        newContext.setDefinedVariable(
          s,
          context.definedVariables![s],
          fpContext.worker,
        );
      }
    }
    return newContext;
  }

  ExecutionTypeContext typeContextForParameter(ExecutionTypeContext context) {
    final newContext = ExecutionTypeContext(
      context.appInfo,
      context.resource,
      context.context,
      context.thisItem,
    );
    // append all of the defined variables from the context into the new context
    if (context.definedVariables != null) {
      for (final s in context.definedVariables!.keys) {
        newContext.setDefinedVariable(s, context.definedVariables![s]);
      }
    }
    return newContext;
  }

  ExecutionContext changeThisContext(
    ExecutionContext context,
    FhirNode newThis,
  ) {
    final newContext = context.copyWith(thisItem: newThis);
    // append all of the defined variables from the context into the new context
    if (context.definedVariables != null) {
      for (final s in context.definedVariables!.keys) {
        newContext.setDefinedVariable(
          s,
          context.definedVariables![s],
          fpContext.worker,
        );
      }
    }
    return newContext;
  }

  ExecutionTypeContext changeThisTypeContext(
    ExecutionTypeContext context,
    TypeDetails newThis,
  ) {
    final newContext = ExecutionTypeContext(
      context.appInfo,
      context.resource,
      context.context,
      newThis,
    );
    // append all of the defined variables from the context into the new context
    if (context.definedVariables != null) {
      for (final s in context.definedVariables!.keys) {
        newContext.setDefinedVariable(s, context.definedVariables![s]);
      }
    }
    return newContext;
  }

  ///
  /// ***************************************
  /// PROCESSING CONSTANTS
  /// ***************************************
  ///
  FhirNode? _processConstant(FHIRLexer lexer) {
    if (lexer.isStringConstant()) {
      return fpContext.factory
          .string(processConstantString(lexer.take(), lexer));
    } else if (lexer.current?.isInteger ?? false) {
      return fpContext.factory.integer(int.parse(lexer.take()));
    } else if (lexer.current?.isDecimal() ?? false) {
      // Preserve the literal's exact string form (see the unary path above).
      return fpContext.factory.decimalFromString(lexer.take());
    } else if (lexer.current?.existsInList({'true', 'false'}) ?? false) {
      return fpContext.factory.boolean(lexer.take() == 'true');
    } else if (lexer.current == '{}') {
      lexer.take();
      return null;
    } else if ((lexer.current?.startsWith('%') ?? false) ||
        (lexer.current?.startsWith('@') ?? false)) {
      return FHIRConstant(lexer.take());
    } else {
      throw lexer.error('Invalid Constant ${lexer.current}');
    }
  }

  /// FHIRPathEngine.processConstantString, with the escapes of FHIRPath
  /// N1 4.1.2 ([FHIRLexer.unescape]).
  String processConstantString(String s, FHIRLexer lexer) => lexer.unescape(s);

  ///
  /// ***************************************
  /// uTILITY AND HELPER METHODS
  /// ***************************************
  ///
  bool _checkParameters(
    FHIRLexer lexer,
    SourceLocation location,
    ExpressionNode exp,
    FunctionDetails? details,
  ) {
    switch (exp.function) {
      case FpFunction.Empty:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Not:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Exists:
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.SubsetOf:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.SupersetOf:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.IsDistinct:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Distinct:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Count:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Where:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Select:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.All:
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.Repeat:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Aggregate:
        return checkParamCountBoundary(lexer, location, exp, 1, 2);
      case FpFunction.Sort:
        return checkParamCountBoundary(lexer, location, exp, 0, 10);
      case FpFunction.Coalesce:
        // FHIRPath 3.0: one or more parameters, no upper bound (Java
        // checkParamCount(..., 1, Integer.MAX_VALUE)).
        return checkParamCountBoundary(lexer, location, exp, 1, _javaMaxInt);
      case FpFunction.Item:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.As:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.OfType:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Type:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Is:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Single:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.First:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Last:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Tail:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Skip:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Take:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Union:
        return checkParamCount(lexer, location, exp, 0, 1);
      case FpFunction.Combine:
        return checkParamCount(lexer, location, exp, 0, 1);
      case FpFunction.Intersect:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Exclude:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Iif:
        return checkParamCountBoundary(lexer, location, exp, 2, 3);
      case FpFunction.Lower:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Upper:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ToChars:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.IndexOf:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.LastIndexOf:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Substring:
        return checkParamCountBoundary(lexer, location, exp, 1, 2);
      case FpFunction.StartsWith:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.EndsWith:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Matches:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.MatchesFull:
        // FHIRPath 3.0.0: matchesFull(regex : String, [flags : String]).
        return checkParamCountBoundary(lexer, location, exp, 1, 2);
      case FpFunction.ReplaceMatches:
        return checkParamCount(lexer, location, exp, 2);
      case FpFunction.Contains:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Replace:
        return checkParamCount(lexer, location, exp, 2);
      case FpFunction.Length:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Children:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Descendants:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.MemberOf:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Trace:
        return checkParamCountBoundary(lexer, location, exp, 1, 2);
      case FpFunction.DefineVariable:
        return checkParamCountBoundary(lexer, location, exp, 1, 2);
      case FpFunction.Check:
        return checkParamCount(lexer, location, exp, 2);
      case FpFunction.Today:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.TimeOfDay:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Now:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Resolve:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Extension:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.AllFalse:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.AnyFalse:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.AllTrue:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.AnyTrue:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.HasValue:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Encode:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Decode:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Escape:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Unescape:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Trim:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Split:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Join:
        // FHIRPath 3.0.0: join([separator: String]).
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.HtmlChecks1:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.HtmlChecks2:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Comparable:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.ToInteger:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ToDecimal:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ToString:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ToQuantity:
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19):
        // toQuantity([unit : String]) : Quantity.
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.ToBoolean:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ToDateTime:
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19):
        // toDateTime([format : string]).
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.ToDate:
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19):
        // toDate([format : string]).
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.ToTime:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.IsInteger:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToInteger:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.IsDecimal:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToDecimal:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.IsString:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToString:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.IsQuantity:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToQuantity:
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19):
        // convertsToQuantity([unit : String]) : Boolean.
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.IsBoolean:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToBoolean:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.IsDateTime:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToDateTime:
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19):
        // convertsToDateTime([format : string]).
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.IsDate:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToDate:
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19):
        // convertsToDate([format : string]).
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.IsTime:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConvertsToTime:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.ConformsTo:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Round:
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.Sqrt:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Abs:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Ceiling:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Exp:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Floor:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Ln:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Log:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Power:
        return checkParamCount(lexer, location, exp, 1);
      case FpFunction.Sum:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Truncate:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.LowBoundary:
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.HighBoundary:
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.Precision:
        return checkParamCount(lexer, location, exp, 0);
      // org.hl7.fhir.core master FHIRPathEngine.checkParamCount, the
      // document functions (see DocumentFunctions).
      case FpFunction.Section:
      case FpFunction.Entry:
        return checkParamCount(lexer, location, exp, 2, 4);
      case FpFunction.EntryIn:
        return checkParamCount(lexer, location, exp, 1, 3);
      case FpFunction.Resources:
      case FpFunction.HasCoding:
        return checkParamCountBoundary(lexer, location, exp, 2, 3);
      case FpFunction.ResourcesIn:
        return checkParamCountBoundary(lexer, location, exp, 1, 2);
      case FpFunction.SameSubject:
        return checkParamCountBoundary(lexer, location, exp, 0, 1);
      case FpFunction.IsKnown:
      case FpFunction.HasData:
        return checkParamCount(lexer, location, exp, 0);
      case FpFunction.Custom:
        // Java: an unknown function (allowUnknownFunctions) has no details,
        // and its parameters go unchecked
        if (details == null) return true;
        return checkParamCountBoundary(
          lexer,
          location,
          exp,
          details.getMinParameters(),
          details.maxParameters,
        );
      case null:
      case FpFunction.HasTemplateIdOf:
        throw UnimplementedError();
    }
  }

  /// The type resources() or resourcesIn() returns: the type parameter,
  /// when it is a literal resource type name (org.hl7.fhir.core master
  /// FHIRPathEngine.documentResourceType); otherwise Resource.
  Future<String> _documentResourceType(ExpressionNode exp, int index) async {
    if (exp.parameters.length > index) {
      final p = exp.parameters[index];
      final value = p.constant?.primitiveValue;
      if (p.kind == ExpressionNodeKind.constant &&
          p.inner == null &&
          DocumentFunctions.isTypeName(value) &&
          await fpContext.worker.isKnownType(value!) &&
          await fpContext.worker.isSubtypeOf(value, 'Resource')) {
        return value;
      }
    }
    return 'Resource';
  }

  bool checkParamCount(
    FHIRLexer lexer,
    SourceLocation location,
    ExpressionNode exp,
    int count, [
    int? count2,
  ]) {
    if (exp.parameters.length == count ||
        (count2 != null && exp.parameters.length == count2)) {
      return true;
    }
    // Raised where the function starts, as Java's checkParamCount and
    // checkParamCountOneOf raise it.
    throw lexer.error(
      count2 == null
          ? 'The function "${exp.name}" requires $count parameters'
          : 'The function "${exp.name}" requires $count or $count2 '
              'parameters',
      location.toString(),
      location,
    );
  }

  bool checkParamCountBoundary(
    FHIRLexer lexer,
    SourceLocation location,
    ExpressionNode exp,
    int? countMin,
    int? countMax,
  ) {
    if (countMin == null || countMax == null) {
      throw ArgumentError('countMin and countMax cannot be null');
    }
    if (exp.parameters.length < countMin || exp.parameters.length > countMax) {
      throw lexer.error(
        'The function "${exp.name}" requires between $countMin and'
        ' $countMax parameters',
        location.toString(),
        location,
      );
    }
    return true;
  }

  Future<void> checkParamTypes(
    ExpressionNode expr,
    String funcName,
    List<TypeDetails> paramTypes,
    List<TypeDetails> typeSet,
  ) async {
    var i = 0;
    for (final pt in typeSet) {
      if (i == paramTypes.length) {
        return;
      }
      final actual = paramTypes[i];
      i++;
      for (final a in actual.getTypes()) {
        if (!(await pt.hasTypeFromWorker(fpContext.worker, [a]))) {
          throw fpContext.makeException(
            expr,
            'FHIRPATH_WRONG_PARAM_TYPE',
            [funcName, i, a, pt.toString()],
          );
        }
      }
    }
  }

  void checkOrdered(TypeDetails focus, String name, ExpressionNode expr) {
    if (focus.collectionStatus == CollectionStatus.unordered) {
      throw fpContext.makeException(expr, 'FHIRPATH_ORDERED_ONLY', [name]);
    }
  }

  void checkSingleton(TypeDetails focus, String name, ExpressionNode expr) {
    if (focus.collectionStatus != CollectionStatus.singleton) {
// ignore: lines_longer_than_80_chars
// typeWarnings.add(new IssueMessage(fpContext.worker.formatMessage(I18nConstants.FHIRPATH_COLLECTION_STATUS_CONTEXT, name, expr.toString()), I18nConstants.FHIRPATH_COLLECTION_STATUS_CONTEXT));
    }
  }

  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.operateTypes: the type of an
  /// operator's result from its operands' types. Java also records
  /// cardinality warnings here; this engine keeps no type warnings yet.
  Future<TypeDetails> operateTypes(
    TypeDetails left,
    FpOperation operation,
    TypeDetails right,
    ExpressionNode expr,
  ) async {
    switch (operation) {
      case FpOperation.Equals:
      case FpOperation.Equivalent:
      case FpOperation.NotEquals:
      case FpOperation.NotEquivalent:
      case FpOperation.LessThan:
      case FpOperation.Greater:
      case FpOperation.LessOrEqual:
      case FpOperation.GreaterOrEqual:
      case FpOperation.Is:
      case FpOperation.Or:
      case FpOperation.And:
      case FpOperation.Xor:
      case FpOperation.Implies:
      case FpOperation.In:
      case FpOperation.MemberOf:
      case FpOperation.Contains:
        return TypeDetails(
          CollectionStatus.singleton,
          [TypeDetails.FP_Boolean],
        );
      case FpOperation.As:
        final td = TypeDetails(
          CollectionStatus.singleton,
          right.getTypes().toList(),
        );
        if (td.typesHaveTargets()) td.addTargets(left.getTargets());
        return td;
      case FpOperation.Union:
        return left.union(right);
      case FpOperation.Times:
      case FpOperation.DivideBy:
      case FpOperation.Concatenate:
      case FpOperation.Plus:
      case FpOperation.Minus:
      case FpOperation.Div:
      case FpOperation.Mod:
        return _arithmeticTypes(left, operation, right, expr);
    }
  }

  /// Java FHIRPathEngine.arithmeticTypes: the result type of + - * / div
  /// mod & from every pairing of the operands' possible types.
  Future<TypeDetails> _arithmeticTypes(
    TypeDetails left,
    FpOperation operation,
    TypeDetails right,
    ExpressionNode expr,
  ) async {
    final result = TypeDetails(CollectionStatus.singleton);
    if (expr.kind == ExpressionNodeKind.unary) {
      // A sign (-x is 0 - x): the type of its operand.
      right.getTypes().forEach(result.addType);
      return result;
    }
    if (left.hasNoTypes() || right.hasNoTypes()) {
      if (operation == FpOperation.Concatenate) {
        result.addType(TypeDetails.FP_String);
      }
      return result;
    }
    var unknown = false;
    var dates = true;
    for (final lt in left.getTypes()) {
      final lc = await _arithmeticCategory(lt);
      dates = dates &&
          (lc == _ArithmeticCategory.date ||
              lc == _ArithmeticCategory.dateTime);
      for (final rt in right.getTypes()) {
        final rc = await _arithmeticCategory(rt);
        if (lc == _ArithmeticCategory.unknown ||
            rc == _ArithmeticCategory.unknown) {
          unknown = true;
        } else {
          final t = _arithmeticResultType(operation, lc, rc, lt);
          if (t != null) result.addType(t);
        }
      }
    }
    if (result.hasNoTypes() && !unknown) {
      if (dates && operation == FpOperation.Plus) {
        throw fpContext.makeException(
          expr,
          'FHIRPATH_ARITHMETIC_PLUS',
          [right.getType(), left.getType()],
        );
      } else if (dates && operation == FpOperation.Minus) {
        throw fpContext.makeException(
          expr,
          'FHIRPATH_ARITHMETIC_MINUS',
          [right.getType(), left.getType()],
        );
      } else {
        throw fpContext.makeException(
          expr,
          'FHIRPATH_OP_INCOMPATIBLE',
          [operation.toCode(), left.describe(), right.describe()],
        );
      }
    }
    if (operation == FpOperation.Concatenate) {
      return TypeDetails(CollectionStatus.singleton, [TypeDetails.FP_String]);
    }
    return result;
  }

  /// Java FHIRPathEngine.arithmeticCategory.
  Future<_ArithmeticCategory> _arithmeticCategory(String type) async {
    if (type.startsWith(TypeDetails.FP_NS)) {
      var sn = type.substring(TypeDetails.FP_NS.length);
      if (sn.startsWith('System.')) sn = sn.substring(7);
      switch (sn) {
        case 'Integer':
          return _ArithmeticCategory.integer;
        case 'Decimal':
          return _ArithmeticCategory.decimal;
        case 'String':
          return _ArithmeticCategory.string;
        case 'Boolean':
          return _ArithmeticCategory.boolean;
        case 'Date':
          return _ArithmeticCategory.date;
        case 'DateTime':
          return _ArithmeticCategory.dateTime;
        case 'Time':
          return _ArithmeticCategory.time;
        case 'Quantity':
          return _ArithmeticCategory.quantity;
        case 'Long':
          return _ArithmeticCategory.unknown;
        default:
          return _ArithmeticCategory.other;
      }
    }
    if (type.contains('#')) return _ArithmeticCategory.other;
    final sd = await _typeDefinition(type);
    if (sd == null ||
        _nodeString(sd, 'kind') == 'logical' ||
        _nodeString(sd, 'abstract') == 'true' ||
        _nodeString(sd, 'type') == null) {
      return _ArithmeticCategory.unknown;
    }
    final n = _nodeString(sd, 'type')!;
    if (['integer', 'positiveInt', 'unsignedInt'].contains(n)) {
      return _ArithmeticCategory.integer;
    } else if (n == 'decimal') {
      return _ArithmeticCategory.decimal;
    } else if ([
      'string',
      'uri',
      'code',
      'oid',
      'id',
      'uuid',
      'sid',
      'markdown',
      'base64Binary',
      'canonical',
      'url',
      'xhtml',
    ].contains(n)) {
      return _ArithmeticCategory.string;
    } else if (n == 'boolean') {
      return _ArithmeticCategory.boolean;
    } else if (n == 'date') {
      return _ArithmeticCategory.date;
    } else if (['dateTime', 'instant'].contains(n)) {
      return _ArithmeticCategory.dateTime;
    } else if (n == 'time') {
      return _ArithmeticCategory.time;
    } else if ([
      'Quantity',
      'Age',
      'Duration',
      'Distance',
      'Count',
      'SimpleQuantity',
      'MoneyQuantity',
    ].contains(n)) {
      return _ArithmeticCategory.quantity;
    } else if (n == 'integer64') {
      return _ArithmeticCategory.unknown;
    } else {
      return _ArithmeticCategory.other;
    }
  }

  /// Java FHIRPathEngine.arithmeticResultType.
  String? _arithmeticResultType(
    FpOperation operation,
    _ArithmeticCategory l,
    _ArithmeticCategory r,
    String leftType,
  ) {
    final ln =
        l == _ArithmeticCategory.integer || l == _ArithmeticCategory.decimal;
    final rn =
        r == _ArithmeticCategory.integer || r == _ArithmeticCategory.decimal;
    final ints =
        l == _ArithmeticCategory.integer && r == _ArithmeticCategory.integer;
    // A Quantity with a Quantity or a number (a Quantity with unit '1').
    final qty = (l == _ArithmeticCategory.quantity || ln) &&
        (r == _ArithmeticCategory.quantity || rn) &&
        (l == _ArithmeticCategory.quantity ||
            r == _ArithmeticCategory.quantity);
    final dateArithmetic = (l == _ArithmeticCategory.date ||
            l == _ArithmeticCategory.dateTime ||
            l == _ArithmeticCategory.time) &&
        r == _ArithmeticCategory.quantity;
    switch (operation) {
      case FpOperation.Plus:
        if (l == _ArithmeticCategory.string &&
            r == _ArithmeticCategory.string) {
          return TypeDetails.FP_String;
        }
        return ints
            ? TypeDetails.FP_Integer
            : ln && rn
                ? TypeDetails.FP_Decimal
                : qty
                    ? TypeDetails.FP_Quantity
                    : dateArithmetic
                        ? leftType
                        : null;
      case FpOperation.Minus:
        return ints
            ? TypeDetails.FP_Integer
            : ln && rn
                ? TypeDetails.FP_Decimal
                : qty
                    ? TypeDetails.FP_Quantity
                    : dateArithmetic
                        ? leftType
                        : null;
      case FpOperation.Times:
        return ints
            ? TypeDetails.FP_Integer
            : ln && rn
                ? TypeDetails.FP_Decimal
                : qty
                    ? TypeDetails.FP_Quantity
                    : null;
      case FpOperation.DivideBy:
        return ln && rn
            ? TypeDetails.FP_Decimal
            : qty
                ? TypeDetails.FP_Quantity
                : null;
      case FpOperation.Div:
      case FpOperation.Mod:
        return ints
            ? TypeDetails.FP_Integer
            : ln && rn
                ? TypeDetails.FP_Decimal
                : null;
      case FpOperation.Concatenate:
        return l == _ArithmeticCategory.string &&
                r == _ArithmeticCategory.string
            ? TypeDetails.FP_String
            : null;
      // ignore: no_default_cases
      default:
        return null;
    }
  }

  Future<void> checkContextString(
    TypeDetails focus,
    String name,
    ExpressionNode expr,
    bool sing,
  ) async {
    if (!focus.hasNoTypes() &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['string'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['code'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['uri'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['url'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['canonical'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['id']))) {
      throw fpContext.makeException(
        expr,
        sing ? 'FHIRPATH_STRING_SING_ONLY' : 'FHIRPATH_STRING_ORD_ONLY',
        [name, focus.describe()],
      );
    }
  }

  void checkContextPrimitive(
    TypeDetails focus,
    String name,
    bool canQty,
    ExpressionNode expr,
  ) {
    if (!focus.hasNoTypes()) {
      if (canQty) {
        if (!focus.hasTypes(fpContext.primitiveTypes.toList()) &&
            !focus.hasType('Quantity')) {
          throw fpContext.makeException(
            expr,
            'FHIRPATH_PRIMITIVE_ONLY',
            [
              name,
              focus.describe(),
              'Quantity, ${fpContext.primitiveTypes}',
            ],
          );
        }
      } else if (!focus.hasTypes(fpContext.primitiveTypes.toList())) {
        throw fpContext.makeException(
          expr,
          'FHIRPATH_PRIMITIVE_ONLY',
          [name, focus.describe(), fpContext.primitiveTypes.toString()],
        );
      }
    }
  }

  Future<void> checkContextCoded(
    TypeDetails focus,
    String name,
    ExpressionNode expr,
  ) async {
    if (!(await focus.hasTypeFromWorker(fpContext.worker, ['string'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['code'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['uri'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['Coding'])) &&
        !(await focus
            .hasTypeFromWorker(fpContext.worker, ['CodeableConcept']))) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_CODED_ONLY',
        [name, focus.describe()],
      );
    }
  }

  Future<void> checkContextReference(
    TypeDetails focus,
    String name,
    ExpressionNode expr,
  ) async {
    if (!(await focus.hasTypeFromWorker(fpContext.worker, ['string'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['uri'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['url'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['Reference'])) &&
        !(await focus.hasTypeFromWorker(fpContext.worker, ['canonical']))) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_REFERENCE_ONLY',
        [name, focus.describe()],
      );
    }
  }

  // ---------------------------------------------------------------------
  // Type checking helpers: org.hl7.fhir.core 7.0.10 FHIRPathEngine.
  // ---------------------------------------------------------------------

  /// Java FHIRPathEngine.hasExpressionParameter: the functions whose
  /// parameters are evaluated on each item ($this is the item).
  bool _hasExpressionParameter(ExpressionNode exp) {
    switch (exp.function) {
      case FpFunction.Sort:
      case FpFunction.Iif:
      case FpFunction.Where:
      case FpFunction.Exists:
      case FpFunction.All:
      case FpFunction.Select:
      case FpFunction.Repeat:
      case FpFunction.Aggregate:
      case FpFunction.Trace:
      case FpFunction.DefineVariable:
        return true;
      // ignore: no_default_cases
      default:
        return false;
    }
  }

  /// Java FHIRPathEngine.evaluateParameters.
  Future<void> _evaluateParameters(
    ExecutionTypeContext context,
    TypeDetails? focus,
    ExpressionNode exp,
    List<TypeDetails> paramTypes,
    bool canBeNone,
  ) async {
    for (final exprParam in exp.parameters) {
      if (_hasExpressionParameter(exp) && focus != null) {
        final newContext = changeThisTypeContext(context, focus);
        paramTypes.add(
          await executeType(
            newContext,
            newContext.thisItem,
            exprParam,
            true,
            canBeNone: canBeNone,
          ),
        );
      } else {
        paramTypes.add(
          await executeType(
            context,
            context.thisItem,
            exprParam,
            true,
            canBeNone: canBeNone,
          ),
        );
      }
    }
  }

  /// Java FHIRPathEngine.evaluateIifParameters: the criterion, then each
  /// branch checked against the types $this can have when it is taken.
  Future<void> _evaluateIifParameters(
    ExecutionTypeContext context,
    TypeDetails focus,
    ExpressionNode exp,
    List<TypeDetails> paramTypes,
  ) async {
    final newContext = changeThisTypeContext(context, focus);
    final criterion = exp.parameters[0];
    paramTypes.add(
      await executeType(newContext, newContext.thisItem, criterion, true),
    );
    final subject = _typeGuardSubject(newContext);
    final guard = subject == null
        ? null
        : await _typeGuardForNode(criterion, subject, newContext.thisItem);
    for (var i = 1; i < exp.parameters.length; i++) {
      final narrowed = guard == null
          ? null
          : i == 1
              ? guard.whenTrue
              : guard.whenFalse;
      if (narrowed == null) {
        paramTypes.add(
          await executeType(
            newContext,
            newContext.thisItem,
            exp.parameters[i],
            true,
          ),
        );
      } else if (narrowed.isEmpty) {
        // This branch can't be taken: not type checked, no types.
        paramTypes.add(TypeDetails(CollectionStatus.singleton));
      } else {
        final nContext = changeThisTypeContext(
          newContext,
          _narrowTypes(newContext.thisItem!, narrowed),
        );
        paramTypes.add(
          await executeType(
            nContext,
            nContext.thisItem,
            exp.parameters[i],
            true,
          ),
        );
      }
    }
  }

  /// Java FHIRPathEngine.checkContextNumerical.
  /// Quantity and the FHIR types derived from it (R4B datatypes: Age,
  /// Count, Distance, Duration, MoneyQuantity, SimpleQuantity), and
  /// System.Quantity. At run time these are all Quantities (Java
  /// funcIsQuantity: `instanceof Quantity`).
  static final Set<String> _quantityTypeUris = {
    TypeDetails.FP_Quantity,
    for (final n in const [
      'Quantity',
      'Age',
      'Count',
      'Distance',
      'Duration',
      'MoneyQuantity',
      'SimpleQuantity',
    ])
      ProfiledType.ns(n),
  };

  void _checkContextNumerical(
    TypeDetails focus,
    String name,
    ExpressionNode expr,
  ) {
    if (!focus.hasNoTypes() &&
        !focus.hasType('integer') &&
        !focus.hasType('decimal') &&
        !focus.getTypes().any(_quantityTypeUris.contains)) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_NUMERICAL_ONLY',
        [name, focus.describe()],
      );
    }
  }

  /// Java FHIRPathEngine.checkContextDecimal.
  void _checkContextDecimal(
    TypeDetails focus,
    String name,
    ExpressionNode expr,
  ) {
    if (!focus.hasNoTypes() &&
        !focus.hasType('decimal') &&
        !focus.hasType('integer')) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_DECIMAL_ONLY',
        [name, focus.describe()],
      );
    }
  }

  /// Java FHIRPathEngine.checkContextContinuous.
  void _checkContextContinuous(
    TypeDetails focus,
    String name,
    ExpressionNode expr,
    bool allowInteger,
  ) {
    if (!focus.hasNoTypes() &&
        !focus.hasType('decimal') &&
        !focus.hasType('date') &&
        !focus.hasType('dateTime') &&
        !focus.hasType('time') &&
        !focus.hasType('Quantity') &&
        !(allowInteger && focus.hasType('integer'))) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_CONTINUOUS_ONLY',
        [name, focus.describe()],
      );
    }
  }

  /// Java FHIRPathEngine.checkType: the type `as` and `ofType` name, as a
  /// type URL (an unknown name is left as a FHIR type name).
  Future<String> _checkType(TypeDetails focus, ExpressionNode exp) async {
    final p = exp.parameters[0];
    var tn = p.inner != null ? '${p.name}.${p.inner!.name}' : p.name ?? '';
    final rtn = await resolveTypeName(tn);
    tn = rtn ?? (tn.contains('.') ? tn : 'FHIR.$tn');
    if (tn.startsWith('System.')) {
      tn = '${TypeDetails.FP_NS}$tn';
    } else if (tn.startsWith('FHIR.')) {
      tn = '${TypeDetails.FHIR_NS}${tn.substring(5)}';
    } else if (tn.startsWith('CDA.')) {
      tn = 'http://hl7.org/cda/stds/core/StructureDefinition/'
          '${tn.substring(4)}';
    }
    return tn;
  }

  /// Java FHIRPathEngine.SYSTEM_TYPE_NAMES.
  static const _systemTypeNames = {
    'Boolean',
    'String',
    'Integer',
    'Long',
    'Decimal',
    'Date',
    'DateTime',
    'Time',
    'Quantity',
    'SimpleTypeInfo',
    'ClassInfo',
    'ListTypeInfo',
    'TupleTypeInfo',
  };

  /// Java FHIRPathEngine.resolveTypeName: the qualified name (`System.X`,
  /// `FHIR.x`, `CDA.x`) a type specifier in `is`, `as` or `ofType` names, or
  /// null when there is no such type. FHIRPath 3.0.0 (Types and Reflection,
  /// Models): "When resolving a type name, the context-specific model is
  /// searched first. If no match is found, the System model ... is
  /// searched." FHIR type names match case-sensitively, as in Java (its
  /// `fhirPathTypesCaseInsensitive` option is off by default), so `String` is
  /// `System.String` and `FHIR.String` names no type.
  Future<String?> resolveTypeName(String tn) async {
    final i = tn.indexOf('.');
    if (i < 0) {
      final f = await _fhirTypeName(tn);
      if (f != null) return 'FHIR.$f';
      return _systemTypeNames.contains(tn) ? 'System.$tn' : null;
    }
    final ns = tn.substring(0, i);
    final n = tn.substring(i + 1);
    if (ns == 'System') {
      return _systemTypeNames.contains(n) ? tn : null;
    } else if (ns == 'FHIR') {
      final f = await _fhirTypeName(n);
      return f == null ? null : 'FHIR.$f';
    } else if (ns == 'CDA') {
      return await fpContext.worker.isKnownType(tn) ? tn : null;
    }
    return null;
  }

  /// Java FHIRPathEngine.fhirTypeName: [n] when it names a FHIR type.
  Future<String?> _fhirTypeName(String n) async {
    if (n.isEmpty || n.contains('.')) return null;
    final worker = fpContext.worker;
    if (worker is FhirWorkerContext) {
      // The model's own type table first (it needs no definitions loaded),
      // then a definition in the cache; both match the name exactly.
      if (await worker.isTypeName(n)) return n;
      final sd = await _typeDefinition(n);
      if (sd != null && _nodeString(sd, 'type') == n) return n;
    } else if (await worker.isKnownType(n)) {
      // Another worker: its own isKnownType decides, as `as` and `ofType`
      // asked it before this resolver existed.
      return n;
    }
    if (!fpContext.doNotEnforceAsCaseSensitive) return null;
    // Java fhirPathTypesCaseInsensitive: a FHIR type name of any case.
    final lower = n.toLowerCase();
    for (final t in fpContext.allTypeNames) {
      if (t.toLowerCase() == lower) return t;
    }
    return null;
  }

  /// The StructureDefinition of the type [type], or null, as Java's
  /// worker.fetchTypeDefinition finds it (org.hl7.fhir.core 7.0.10
  /// BaseWorkerContext.fetchTypeDefinition): a URL is fetched as it is; a
  /// name goes through TypeManager, which never holds a constraint
  /// (TypeManager.see skips derivation constraint), so `SimpleQuantity`
  /// names no type.
  Future<FhirNode?> _typeDefinition(String type) async {
    try {
      if (type.isAbsoluteUrl()) {
        // BaseWorkerContext.fetchResourceWithException drops a `#fragment`
        // and a `|version` before the lookup.
        var url = type;
        if (url.contains('|')) url = url.substring(0, url.lastIndexOf('|'));
        if (url.contains('#')) url = url.substring(0, url.indexOf('#'));
        final sd = await fpContext.worker.fetchTypeDefinitionByUrl(url);
        if (sd != null) return sd;
      }
      final worker = fpContext.worker;
      if (worker is FhirWorkerContext) {
        return await _typeManagerLookup(worker, type);
      }
      final url = await worker.typeCanonicalUrl(type);
      if (url == null) return null;
      final sd = await worker.fetchTypeDefinitionByUrl(url);
      return _nodeString(sd, 'derivation') == 'constraint' ? null : sd;
    } on Exception {
      return null;
    }
  }

  /// Java TypeManager.fetchTypeDefinition (org.hl7.fhir.core 7.0.10): the
  /// non-constraint StructureDefinition whose `type` is [typeName] (or, for
  /// a type given as a URL, its tail).
  ///
  /// First at the type's own canonical, http://hl7.org/fhir/StructureDefinition/
  /// [typeName], through the resource cache: that is where every FHIR type
  /// lives, it lets an online cache fetch on a miss, and the cache picks
  /// the version when several are held (Java's pickMasterDefinition does
  /// this for TypeManager). Then, for a type defined elsewhere (a logical
  /// model), the worker's list of every StructureDefinition (as
  /// getChildTypesByName reads it); when several match, the one in the FHIR
  /// namespace, else none (Java throws "Ambiguous type", which every
  /// caller here treats as not found).
  Future<FhirNode?> _typeManagerLookup(
    FhirWorkerContext worker,
    String typeName,
  ) async {
    bool isType(FhirNode sd) {
      if (_nodeString(sd, 'derivation') == 'constraint') return false;
      final t = _nodeString(sd, 'type');
      if (t == null) return false;
      return t == typeName ||
          (t.isAbsoluteUrl() &&
              t.substring(t.lastIndexOf('/') + 1) == typeName);
    }

    final url = await worker.typeCanonicalUrl(typeName);
    if (url != null) {
      final sd = await worker.fetchTypeDefinitionByUrl(url);
      if (sd != null && isType(sd)) return sd;
    }
    final types = [
      for (final sd in await worker.allStructures())
        if (isType(sd)) sd,
    ];
    if (types.length == 1) return types.single;
    final fhir = [
      for (final sd in types)
        if (_nodeString(sd, 'url')
                ?.startsWith('http://hl7.org/fhir/StructureDefinition/') ??
            false)
          sd,
    ];
    return fhir.length == 1 ? fhir.single : null;
  }

  /// Java ContextUtilities.findType: the type definition, else the one
  /// StructureDefinition whose type is [typeName].
  Future<FhirNode?> _findType(String typeName) async {
    final t = await _typeDefinition(typeName);
    if (t != null) return t;
    final worker = fpContext.worker;
    if (worker is! FhirWorkerContext) return null;
    final candidates = [
      for (final sd in await worker.allStructures())
        if (_nodeString(sd, 'type') == typeName) sd,
    ];
    return candidates.length == 1 ? candidates.single : null;
  }

  static String? _nodeString(FhirNode? node, String name) =>
      node?.getChildByName(name)?.primitiveValue;

  /// Java FHIRPathEngine.comparableTypes: the focus's types and the System
  /// types they compare as.
  Future<TypeDetails> _comparableTypes(TypeDetails focus) async {
    final res = focus.copy();
    for (final t in focus.getTypes()) {
      for (final st in [
        TypeDetails.FP_String,
        TypeDetails.FP_Boolean,
        TypeDetails.FP_Integer,
        TypeDetails.FP_Decimal,
        TypeDetails.FP_DateTime,
        TypeDetails.FP_Time,
        TypeDetails.FP_Quantity,
      ]) {
        if (await TypeDetails(CollectionStatus.singleton, [st])
            .hasTypeFromWorker(fpContext.worker, [t])) {
          res.addType(st);
        }
      }
    }
    return res;
  }

  /// Java FHIRPathEngine.findExtensionDefinition: the URL of the
  /// StructureDefinition that defines the extension [url]: the extension's
  /// own for an absolute url, else the focus type's, when one of its
  /// elements has [url] as its fixed value.
  Future<String?> _findExtensionDefinition(
    TypeDetails? focus,
    String url,
    ExpressionNode exp,
  ) async {
    if (url.isAbsoluteUrl()) {
      final sd = await fpContext.worker.fetchTypeDefinitionByUrl(url);
      return sd == null ? null : _nodeString(sd, 'url');
    }
    if (focus == null) {
      throw fpContext.makeException(exp, 'FHIRPATH_NO_FOCUS', ['']);
    }
    final sd = await fpContext.worker.fetchTypeDefinitionByUrl(focus.getType());
    if (sd == null) return null;
    final elements =
        sd.getChildByName('snapshot')?.getChildrenByName('element') ??
            const <FhirNode>[];
    for (final ed in elements) {
      // ElementDefinition.fixed[x]: a class model answers to `fixed`, a
      // JSON node by its typed name (fixedUri).
      final fixed = ed.getChildByName('fixed') ??
          [
            for (final n in ed.listChildrenNames())
              if (n.startsWith('fixed') && n.length > 5) ed.getChildByName(n),
          ].nonNulls.firstOrNull;
      if (fixed?.primitiveValue == url) return _nodeString(sd, 'url');
    }
    return null;
  }

  // --- type guards (Java FHIRPathEngine.TypeGuard and its helpers) -------

  static bool _isLogicalOperation(FpOperation op) =>
      op == FpOperation.And ||
      op == FpOperation.Or ||
      op == FpOperation.Xor ||
      op == FpOperation.Implies;

  /// The types of $this a type guard can narrow, or null: only a singleton
  /// (for a collection, `is` is false because of the cardinality).
  Set<String>? _typeGuardSubject(ExecutionTypeContext context) {
    final thisItem = context.thisItem;
    if (thisItem == null ||
        thisItem.hasNoTypes() ||
        thisItem.collectionStatus != CollectionStatus.singleton) {
      return null;
    }
    return thisItem.getTypes();
  }

  static bool _isSameTypes(TypeDetails? focus, TypeDetails? thisItem) {
    if (focus == null || thisItem == null) return false;
    if (identical(focus, thisItem)) return true;
    final a = focus.getTypes();
    final b = thisItem.getTypes();
    return a.length == b.length && a.containsAll(b);
  }

  static Set<String>? _narrowedTypesForOperand(
    FpOperation op,
    _TypeGuard? guard,
  ) {
    if (guard == null) return null;
    switch (op) {
      case FpOperation.And:
      case FpOperation.Implies:
        return guard.whenTrue;
      case FpOperation.Or:
        return guard.whenFalse;
      // ignore: no_default_cases
      default:
        return null;
    }
  }

  static _TypeGuard? _combineTypeGuards(
    FpOperation op,
    _TypeGuard? left,
    _TypeGuard? right,
    Set<String> subject,
  ) {
    if (left == null && right == null) return null;
    final lt = left == null ? subject : left.whenTrue;
    final lf = left == null ? subject : left.whenFalse;
    final rt = right == null ? subject : right.whenTrue;
    final rf = right == null ? subject : right.whenFalse;
    switch (op) {
      case FpOperation.And:
        return _TypeGuard(lt.intersection(rt), lf.union(rf));
      case FpOperation.Or:
        return _TypeGuard(lt.union(rt), lf.intersection(rf));
      case FpOperation.Implies:
        return _TypeGuard(lf.union(rt), lt.intersection(rf));
      // ignore: no_default_cases
      default:
        return null;
    }
  }

  /// What the node (with its inner chain and, when proximal, its operator
  /// chain) tells us about the type of $this.
  Future<_TypeGuard?> _typeGuardForNode(
    ExpressionNode node,
    Set<String> subject,
    TypeDetails? focus,
  ) async {
    if (node.proximal && node.operation != null && node.opNext != null) {
      if (node.operation == FpOperation.Is) {
        // `$this is X`: Is binds tighter than anything logical.
        if (_isThis(node) && node.opNext!.operation == null) {
          return _typeGuardForIs(node.opNext!, subject);
        }
        return null;
      }
      if (!_isLogicalOperation(node.operation!)) return null;
      var guard = await _typeGuardForOperand(node, subject, focus);
      var last = node;
      var next = node.opNext;
      while (next != null) {
        if (!_isLogicalOperation(last.operation!)) return null;
        guard = _combineTypeGuards(
          last.operation!,
          guard,
          await _typeGuardForOperand(next, subject, focus),
          subject,
        );
        last = next;
        next = next.opNext;
      }
      return guard;
    }
    return _typeGuardForOperand(node, subject, focus);
  }

  /// What the node tells us about the type of $this, ignoring any
  /// operation that follows it.
  Future<_TypeGuard?> _typeGuardForOperand(
    ExpressionNode node,
    Set<String> subject,
    TypeDetails? focus,
  ) async {
    _TypeGuard? guard;
    bool isSubject;
    var inner = node.inner;
    if (node.kind == ExpressionNodeKind.group) {
      guard = await _typeGuardForNode(node.group!, subject, focus);
      isSubject = false;
      if (guard == null) return null;
    } else if (node.kind == ExpressionNodeKind.name && node.name == r'$this') {
      guard = null;
      isSubject = true;
    } else if (node.kind == ExpressionNodeKind.function &&
        node.function == FpFunction.Is &&
        _isSameTypes(
          focus,
          TypeDetails(CollectionStatus.singleton, subject.toList()),
        )) {
      // is(X) with an implied focus that is $this.
      guard = await _typeGuardForIs(node.parameters[0], subject);
      isSubject = false;
      if (guard == null) return null;
    } else {
      return null;
    }
    while (inner != null) {
      if (isSubject &&
          inner.kind == ExpressionNodeKind.function &&
          inner.function == FpFunction.Is) {
        guard = await _typeGuardForIs(inner.parameters[0], subject);
        isSubject = false;
        if (guard == null) return null;
      } else if (!isSubject &&
          inner.kind == ExpressionNodeKind.function &&
          inner.function == FpFunction.Not) {
        guard = guard!.not();
      } else {
        return null;
      }
      inner = inner.inner;
    }
    return isSubject ? null : guard;
  }

  static bool _isThis(ExpressionNode node) =>
      node.kind == ExpressionNodeKind.name &&
      node.name == r'$this' &&
      node.inner == null;

  Future<_TypeGuard?> _typeGuardForIs(
    ExpressionNode typeNode,
    Set<String> subject,
  ) async {
    String tn;
    if (typeNode.kind != ExpressionNodeKind.name) {
      return null;
    } else if (typeNode.inner == null) {
      tn = typeNode.name!;
    } else if (typeNode.name == 'FHIR' && typeNode.inner!.inner == null) {
      tn = typeNode.inner!.name!;
    } else {
      return null; // System types etc.
    }
    final whenTrue = <String>{};
    final whenFalse = <String>{};
    for (final t in subject) {
      switch (await _typeRelationship(t, tn)) {
        case _TypeRelationship.isA:
          whenTrue.add(t);
        case _TypeRelationship.supertype:
          whenTrue.add(ProfiledType.ns(tn));
          whenFalse.add(t);
        case _TypeRelationship.unrelated:
          whenFalse.add(t);
        case _TypeRelationship.unknown:
          return null;
      }
    }
    return _TypeGuard(whenTrue, whenFalse);
  }

  /// IS_A if [type] is [tn] or a specialization of it, SUPERTYPE if [tn]
  /// is a specialization of [type] (Java typeRelationship).
  Future<_TypeRelationship> _typeRelationship(String type, String tn) async {
    if (!type.startsWith(TypeDetails.FHIR_NS) || type.contains('#')) {
      return _TypeRelationship.unknown;
    }
    final n = type.substring(TypeDetails.FHIR_NS.length);
    if (n == tn) return _TypeRelationship.isA;
    if (await _typeDefinition(n) == null || await _typeDefinition(tn) == null) {
      return _TypeRelationship.unknown;
    }
    if (await fpContext.worker.isSubtypeOf(n, tn)) {
      return _TypeRelationship.isA;
    }
    if (await fpContext.worker.isSubtypeOf(tn, n)) {
      return _TypeRelationship.supertype;
    }
    return _TypeRelationship.unrelated;
  }

  /// The types in [narrowed] (keeping profiles and bindings), plus any
  /// narrowed type that isn't one of them (a more specialised type).
  static TypeDetails _narrowTypes(TypeDetails types, Set<String> narrowed) {
    final res = TypeDetails(types.collectionStatus);
    for (final pt in types.types) {
      if (narrowed.contains(pt.uri)) res.addProfiledType(pt);
    }
    for (final t in narrowed) {
      if (!res.getTypes().contains(t)) res.addType(t);
    }
    res.addTargets(types.getTargets());
    return res;
  }
}

/// Java FHIRPathEngine.ArithmeticCategory.
enum _ArithmeticCategory {
  integer,
  decimal,
  string,
  boolean,
  date,
  dateTime,
  time,
  quantity,
  other,
  unknown,
}

/// Java FHIRPathEngine.TypeRelationship.
enum _TypeRelationship { isA, supertype, unrelated, unknown }

/// Java FHIRPathEngine.TypeGuard: the types $this can have when a boolean
/// expression is true, and when it is false.
class _TypeGuard {
  _TypeGuard(this.whenTrue, this.whenFalse);

  final Set<String> whenTrue;
  final Set<String> whenFalse;

  _TypeGuard not() => _TypeGuard(whenFalse, whenTrue);
}
