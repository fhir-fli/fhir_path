// ignore_for_file: public_member_api_docs

import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart' show mergeSort;
import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/context/fhir_worker_context.dart';
import 'package:fhir_path/src/engine/document_functions.dart';
import 'package:fhir_path/src/internal.dart';
import 'package:fhir_path/src/model/model_binding.dart';
import 'package:fhir_path/src/types/evaluation_clock.dart';
import 'package:fhir_path/src/utils/date_format_codes.dart';
import 'package:fhir_path/src/utils/path_string_extensions.dart';
import 'package:fhir_path/src/utils/regex_timeout_direct.dart'
    if (dart.library.isolate) 'package:fhir_path/src/utils/regex_timeout_isolate.dart';
import 'package:ucum/ucum.dart' show UcumException;

/// Internal functions class for FHIRPath engine.
///
/// Handles all FHIRPath functions (empty(), not(), exists(), where(),
/// select(), etc.)
class FhirPathFunctions {
  FhirPathFunctions(
    this.fpContext,
    this.utilities,
    this.operations,
    this.engine,
  );

  final FhirPathContext fpContext;
  final FhirPathUtilities utilities;
  final FhirPathOperations operations;
  final FHIRPathEngine engine;

  /// The functions of FHIRPath 3.0.0 String Manipulation
  /// (hl7.org/fhirpath/STU3/en) that this engine has.
  static const Set<FpFunction> _stringFunctions = {
    FpFunction.IndexOf,
    FpFunction.LastIndexOf,
    FpFunction.Substring,
    FpFunction.StartsWith,
    FpFunction.EndsWith,
    FpFunction.Contains,
    FpFunction.Upper,
    FpFunction.Lower,
    FpFunction.Replace,
    FpFunction.Matches,
    FpFunction.MatchesFull,
    FpFunction.ReplaceMatches,
    FpFunction.Length,
    FpFunction.ToChars,
    FpFunction.Encode,
    FpFunction.Decode,
    FpFunction.Escape,
    FpFunction.Unescape,
    FpFunction.Trim,
    FpFunction.Split,
    FpFunction.Join,
  };

  /// The functions that read a single input's value: FHIRPath 3.0.0 Math,
  /// Conversion (to...) and precision/lowBoundary/highBoundary.
  static const Set<FpFunction> _valueFunctions = {
    FpFunction.Abs,
    FpFunction.Ceiling,
    FpFunction.Exp,
    FpFunction.Floor,
    FpFunction.Ln,
    FpFunction.Log,
    FpFunction.Power,
    FpFunction.Round,
    FpFunction.Sqrt,
    FpFunction.Truncate,
    FpFunction.LowBoundary,
    FpFunction.HighBoundary,
    FpFunction.Precision,
    FpFunction.ToBoolean,
    FpFunction.ToInteger,
    FpFunction.ToDecimal,
    FpFunction.ToString,
    FpFunction.ToQuantity,
    FpFunction.ToDateTime,
    FpFunction.ToDate,
    FpFunction.ToTime,
  };

  /// FHIRPath 3.0.0 Conversion: the to... functions.
  static const Set<FpFunction> _toFunctions = {
    FpFunction.ToBoolean,
    FpFunction.ToInteger,
    FpFunction.ToDecimal,
    FpFunction.ToString,
    FpFunction.ToQuantity,
    FpFunction.ToDateTime,
    FpFunction.ToDate,
    FpFunction.ToTime,
  };

  /// FHIRPath 3.0.0 Conversion: the convertsTo... functions.
  static const Set<FpFunction> _convertsToFunctions = {
    FpFunction.ConvertsToBoolean,
    FpFunction.ConvertsToInteger,
    FpFunction.ConvertsToDecimal,
    FpFunction.ConvertsToString,
    FpFunction.ConvertsToQuantity,
    FpFunction.ConvertsToDateTime,
    FpFunction.ConvertsToDate,
    FpFunction.ConvertsToTime,
  };

  /// FUNCTIONS
  /// ***************************************
  ///
  Future<List<FhirNode>> evaluateFunction(
    ExecutionContext execContext,
    List<FhirNode> input,
    ExpressionNode exp,
  ) async {
    // A string, math, conversion or boundary function reads its input's
    // value; a FHIR primitive with no value (extensions only) has none, so
    // it is an empty input (see FhirPathUtilities.hasNoValue). FHIRPath
    // 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18) gives each of
    // these an empty result for an empty input; most say, verbatim, "If
    // the input collection is empty, the result is empty."
    // (power(): "If the input is empty, or exponent is empty, the result
    // is empty."). This follows fhirpath.js 6.0.0, fhirpathpy 3.0.3 and
    // Firely SDK 5.13.4 (each run 2026-12-18: empty, where the function
    // exists and does not crash); the Singleton Evaluation rule read alone
    // would signal an error.
    final focus = _stringFunctions.contains(exp.function) ||
            _valueFunctions.contains(exp.function)
        ? utilities.valued(input)
        : input;
    if (focus.length > 1 &&
        _stringFunctions.contains(exp.function) &&
        exp.function != FpFunction.Join) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), String
      // Manipulation, verbatim: "The functions in this section operate on
      // collections with a single item. If there is more than one item, or
      // an item that is not a String, the evaluation of the expression will
      // end and signal an error to the calling environment." join() takes
      // a collection by its own section.
      throw fpContext.makeException(exp, 'FHIRPATH_NO_COLLECTION', [
        exp.name ?? '',
        focus.length,
      ]);
    }
    if (focus.length == 1 &&
        _stringFunctions.contains(exp.function) &&
        exp.function != FpFunction.Join &&
        !focus.first.hasType(fpContext.FHIR_TYPES_STRING) &&
        !fpContext.doImplicitStringConversion) {
      // The same String Manipulation sentence: "... or an item that is not
      // a String, the evaluation of the expression will end and signal an
      // error". Firely SDK 5.13.4, fhirpath.js 6.0.0 and fhirpathpy 3.0.3
      // each raise it for 1.upper(), true.length(), @2014.startsWith('2')
      // (run 2026-12-19); HL7 Java (core 7.0.10) gives empty. trim, split,
      // encode, decode, escape and unescape are under Additional String
      // Functions, which says only that each "takes a singleton string":
      // the spec is silent on a non-String there, and Firely, fhirpath.js
      // and fhirpathpy raise the error for 1.trim(), 1.split(','),
      // 1.encode('hex') and 1.decode('hex') (Java gives a value or throws
      // StringIndexOutOfBounds; run 2026-12-19).
      throw fpContext.makeException(exp, 'FHIRPATH_WRONG_PARAM_TYPE', [
        exp.name ?? '',
        '(focus)',
        focus.first.fhirType,
        'String',
      ]);
    }
    if (input.length > 1 &&
        (_toFunctions.contains(exp.function) ||
            _convertsToFunctions.contains(exp.function))) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), Conversion: every
      // to... and convertsTo... function says, verbatim, "If the input
      // collection contains multiple items, the evaluation of the
      // expression will end and signal an error to the calling
      // environment." Firely SDK 5.13.4 raises the error for each (run
      // 2026-12-18).
      throw fpContext.makeException(exp, 'FHIRPATH_NO_COLLECTION', [
        exp.name ?? '',
        input.length,
      ]);
    }
    if (_convertsToFunctions.contains(exp.function)) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
      // Conversion, each convertsTo..., verbatim: "If the input
      // collection is empty, the result is empty." A value-less primitive
      // is not covered by any spec sentence; false here is engine
      // consensus, not a spec rule:
      // Firely SDK 5.13.4, fhirpath.js 6.0.0 and fhirpathpy 3.0.3 give
      // false, HL7 Java (core 7.0.10) gives true (run 2026-12-18).
      if (input.isEmpty) {
        return const [];
      }
      if (input.length == 1 && utilities.hasNoValue(input.first)) {
        return [fpContext.factory.boolean(false)];
      }
    }
    switch (exp.function) {
      case FpFunction.Empty:
        return funcEmpty(execContext, focus, exp);
      case FpFunction.Not:
        return funcNot(execContext, focus, exp);
      case FpFunction.Exists:
        return funcExists(execContext, focus, exp);
      case FpFunction.SubsetOf:
        return funcSubsetOf(execContext, focus, exp);
      case FpFunction.SupersetOf:
        return funcSupersetOf(execContext, focus, exp);
      case FpFunction.IsDistinct:
        return funcIsDistinct(execContext, focus, exp);
      case FpFunction.Distinct:
        return funcDistinct(execContext, focus, exp);
      case FpFunction.Count:
        return funcCount(execContext, focus, exp);
      case FpFunction.Where:
        return funcWhere(execContext, focus, exp);
      case FpFunction.Select:
        return funcSelect(execContext, focus, exp);
      case FpFunction.All:
        return funcAll(execContext, focus, exp);
      case FpFunction.Repeat:
        return funcRepeat(execContext, focus, exp);
      case FpFunction.Aggregate:
        return funcAggregate(execContext, focus, exp);
      case FpFunction.Sort:
        return funcSort(execContext, focus, exp);
      case FpFunction.Item:
        return funcItem(execContext, focus, exp);
      case FpFunction.As:
        return funcAs(execContext, focus, exp);
      case FpFunction.OfType:
        return funcOfType(execContext, focus, exp);
      case FpFunction.Type:
        return funcType(execContext, focus, exp);
      case FpFunction.Is:
        return funcIs(execContext, focus, exp);
      case FpFunction.Single:
        return funcSingle(execContext, focus, exp);
      case FpFunction.First:
        return funcFirst(execContext, focus, exp);
      case FpFunction.Last:
        return funcLast(execContext, focus, exp);
      case FpFunction.Tail:
        return funcTail(execContext, focus, exp);
      case FpFunction.Skip:
        return funcSkip(execContext, focus, exp);
      case FpFunction.Take:
        return funcTake(execContext, focus, exp);
      case FpFunction.Union:
        return funcUnion(execContext, focus, exp);
      case FpFunction.Combine:
        return funcCombine(execContext, focus, exp);
      case FpFunction.Intersect:
        return funcIntersect(execContext, focus, exp);
      case FpFunction.Exclude:
        return funcExclude(execContext, focus, exp);
      case FpFunction.Iif:
        return funcIif(execContext, focus, exp);
      case FpFunction.Coalesce:
        return funcCoalesce(execContext, focus, exp);
      case FpFunction.Lower:
        return funcLower(execContext, focus, exp);
      case FpFunction.Upper:
        return funcUpper(execContext, focus, exp);
      case FpFunction.ToChars:
        return funcToChars(execContext, focus, exp);
      case FpFunction.IndexOf:
        return funcIndexOf(execContext, focus, exp);
      case FpFunction.LastIndexOf:
        return funcLastIndexOf(execContext, focus, exp);
      case FpFunction.Substring:
        return funcSubstring(execContext, focus, exp);
      case FpFunction.StartsWith:
        return funcStartsWith(execContext, focus, exp);
      case FpFunction.EndsWith:
        return funcEndsWith(execContext, focus, exp);
      case FpFunction.Matches:
        return funcMatches(execContext, focus, exp);
      case FpFunction.MatchesFull:
        return funcMatchesFull(execContext, focus, exp);
      case FpFunction.ReplaceMatches:
        return funcReplaceMatches(execContext, focus, exp);
      case FpFunction.Contains:
        return funcContains(execContext, focus, exp);
      case FpFunction.Replace:
        return funcReplace(execContext, focus, exp);
      case FpFunction.Length:
        return funcLength(execContext, focus, exp);
      case FpFunction.Children:
        return funcChildren(execContext, focus, exp);
      case FpFunction.Descendants:
        return funcDescendants(execContext, focus, exp);
      case FpFunction.MemberOf:
        return funcMemberOf(execContext, focus, exp);
      case FpFunction.Trace:
        return funcTrace(execContext, focus, exp);
      case FpFunction.DefineVariable:
        return funcDefineVariable(execContext, focus, exp);
      case FpFunction.Check:
        return funcCheck(execContext, focus, exp);
      case FpFunction.Today:
        return funcToday(execContext, focus, exp);
      case FpFunction.Now:
        return funcNow(execContext, focus, exp);
      case FpFunction.TimeOfDay:
        return funcTimeOfDay(execContext, focus, exp);
      case FpFunction.Resolve:
        return funcResolve(execContext, focus, exp);
      case FpFunction.Extension:
        return funcExtension(execContext, focus, exp);
      case FpFunction.AnyFalse:
        return funcAnyFalse(execContext, focus, exp);
      case FpFunction.AllFalse:
        return funcAllFalse(execContext, focus, exp);
      case FpFunction.AnyTrue:
        return funcAnyTrue(execContext, focus, exp);
      case FpFunction.AllTrue:
        return funcAllTrue(execContext, focus, exp);
      case FpFunction.HasValue:
        return funcHasValue(execContext, focus, exp);
      // org.hl7.fhir.core 7.0.10 evaluateFunction: the strings encode(),
      // escape() and unescape() make are checked against the run's limit.
      case FpFunction.Encode:
        return fpContext.checkLengths(
          exp,
          await funcEncode(execContext, focus, exp),
        );
      case FpFunction.Decode:
        return funcDecode(execContext, focus, exp);
      case FpFunction.Escape:
        return fpContext.checkLengths(
          exp,
          await funcEscape(execContext, focus, exp),
        );
      case FpFunction.Unescape:
        return fpContext.checkLengths(
          exp,
          await funcUnescape(execContext, focus, exp),
        );
      case FpFunction.Trim:
        return funcTrim(execContext, focus, exp);
      case FpFunction.Split:
        return funcSplit(execContext, focus, exp);
      case FpFunction.Join:
        return funcJoin(execContext, focus, exp);
      case FpFunction.HtmlChecks1:
        return funcHtmlChecks1(execContext, focus, exp);
      case FpFunction.HtmlChecks2:
        return funcHtmlChecks2(execContext, focus, exp);
      case FpFunction.Comparable:
        return funcComparable(execContext, focus, exp);
      case FpFunction.Section:
      case FpFunction.Entry:
      case FpFunction.EntryIn:
      case FpFunction.Resources:
      case FpFunction.ResourcesIn:
      case FpFunction.SameSubject:
      case FpFunction.HasCoding:
      case FpFunction.IsKnown:
      case FpFunction.HasData:
        return funcDocument(execContext, focus, exp);
      case FpFunction.ToInteger:
      case FpFunction.ToDecimal:
      case FpFunction.ToString:
      case FpFunction.ToBoolean:
      case FpFunction.ToQuantity:
      case FpFunction.ToDateTime:
      case FpFunction.ToDate:
      case FpFunction.ToTime:
        return _convert(exp.function!, execContext, focus, exp);
      case FpFunction.IsInteger:
        return operations.opIs(
          focus,
          [fpContext.factory.string('integer')],
          exp,
        );
      case FpFunction.ConvertsToInteger:
        return _convertsTo(FpFunction.ToInteger, execContext, focus, exp);
      case FpFunction.IsDecimal:
        return operations.opIs(
          focus,
          [fpContext.factory.string('decimal')],
          exp,
        );
      case FpFunction.ConvertsToDecimal:
        return _convertsTo(FpFunction.ToDecimal, execContext, focus, exp);
      case FpFunction.IsString:
        return operations.opIs(
          focus,
          [fpContext.factory.string('string')],
          exp,
        );
      case FpFunction.ConvertsToString:
        return _convertsTo(FpFunction.ToString, execContext, focus, exp);
      case FpFunction.IsBoolean:
        return operations.opIs(
          focus,
          [fpContext.factory.string('boolean')],
          exp,
        );
      case FpFunction.ConvertsToBoolean:
        return _convertsTo(FpFunction.ToBoolean, execContext, focus, exp);
      case FpFunction.IsQuantity:
        return operations.opIs(
          focus,
          [fpContext.factory.string('Quantity')],
          exp,
        );
      case FpFunction.ConvertsToQuantity:
        // FHIRPath 3.0.0 convertsToQuantity(), verbatim: "If the unit
        // argument is provided, it should be handled in the same way it is
        // in the toQuantity() function above, except that where an empty
        // result would result, false is returned."
        return _convertsTo(FpFunction.ToQuantity, execContext, focus, exp);
      case FpFunction.IsDateTime:
        return operations.opIs(
          focus,
          [fpContext.factory.string('dateTime')],
          exp,
        );
      case FpFunction.ConvertsToDateTime:
        return _convertsTo(FpFunction.ToDateTime, execContext, focus, exp);
      case FpFunction.IsDate:
        return operations.opIs(
          focus,
          [fpContext.factory.string('date')],
          exp,
        );
      case FpFunction.ConvertsToDate:
        return _convertsTo(FpFunction.ToDate, execContext, focus, exp);
      case FpFunction.IsTime:
        return operations.opIs(
          focus,
          [fpContext.factory.string('time')],
          exp,
        );
      case FpFunction.ConvertsToTime:
        return _convertsTo(FpFunction.ToTime, execContext, focus, exp);
      case FpFunction.ConformsTo:
        return funcConformsTo(execContext, focus, exp);
      case FpFunction.Round:
        return funcRound(execContext, focus, exp);
      case FpFunction.Sqrt:
        return funcSqrt(execContext, focus, exp);
      case FpFunction.Abs:
        return funcAbs(execContext, focus, exp);
      case FpFunction.Ceiling:
        return funcCeiling(execContext, focus, exp);
      case FpFunction.Exp:
        return funcExp(execContext, focus, exp);
      case FpFunction.Floor:
        return funcFloor(execContext, focus, exp);
      case FpFunction.Ln:
        return funcLn(execContext, focus, exp);
      case FpFunction.Log:
        return funcLog(execContext, focus, exp);
      case FpFunction.Power:
        return funcPower(execContext, focus, exp);
      case FpFunction.Sum:
        return funcSum(execContext, focus, exp);
      case FpFunction.Truncate:
        return funcTruncate(execContext, focus, exp);
      case FpFunction.LowBoundary:
        return funcLowBoundary(execContext, focus, exp);
      case FpFunction.HighBoundary:
        return funcHighBoundary(execContext, focus, exp);
      case FpFunction.Precision:
        return funcPrecision(execContext, focus, exp);
      case FpFunction.Custom:
        {
          final params = <List<FhirNode>>[];
          for (final p in exp.parameters) {
            params.add(await engine.execute(execContext, focus, p, true));
          }
          return fpContext.hostServices?.executeFunction(
                engine,
                execContext.appInfo,
                focus,
                exp.name,
                params,
              ) ??
              <FhirNode>[];
        }
      case null:
      case FpFunction.HasTemplateIdOf:
        throw UnimplementedError();
    }
  }

  List<FhirNode> funcEmpty(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return [fpContext.factory.boolean(focus.isEmpty)];
  }

  List<FhirNode> funcNot(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    final v = utilities.asBoolList(focus, exp);

    if (v != FpEquality.null_) {
      result.add(
        fpContext.factory.boolean(v != FpEquality.true_),
      );
    }

    return result;
  }

  Future<List<FhirNode>> funcExists(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    var empty = true;
    final pc = <FhirNode>[];

    for (final f in focus) {
      if (exp.parameters.length == 1) {
        pc
          ..clear()
          ..add(f);
        final v = utilities.asBoolList(
          await engine.execute(
            execContext.changeThis(f, fpContext.worker),
            pc,
            exp.parameters[0],
            true,
          ),
          exp,
        );
        if (v == FpEquality.true_) {
          empty = false;
        }
      } else if (!f.isEmpty()) {
        empty = false;
      }
    }

    return [fpContext.factory.boolean(!empty)];
  }

  Future<List<FhirNode>> funcSubsetOf(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final target = await engine.execute(
      execContext,
      execContext.focusResource == null ? focus : [execContext.focusResource!],
      exp.parameters[0],
      true,
    );
    var valid = true;
    for (final item in focus) {
      fpContext.checkLimits(
        exp,
        null,
        work: target.length,
        limits: execContext.limits,
      );
      var found = false;
      for (final t in target) {
        // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 5.1.8 and
        // 5.1.9: "Membership is determined using the = (Equals) (=)
        // operation." An empty `=` is not membership, as for `in`. Model
        // deep equality (HL7's Java engine uses compareDeep) matched a
        // time with no offset to one in UTC that `=` leaves empty.
        if (utilities.doEquals(item, t) ?? false) {
          found = true;
          break;
        }
      }
      if (!found) {
        valid = false;
        break;
      }
    }

    return [fpContext.factory.boolean(valid)];
  }

  /// isDistinct() and distinct() compare every pair of items with
  /// [FhirPathUtilities.doEquals], which is slow for a big collection.
  /// org.hl7.fhir.core 7.0.10 FHIRPathEngine.equalityKeys gives each item a
  /// key instead when that is exact. Here: when every item is a primitive
  /// with a value that is not a Quantity, date, dateTime, instant, time or
  /// decimal, doEquals compares `primitiveValue` and nothing else, so two
  /// items are equal exactly when their values are. Java also keys
  /// decimals by their canonical number; doEquals reads a decimal by
  /// [FhirPathUtilities.decEqual], so a collection with a decimal is
  /// compared pair by pair.
  ///
  /// Returns a key for each item, or null when the items have to be
  /// compared pair by pair.
  List<String>? _equalityKeys(List<FhirNode> focus) {
    final keys = <String>[];
    for (final b in focus) {
      final v = b.primitiveValue;
      if (!b.isPrimitive ||
          v == null ||
          b.fhirType == 'decimal' ||
          utilities.isQuantityNode(b) ||
          utilities.isDateTimeNode(b) ||
          utilities.isTimeNode(b)) {
        return null;
      }
      keys.add(v);
    }
    return keys;
  }

  List<FhirNode> funcIsDistinct(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    if (focus.isEmpty) {
      return utilities.makeBoolean(true);
    }
    if (focus.length == 1) {
      return utilities.makeBoolean(true);
    }

    final keys = _equalityKeys(focus);
    if (keys != null) {
      return utilities.makeBoolean(keys.toSet().length == keys.length);
    }

    var distinct = true;
    for (var i = 0; i < focus.length; i++) {
      fpContext.checkLimits(
        exp,
        null,
        work: focus.length - i,
        limits: execContext.limits,
      );
      for (var j = i + 1; j < focus.length; j++) {
        // Empty is not the same (see [funcDistinct]).
        if (utilities.doEquals(focus[j], focus[i]) ?? false) {
          distinct = false;
          break;
        }
      }
    }
    return utilities.makeBoolean(distinct);
  }

  List<FhirNode> funcDistinct(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    if (focus.length <= 1) {
      return focus;
    }

    final keys = _equalityKeys(focus);
    if (keys != null) {
      // The loop below keeps the last of a set of equal items, so walk
      // backwards to keep the same ones, in the same order (org.hl7.fhir.core
      // 7.0.10 funcDistinct does the same).
      final seen = <String>{};
      final kept = <FhirNode>[];
      for (var i = focus.length - 1; i >= 0; i--) {
        if (seen.add(keys[i])) kept.add(focus[i]);
      }
      return kept.reversed.toList();
    }

    final result = <FhirNode>[];

    for (var i = 0; i < focus.length; i++) {
      var found = false;
      fpContext.checkLimits(
        exp,
        null,
        work: focus.length - i,
        limits: execContext.limits,
      );

      for (var j = i + 1; j < focus.length; j++) {
        // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 5.1.11,
        // verbatim: "To determine whether two items are the same, the =
        // (Equals) (=) operator is used". An empty `=` (a time with no
        // offset against one with an offset) is not the same, as the union
        // operator reads it. HL7's Java engine returns no items at all.
        if (utilities.doEquals(focus[j], focus[i]) ?? false) {
          found = true;
          break;
        }
      }

      if (!found) {
        result.add(focus[i]);
      }
    }
    return result;
  }

  List<FhirNode> funcCount(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return [fpContext.factory.integer(focus.length)];
  }

  Future<List<FhirNode>> funcWhere(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final pc = <FhirNode>[];
    for (final item in focus) {
      pc
        ..clear()
        ..add(item);
      if (exp.parameters.isEmpty) {
        throw PathEngineException(
          'Where function must have at least one parameter',
        );
      }
      final v = utilities.asBoolList(
        await engine.execute(
          changeThisExecutionContext(execContext, item),
          pc,
          exp.parameters.first,
          true,
        ),
        exp,
      );
      if (v == FpEquality.true_) {
        result.add(item);
      }
    }
    return result;
  }

  Future<List<FhirNode>> funcSelect(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final pc = <FhirNode>[];

    for (var i = 0; i < focus.length; i++) {
      final item = focus[i];
      pc
        ..clear()
        ..add(item);
      result.addAll(
        await engine.execute(
          execContext.changeThis(item, fpContext.worker)..index = i,
          pc,
          exp.parameters[0],
          true,
        ),
      );
      // org.hl7.fhir.core 7.0.10 funcSelect checks the run's budget after
      // each item.
      fpContext.checkLimits(exp, result, limits: execContext.limits);
    }
    return result;
  }

  Future<List<FhirNode>> funcAll(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    if (exp.parameters.length == 1) {
      final pc = <FhirNode>[];
      var all = true;
      for (final item in focus) {
        pc
          ..clear()
          ..add(item);
        final eq = utilities.asBoolList(
          await engine.execute(
            execContext.changeThis(item, fpContext.worker),
            pc,
            exp.parameters[0],
            true,
          ),
          exp,
        );
        if (eq != FpEquality.true_) {
          all = false;
          break;
        }
      }
      result.add(fpContext.factory.boolean(all));
    } else {
      var all = true;
      for (final item in focus) {
        final eq = utilities.asBool(item, true);
        if (eq != FpEquality.true_) {
          all = false;
          break;
        }
      }
      result.add(fpContext.factory.boolean(all));
    }
    return result;
  }

  Future<List<FhirNode>> funcRepeat(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final current = <FhirNode>[...focus];
    final added = <FhirNode>[];
    var more = true;
    var rounds = 0;

    while (more) {
      // org.hl7.fhir.core 7.0.10 funcRepeat: no more than MAX_REPEAT_ROUNDS
      // rounds (FHIRPATH_REPEAT_TOO_MANY_ROUNDS).
      rounds++;
      if (rounds > ExecutionLimits.maxRepeatRounds) {
        throw fpContext.limitException(
          exp,
          'FHIRPATH_REPEAT_TOO_MANY_ROUNDS',
          'repeat() was still finding new items after '
              '${ExecutionLimits.maxRepeatRounds} rounds',
        );
      }
      added.clear();
      final pc = <FhirNode>[];

      for (final item in current) {
        pc
          ..clear()
          ..add(item);

        try {
          // At entry, as org.hl7.fhir.core 7.0.10 funcRepeat evaluates its
          // parameter: `$this` is the item (1.repeat($this + 1)).
          final ex = await engine.execute(
            execContext.changeThis(item, fpContext.worker),
            pc,
            exp.parameters.first,
            true,
          );

          added.addAll(ex);
          fpContext.checkLimits(exp, added, limits: execContext.limits);
        } catch (e) {
          if (e is PathEngineException) {
            rethrow;
          } else {
            throw PathEngineException(
              e.toString(),
              location: exp.opStart,
              expression: exp.toString(),
            );
          }
        }
      }

      more = false;
      current.clear();

      for (final b in added) {
        fpContext.checkLimits(
          exp,
          result,
          work: result.length,
          limits: execContext.limits,
        );
        var isNew = true;

        for (final t in result) {
          if (b.equalsDeep(t)) {
            isNew = false;
            break;
          }
        }

        if (isNew) {
          result.add(b);
          current.add(b);
          more = true;
        }
      }
    }

    return result;
  }

  Future<List<FhirNode>> funcAggregate(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    var total = <FhirNode>[];
    if (exp.parameterCount > 1) {
      total =
          await engine.execute(execContext, focus, exp.parameters[1], false);
    }

    final pc = <FhirNode>[];
    for (final item in focus) {
      final c = execContext.changeThis(item, fpContext.worker)
        ..total = total
        ..next();
      total = await engine.execute(c, pc, exp.parameters[0], true);
    }
    return total;
  }

  Future<List<FhirNode>> funcItem(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final s = utilities.convertListToString(
      await engine.execute(
        execContext,
        _this(execContext),
        exp.parameters[0],
        true,
      ),
    );
    // An index outside the collection gives empty (FHIRPath 3.0.0,
    // Indexer): Java funcItem checks >= 0 and < size (core 7.0.10).
    if (Utilities.isInteger(s)) {
      final index = int.parse(s);
      if (index >= 0 && index < focus.length) {
        result.add(focus[index]);
      }
    }
    return result;
  }

  /// The `as()` FUNCTION form — retained by the FHIRPath spec for backwards
  /// compatibility and implemented by the Java reference (`funcAs`, identical
  /// filter logic to `ofType()`).
  Future<List<FhirNode>> funcAs(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    final result = <FhirNode>[];
    final parameter = expr.parameters[0];
    final tn = parameter.inner != null
        ? '${parameter.name}.${parameter.inner!.name}'
        : parameter.name ?? '';
    // FHIRPath 3.0.0 `as`: "If the identifier cannot be resolved to a valid
    // type identifier, the evaluator will throw an error."
    final rtn = await engine.resolveTypeName(tn);
    if (rtn == null) {
      throw PathEngineException('The type $tn is not valid');
    }

    if (!fpContext.doNotEnforceAsSingletonRule && focus.length > 1) {
      throw PathEngineException(
        'Attempt to use as() on more than one item (${focus.length})',
      );
    }

    for (final b in focus) {
      if (await fpContext.worker.matchesOfType(b, rtn)) {
        result.add(b);
      }
    }
    return result;
  }

  /// `sort()` / `sort(key...)` — port of the Java reference
  /// `FHIRPathBaseSorter`. Each parameter is a per-item sort-key expression,
  /// optionally prefixed with unary `-` for descending. The keys are computed
  /// up front (expression evaluation is async and a Dart comparator cannot
  /// await), then compared with the reference's natural ordering.
  Future<List<FhirNode>> funcSort(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    if (focus.length <= 1) {
      return [...focus];
    }

    // Which parameters are descending (unary minus), and their key
    // expressions.
    final reversed = <bool>[];
    final keyExprs = <ExpressionNode>[];
    for (final p in exp.parameters) {
      if (p.kind == ExpressionNodeKind.unary) {
        reversed.add(true);
        keyExprs.add(p.opNext!);
      } else {
        reversed.add(false);
        keyExprs.add(p);
      }
    }

    // Precompute each item's sort keys (the item itself for a natural sort).
    final keyed = <(FhirNode, List<FhirNode?>)>[];
    for (final item in focus) {
      if (keyExprs.isEmpty) {
        keyed.add((item, [item]));
        continue;
      }
      final keys = <FhirNode?>[];
      for (final keyExpr in keyExprs) {
        final r = await engine.execute(
          changeThisExecutionContext(execContext, item),
          [item],
          keyExpr,
          true,
        );
        if (r.length > 1) {
          throw PathEngineException(
            'Multiple values while evaluating sort criterion '
            '"$keyExpr"',
          );
        }
        keys.add(r.isEmpty ? null : r.first);
      }
      keyed.add((item, keys));
    }

    // Stable, so items that tie keep their input order.
    mergeSort(
      keyed,
      compare: (a, b) {
        // As org.hl7.fhir.core 7.0.10 FHIRPathBaseSorter.compare: each
        // comparison is charged to the run's clock; nothing else checks it
        // while a big collection is sorted.
        fpContext.checkLimits(exp, null, limits: execContext.limits);
        if (keyExprs.isEmpty) {
          return _compareNatural(a.$2[0], b.$2[0], null);
        }
        for (var i = 0; i < keyExprs.length; i++) {
          final res = _compareNatural(a.$2[i], b.$2[i], keyExprs[i].toString());
          if (res != 0) {
            return reversed[i] ? -res : res;
          }
        }
        return 0;
      },
    );
    return keyed.map((e) => e.$1).toList();
  }

  static const Set<String> _sortableTypeNames = {
    'integer', 'unsignedInt', 'positiveInt', 'decimal', 'boolean', //
    'date', 'dateTime', 'time', 'instant', //
    'string', 'code', 'url', 'uri', 'uuid', 'oid', 'canonical', 'integer64',
  };

  static const Set<String> _sortIntegerNames = {
    'integer',
    'unsignedInt',
    'positiveInt',
    'integer64',
  };

  static const Set<String> _sortDateNames = {'date', 'dateTime', 'instant'};

  static const Set<String> _sortStringNames = {
    'string',
    'code',
    'url',
    'uri',
    'uuid',
    'oid',
    'canonical',
  };

  /// Natural ordering for sort keys — verbatim port of the Java reference
  /// `FHIRPathBaseSorter.compareNatural` (including its deliberate reversed
  /// boolean comparison; a missing key sorts last), except that dates and
  /// times sort by time.
  int _compareNatural(FhirNode? o1, FhirNode? o2, String? sorter) {
    if (o1 == null && o2 == null) {
      return 0;
    }
    // A missing key sorts last, as in Java and as HL7's testSort10
    // expects (`Patient.name.sort(-family, ...)` puts the name with no
    // family first). The continuous build's sort() text (3.1.0-ballot,
    // read 2026-12-14) says "An empty value is considered lower than all
    // other values", which fails testSort10; that text also uses another
    // syntax (`asc`/`desc`), so this follows the tests.
    if (o1 == null) {
      return 1;
    }
    if (o2 == null) {
      return -1;
    }
    if (!_sortComparableTypes(o1.fhirType, o2.fhirType)) {
      throw PathEngineException(
        sorter == null
            ? 'The types ${o1.fhirType} and ${o2.fhirType} cannot be sorted '
                'in a natural sort'
            : 'The types ${o1.fhirType} and ${o2.fhirType} cannot be sorted '
                'for the sort criterion "$sorter"',
      );
    }
    final s1 = o1.primitiveValue!;
    final s2 = o2.primitiveValue!;
    if (_sortIntegerNames.contains(o1.fhirType)) {
      return int.parse(s1).compareTo(int.parse(s2));
    } else if (o1.fhirType == 'decimal') {
      return double.parse(s1).compareTo(double.parse(s2));
    } else if (o1.fhirType == 'boolean') {
      return s2.compareTo(s1); // order is deliberately reverse
    } else if (_sortDateNames.contains(o1.fhirType)) {
      return _compareDates(s1, s2, sorter, SystemDateTime.compareStrings);
    } else if (o1.fhirType == 'time') {
      return _compareDates(s1, s2, sorter, SystemTime.compareStrings);
    } else {
      return FhirPathUtilities.compareByCharacter(s1, s2);
    }
  }

  /// Two dates, date-times or times in time order. FHIRPath continuous build
  /// (build.fhir.org/ig/HL7/FHIRPath, 3.1.0-ballot, read 2026-12-14),
  /// sort(), verbatim: "the sort uses the default ordering for the type of
  /// data in the input collection, using the same comparison semantics as
  /// defined for the equals (=) and comparison operators (>, >=, <, <=)",
  /// and "Values that would result in comparison errors must be filtered
  /// from the collection prior to sorting." So a pair the operators cannot
  /// order (a date against a time that day: `<=` and `>=` empty) is an
  /// error. Java's
  /// FHIRPathBaseSorter compares the text, which put 06:00:00Z before
  /// 10:00:00+05:00 (05:00Z).
  int _compareDates(
    String s1,
    String s2,
    String? sorter,
    bool? Function(String, String, TemporalComparator) compare,
  ) {
    bool? c(TemporalComparator op) => compare(s1, s2, op);
    if (c(TemporalComparator.lessThan) ?? false) return -1;
    if (c(TemporalComparator.greaterThan) ?? false) return 1;
    // Neither before nor after: equal by `=`, or the same moment where
    // `=` is empty (10:00 with no offset against the same moment in UTC:
    // `<=` and `>=` are true, HL7's testEquality23 makes `=` empty). Both
    // tie, and the next key decides. That text counts items equal "if and
    // only if the equals (=) operator returns true", which would stop at
    // the second kind; but then the order is not consistent (A ties B, B
    // ties C, and C sorts before A), and the result depends on the input
    // order.
    if ((c(TemporalComparator.lessThanEqual) ?? false) &&
        (c(TemporalComparator.greaterThanEqual) ?? false)) {
      return 0;
    }
    throw PathEngineException(
      sorter == null
          ? 'The values $s1 and $s2 have no order in a natural sort'
          : 'The values $s1 and $s2 have no order for the sort criterion '
              '"$sorter"',
    );
  }

  /// Whether two key types belong to the same sortable family — verbatim
  /// port of the Java reference `FHIRPathBaseSorter.isComparableTypes`.
  bool _sortComparableTypes(String t1, String t2) {
    if (!_sortableTypeNames.contains(t1) || !_sortableTypeNames.contains(t2)) {
      return false;
    }
    if (_sortIntegerNames.contains(t1) && _sortIntegerNames.contains(t2)) {
      return true;
    }
    if (t1 == 'boolean' && t2 == 'boolean') {
      return true;
    }
    if (t1 == 'decimal' && t2 == 'decimal') {
      return true;
    }
    if (t1 == 'time' && t2 == 'time') {
      return true;
    }
    if (_sortDateNames.contains(t1) && _sortDateNames.contains(t2)) {
      return true;
    }
    if (_sortStringNames.contains(t1) && _sortStringNames.contains(t2)) {
      return true;
    }
    return false;
  }

  Future<List<FhirNode>> funcOfType(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    final result = <FhirNode>[];
    final p = expr.parameters.first;
    final tn = p.inner != null ? '${p.name}.${p.inner!.name}' : p.name ?? '';
    // Java funcOfType: a name that resolves to no type is an error. The
    // FHIRPath 3.0.0 text (hl7.org/fhirpath/STU3, is and as, read
    // 2026-12-20) gives the error for `is` and `as`; for `is`, Java and
    // HL7's testTypeNames 35 and 36 give false instead.
    final rtn = await engine.resolveTypeName(tn);
    if (rtn == null) {
      throw PathEngineException('The type $tn is not valid');
    }

    for (final b in focus) {
      if (await fpContext.worker.matchesOfType(b, rtn)) {
        result.add(b);
      }
    }

    return result;
  }

  Future<List<FhirNode>> funcIs(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    if (focus.isEmpty || focus.length > 1) {
      return utilities.makeNull();
    }

    final texp = expr.parameters[0];
    if (texp.kind != ExpressionNodeKind.name) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_PARAM_WRONG',
        [
          texp.kind!,
          '0',
          'is',
        ],
      );
    }

    if (texp.inner != null) {
      if (texp.inner!.kind != ExpressionNodeKind.name) {
        throw fpContext.makeException(
          expr,
          'FHIRPATH_PARAM_WRONG',
          [
            texp.kind!,
            '1',
            'is',
          ],
        );
      }
    }
    // Java funcIs: an unresolvable name gives false.
    final rtn = await engine.resolveTypeName(
      texp.inner != null ? '${texp.name}.${texp.inner!.name}' : texp.name ?? '',
    );
    if (rtn == null) {
      return utilities.makeBoolean(false);
    }
    final ns = rtn.substring(0, rtn.indexOf('.'));
    final n = rtn.substring(rtn.indexOf('.') + 1);

    // The one type-membership predicate (System-vs-FHIR namespace, System-value
    // distinction, FHIR subtype hierarchy) lives binding-side on the worker.
    return utilities.makeBoolean(
      await fpContext.worker.isValueOfType(focus.first, ns, n),
    );
  }

  List<FhirNode> funcSingle(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.length == 1) {
      return focus;
    } else if (focus.isEmpty) {
      return [];
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_NO_COLLECTION', [
        'single',
        focus.length,
      ]);
    }
  }

  List<FhirNode> funcFirst(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return focus.isNotEmpty ? [focus.first] : [];
  }

  List<FhirNode> funcLast(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return focus.isNotEmpty ? [focus.last] : [];
  }

  List<FhirNode> funcTail(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return focus.length > 1 ? focus.sublist(1) : [];
  }

  Future<List<FhirNode>> funcSkip(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final n1 = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.integer,
    );
    // HL7's funcSkip: no number, no result
    if (n1.isEmpty) return [];
    final i1 = int.parse(n1.first.primitiveValue.toString());

    if (focus.length <= i1) {
      return [];
    }

    return focus.sublist(i1 < 0 ? 0 : i1);
  }

  Future<List<FhirNode>> funcTake(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final n1 = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.integer,
    );
    // HL7's funcTake: no number, no result
    if (n1.isEmpty) return [];
    final i1 = int.parse(n1.first.primitiveValue ?? '0');

    final result = <FhirNode>[];
    for (var i = 0; i < focus.length && i < i1; i++) {
      result.add(focus[i]);
    }
    return result;
  }

  Future<List<FhirNode>> funcUnion(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // org.hl7.fhir.core 7.0.10 funcUnion checks the run's budget for each
    // item, counting the items it compares against.
    final result = <FhirNode>[];
    for (final item in focus) {
      fpContext.checkLimits(
        exp,
        result,
        work: result.length,
        limits: execContext.limits,
      );
      if (!utilities.doContains(result, item)) {
        result.add(item);
      }
    }

    final other = exp.parameters.isEmpty
        ? <FhirNode>[]
        : await engine.execute(
            execContext,
            _this(execContext),
            exp.parameters[0],
            true,
          );

    for (final item in other) {
      fpContext.checkLimits(
        exp,
        result,
        work: result.length,
        limits: execContext.limits,
      );
      if (!utilities.doContains(result, item)) {
        result.add(item);
      }
    }
    return result;
  }

  Future<List<FhirNode>> funcCombine(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = List<FhirNode>.from(focus);
    final other = exp.parameters.isEmpty
        ? <FhirNode>[]
        : await engine.execute(
            execContext,
            _this(execContext),
            exp.parameters[0],
            true,
          );

    result.addAll(other);
    return result;
  }

  Future<List<FhirNode>> funcIntersect(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final other = await engine.execute(
      execContext,
      _this(execContext),
      exp.parameters[0],
      true,
    );

    for (final item in focus) {
      // As org.hl7.fhir.core 7.0.10 funcIntersect.
      fpContext.checkLimits(
        exp,
        result,
        work: result.length + other.length,
        limits: execContext.limits,
      );
      if (!utilities.doContains(result, item) &&
          utilities.doContains(other, item)) {
        result.add(item);
      }
    }
    return result;
  }

  Future<List<FhirNode>> funcExclude(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final other = await engine.execute(
      execContext,
      execContext.focusResource == null ? focus : [execContext.focusResource!],
      exp.parameters[0],
      true,
    );

    for (final item in focus) {
      // As org.hl7.fhir.core 7.0.10 funcExclude.
      fpContext.checkLimits(
        exp,
        result,
        work: other.length,
        limits: execContext.limits,
      );
      if (!utilities.doContains(other, item)) {
        result.add(item);
      }
    }
    return result;
  }

  /// FHIRPath 3.0 coalesce(value : collection, [value : collection, ...]):
  /// "returns the first non-empty collection from the arguments. If all
  /// arguments are empty collections, the result is an empty collection",
  /// and "arguments after the first non-empty argument are not evaluated".
  /// Each argument is evaluated against the focus, as Java funcCoalesce does.
  Future<List<FhirNode>> funcCoalesce(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    for (final p in exp.parameters) {
      final pc = await engine.execute(execContext, focus, p, true);
      if (pc.isNotEmpty) {
        return pc;
      }
    }
    return [];
  }

  Future<List<FhirNode>> funcIif(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    if (focus.length > 1) {
      throw fpContext.makeException(
        exp,
        'FHIRPATH_NO_COLLECTION',
        ['iif', focus.length],
      );
    }

    final n1 = await engine.execute(
      focus.isEmpty
          ? execContext
          : execContext.changeThis(focus.first, fpContext.worker),
      focus,
      exp.parameters[0],
      true,
    );

    final v = utilities.asBoolList(n1, exp);
    if (v == FpEquality.true_) {
      return engine.execute(execContext, focus, exp.parameters[1], true);
    } else if (exp.parameters.length < 3) {
      return [];
    } else {
      return engine.execute(execContext, focus, exp.parameters[2], true);
    }
  }

  List<FhirNode> funcLower(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    if (focus.length == 1 &&
        (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
            fpContext.doImplicitStringConversion)) {
      final s = utilities.convertToString(focus.first);
      if (s.isNotEmpty) {
        result.add(fpContext.factory.string(s.toLowerCase()));
      }
    }
    return result;
  }

  List<FhirNode> funcUpper(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    if (focus.length == 1 &&
        (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
            fpContext.doImplicitStringConversion)) {
      final s = utilities.convertToString(focus.first);
      if (s.isNotEmpty) {
        result.add(fpContext.factory.string(s.toUpperCase()));
      }
    }
    return result;
  }

  List<FhirNode> funcToChars(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    if (focus.length == 1 &&
        (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
            fpContext.doImplicitStringConversion)) {
      final s = utilities.convertToString(focus.first);
      // One item per character (Unicode scalar value): FHIRPath 3.0.0,
      // toChars(), "don't split the surrogate pairs as separate
      // characters".
      for (final c in s.runes) {
        result.add(fpContext.factory.string(String.fromCharCode(c)));
      }
    }
    return result;
  }

  /// Evaluates the argument [index] of [exp], a parameter that takes a
  /// single value of one type. FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en,
  /// read 2026-12-19), Functions, verbatim: "If a function expects the
  /// argument passed to a parameter to be a single value (e.g.
  /// startsWith(prefix: String)) and it is passed an argument that
  /// evaluates to a collection with multiple items, or to a collection with
  /// an item that is not of the required type (or cannot be converted to
  /// the required type), the evaluation of the expression will end and an
  /// error will be signaled to the calling environment." Firely SDK 5.13.4,
  /// fhirpath.js 6.0.0 and fhirpathpy 3.0.3 each raise it for
  /// split(',' | ';') and startsWith('a' | 'b'); Firely and fhirpath.js for
  /// lowBoundary('a') (run 2026-12-19). An empty or value-less argument
  /// comes back empty, for the caller's empty rule.
  Future<List<FhirNode>> _singleArg(
    ExecutionContext execContext,
    List<FhirNode> context,
    ExpressionNode exp,
    int index,
    _ArgType type,
  ) async {
    final nl = utilities.valued(
      await engine.execute(execContext, context, exp.parameters[index], true),
    );
    if (nl.length > 1) {
      throw fpContext.makeException(exp, 'FHIRPATH_WRONG_PARAM_TYPE', [
        exp.name ?? '',
        '$index',
        'Multiple Values',
        type.label,
      ]);
    }
    if (nl.isNotEmpty) {
      final ok = switch (type) {
        _ArgType.string => nl.first.hasType(fpContext.FHIR_TYPES_STRING) ||
            fpContext.doImplicitStringConversion,
        _ArgType.integer => nl.first.hasType(_integerTypes),
        _ArgType.number => nl.first.hasType([..._integerTypes, 'decimal']),
      };
      if (!ok) {
        throw fpContext.makeException(exp, 'FHIRPATH_WRONG_PARAM_TYPE', [
          exp.name ?? '',
          '$index',
          nl.first.fhirType,
          type.label,
        ]);
      }
    }
    return nl;
  }

  static const List<String> _integerTypes = [
    'integer',
    'unsignedInt',
    'positiveInt',
  ];

  Future<List<FhirNode>> funcLastIndexOf(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19),
    // lastIndexOf(substring : String) : Integer, verbatim: "Returns the
    // 0-based index of the last position substring is found in the input
    // string, or -1 if it is not found. The returned index is measured in
    // characters (Unicode scalar values). If substring is an empty string
    // (''), the function returns the length of the string. If the input or
    // substring is empty ({ }), the result is empty ({ })." fhirpath.js
    // 6.0.0 agrees on the spec's examples (run 2026-12-19).
    final swb = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (focus.isEmpty || swb.isEmpty) return [];
    final s = utilities.convertToString(focus.first);
    final sw = utilities.convertToString(swb.first);
    if (sw.isEmpty) return [fpContext.factory.integer(s.runes.length)];
    final at = s.lastIndexOf(sw);
    return [
      fpContext.factory.integer(at < 0 ? -1 : s.substring(0, at).runes.length),
    ];
  }

  Future<List<FhirNode>> funcIndexOf(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final swb = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    final sw = utilities.convertListToString(swb);

    if (focus.isEmpty || swb.isEmpty) {
      // Empty focus or empty parameter propagates to an empty result
      // (Java reference funcIndexOf; official testIndexOf4-6).
    } else if (sw.isEmpty) {
      result.add(fpContext.factory.integer(0));
    } else if (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
        fpContext.doImplicitStringConversion) {
      final s = utilities.convertToString(focus.first);
      // FHIRPath 3.0.0, indexOf(): "The returned index is measured in
      // characters (Unicode scalar values)".
      final at = s.indexOf(sw);
      result.add(
        fpContext.factory
            .integer(at < 0 ? -1 : s.substring(0, at).runes.length),
      );
    }
    return result;
  }

  Future<List<FhirNode>> funcSubstring(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    // HL7's funcSubstring: no input, nothing evaluated; no start, no
    // result; no length, the rest of the string
    if (focus.isEmpty) return result;
    final n1 = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.integer,
    );
    if (n1.isEmpty) return result;
    final i1 = int.parse(n1.first.primitiveValue ?? '0');
    var i2 = -1;

    if (exp.parameterCount == 2) {
      final n2 = await _singleArg(
        execContext,
        _this(execContext),
        exp,
        1,
        _ArgType.integer,
      );
      if (n2.isEmpty) {
        i2 = 1 << 31;
      } else if (!n2.first.isPrimitive || !n2.first.primitiveValue!.isInteger) {
        return [];
      } else {
        i2 = int.parse(n2.first.primitiveValue ?? '-1');
      }
    }

    if (focus.length == 1 &&
        (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
            fpContext.doImplicitStringConversion)) {
      // FHIRPath 3.0.0, substring(): "Both start and length are measured
      // in characters (Unicode scalar values)."
      final chars = utilities.convertToString(focus.first).runes.toList();
      if (i1 < 0 || i1 >= chars.length) {
        return [];
      }

      final s = String.fromCharCodes(
        (exp.parameterCount == 2)
            ? chars.sublist(i1, (i1 + i2).clamp(i1, chars.length))
            : chars.sublist(i1),
      );

      // "If a negative or zero length is provided, the function returns an
      // empty string ('')": 'abcdefg'.substring(3, 0) is '', not empty.
      result.add(fpContext.factory.string(s));
    }
    return result;
  }

  Future<List<FhirNode>> funcStartsWith(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final swb = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    final sw = utilities.convertListToString(swb);

    if (focus.isEmpty || swb.isEmpty) {
      return result;
    }

    if (sw.isEmpty) {
      result.add(fpContext.factory.boolean(true));
    } else if (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
        fpContext.doImplicitStringConversion) {
      final s = utilities.convertToString(focus.first);
      result.add(fpContext.factory.boolean(s.startsWith(sw)));
    }
    return result;
  }

  Future<List<FhirNode>> funcEndsWith(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final swb = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    final sw = utilities.convertListToString(swb);

    if (focus.isEmpty || swb.isEmpty) {
      return result;
    }

    if (sw.isEmpty) {
      result.add(fpContext.factory.boolean(true));
    } else if (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
        fpContext.doImplicitStringConversion) {
      final s = utilities.convertToString(focus.first);
      result.add(fpContext.factory.boolean(s.endsWith(sw)));
    }
    return result;
  }

  Future<List<FhirNode>> funcMatches(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final swb = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    final sw = utilities.convertListToString(swb);

    if (focus.isEmpty || swb.isEmpty) {
      return result;
    } else if (focus.length == 1 && sw.isNotEmpty) {
      final st = utilities.convertToString(focus.first);
      if (st.isEmpty) {
        result.add(fpContext.factory.boolean(false));
      } else {
        final regExp = _characterRegExp(sw, dotAll: true);
        final match = await _hasMatch(regExp, st, sw, exp);
        result.add(fpContext.factory.boolean(match));
      }
    } else {
      result.add(fpContext.factory.boolean(false));
    }
    return result;
  }

  /// matchesFull(regex : String, [flags : String]) : Boolean. FHIRPath 3.0.0
  /// (hl7.org/fhirpath/STU3/en, matchesFull): true "when the value
  /// completely matches the given regular expression (implying that the
  /// start/end of line markers ^, $ are always surrounding the regex
  /// expression provided)", in 'single line' mode; an empty input or regex
  /// gives empty; several items, or a flag other than `i` or `m`, are an
  /// error. String Manipulation: "If there is more than one item, or an item
  /// that is not a String, the evaluation of the expression will end and
  /// signal an error". The spec orders none of these; an empty input is
  /// checked before the flags, as HL7's fhirpath.js does.
  Future<List<FhirNode>> funcMatchesFull(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    if (focus.length > 1) {
      throw fpContext.makeException(
        exp,
        'FHIRPATH_NO_COLLECTION',
        ['matchesFull', focus.length],
      );
    }
    final regexB = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (focus.isEmpty || regexB.isEmpty) {
      return <FhirNode>[];
    }
    if (!focus.first.hasType(fpContext.FHIR_TYPES_STRING) &&
        !fpContext.doImplicitStringConversion) {
      throw fpContext.makeException(exp, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'matchesFull',
        '(focus)',
        focus.first.fhirType,
        'String',
      ]);
    }
    final flags = exp.parameters.length > 1
        ? _regexFlags(
            'matchesFull',
            exp,
            await _singleArg(
              execContext,
              _this(execContext),
              exp,
              1,
              _ArgType.string,
            ),
          )
        : (caseSensitive: true, multiLine: false);
    final regex = utilities.convertListToString(regexB);
    final RegExp whole;
    try {
      // The pattern is compiled on its own first, so one that is not valid
      // alone (an unbalanced ')') cannot become valid inside the markers.
      _characterRegExp(regex, dotAll: true);
      whole = _characterRegExp(
        '^(?:$regex)\$',
        dotAll: true,
        caseSensitive: flags.caseSensitive,
        multiLine: flags.multiLine,
      );
    } on FormatException catch (e) {
      throw PathEngineException(
        "matchesFull: '$regex' is not a valid regular expression: "
        '${e.message}',
        location: exp.start,
        expression: exp.toString(),
        cause: e,
      );
    }
    return [
      fpContext.factory.boolean(
        await _hasMatch(
          whole,
          utilities.convertToString(focus.first),
          regex,
          exp,
        ),
      ),
    ];
  }

  /// [re].hasMatch([input]) under org.hl7.fhir.core 7.0.10's regex deadline
  /// (FHIRPathEngine.regexTimeoutMillis, 500 ms): a match that runs past it
  /// is an error, "Timeout evaluating regex: " and the pattern, as Java's
  /// funcMatches and funcMatchesFull fail.
  Future<bool> _hasMatch(
    RegExp re,
    String input,
    String source,
    ExpressionNode exp,
  ) async {
    fpContext.checkLimitsNow(exp);
    final found = await regexHasMatch(re, input, fpContext.regexTimeoutMillis);
    if (found == null) throw _regexTimeout(source, exp);
    return found;
  }

  PathEngineException _regexTimeout(String source, ExpressionNode exp) =>
      PathEngineException(
        'Timeout evaluating regex: $source',
        location: exp.start,
        expression: exp.toString(),
      );

  /// The flags parameter of matchesFull (matches and replaceMatches do not
  /// take one yet).
  ({bool caseSensitive, bool multiLine}) _regexFlags(
    String function,
    ExpressionNode exp,
    List<FhirNode> flagsB,
  ) {
    if (flagsB.length > 1) {
      throw fpContext.makeException(exp, 'FHIRPATH_WRONG_PARAM_TYPE', [
        function,
        '2',
        'Multiple Values',
        'String',
      ]);
    }
    final flags = utilities.convertListToString(flagsB);
    for (final c in flags.split('')) {
      if (c != 'i' && c != 'm') {
        throw PathEngineException(
          "$function: the flags parameter '$flags' contains '$c'; "
          "only 'i' and 'm' are defined",
          location: exp.start,
          expression: exp.toString(),
        );
      }
    }
    return (
      caseSensitive: !flags.contains('i'),
      multiLine: flags.contains('m')
    );
  }

  Future<List<FhirNode>> funcReplaceMatches(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final regexB = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    final regex = utilities.convertListToString(regexB);
    final replB = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      1,
      _ArgType.string,
    );
    final repl = utilities.convertListToString(replB);

    if (focus.isEmpty || regexB.isEmpty || replB.isEmpty) {
      return result;
    }

    if (focus.length == 1 && !Utilities.noString(regex)) {
      if (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
          fpContext.doImplicitStringConversion) {
        final s = utilities.convertToString(focus.first);
        // As org.hl7.fhir.core 7.0.10 funcReplaceMatches: under the regex
        // deadline (RegexTimeout.replaceAllWithLimit, 500 ms), and no longer
        // than the run's string limit (FHIRPATH_STRING_TOO_LONG).
        fpContext.checkLimitsNow(exp);
        final max = ExecutionLimits.current?.maxStringLength ?? 0;
        final replaced = await regexReplaceAll(
          _characterRegExp(regex),
          s,
          repl,
          max,
          fpContext.regexTimeoutMillis,
        );
        if (replaced == null) throw _regexTimeout(regex, exp);
        if (identical(replaced, tooLong)) {
          throw fpContext.stringTooLong(exp, max);
        }
        result.add(fpContext.factory.string(replaced as String));
      }
    } else {
      // A blank pattern (or non-singleton focus) returns the input unchanged
      // (Java reference funcReplaceMatches; official testReplaceMatches2).
      result.add(
        fpContext.factory.string(utilities.convertToString(focus.first)),
      );
    }
    return result;
  }

  Future<List<FhirNode>> funcContains(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final swb = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    final sw = utilities.convertListToString(swb);

    if (focus.length != 1 || swb.length != 1) {
      return result;
    } else if (sw.isEmpty) {
      result.add(fpContext.factory.boolean(true));
    } else if (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
        fpContext.doImplicitStringConversion) {
      final st = utilities.convertToString(focus.first);
      result.add(fpContext.factory.boolean(st.contains(sw)));
    }
    return result;
  }

  Future<List<FhirNode>> funcReplace(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final tB = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    final t = utilities.convertListToString(tB);
    final rB = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      1,
      _ArgType.string,
    );
    final r = utilities.convertListToString(rB);

    if (focus.isEmpty || tB.isEmpty || rB.isEmpty) {
      return result;
    }

    if (focus.length == 1 &&
        (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
            fpContext.doImplicitStringConversion)) {
      final f = utilities.convertToString(focus.first);
      if (f.isEmpty) {
        result.add(fpContext.factory.string(''));
      } else {
        // As org.hl7.fhir.core 7.0.10 funcReplace: how long the result will
        // be is checked before it is made.
        fpContext.checkLength(exp, _replacedLength(f, t, r));
        // An empty pattern matches between characters (Unicode scalar
        // values), never inside a surrogate pair: FHIRPath 3.0.0,
        // replace(), "'a\uD83D\uDD25c'.replace('', 'x') // 'xax🔥xcx'".
        result.add(
          fpContext.factory.string(
            t.isEmpty
                ? '$r${f.runes.map(String.fromCharCode).join(r)}$r'
                : f.replaceAll(t, r),
          ),
        );
      }
    } else {
      throw fpContext.makeException(
        exp,
        'FHIRPATH_NO_COLLECTION',
        ['replace', focus.length],
      );
    }
    return result;
  }

  /// How long `f.replace(t, r)` will be, without making it
  /// (org.hl7.fhir.core 7.0.10 replacedLength). An empty [t] matches
  /// between Unicode scalar values, as [funcReplace] reads it.
  static int _replacedLength(String f, String t, String r) {
    if (t.isEmpty) return f.length + (f.runes.length + 1) * r.length;
    var count = 0;
    var i = f.indexOf(t);
    while (i >= 0) {
      count++;
      i = f.indexOf(t, i + t.length);
    }
    return f.length + count * (r.length - t.length);
  }

  List<FhirNode> funcLength(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    if (focus.length == 1 &&
        (focus.first.hasType(fpContext.FHIR_TYPES_STRING) ||
            fpContext.doImplicitStringConversion)) {
      final s = utilities.convertToString(focus.first);
      // FHIRPath 3.0.0, length(): "Returns the number of characters
      // (Unicode scalar values) in the input string."
      result.add(fpContext.factory.integer(s.runes.length));
    }
    return result;
  }

  List<FhirNode> funcChildren(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    for (final b in focus) {
      engine.getChildrenByName(
        b,
        '*',
        result,
        holders: execContext.holders,
      );
    }
    return result;
  }

  List<FhirNode> funcDescendants(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    final current = <FhirNode>[...focus];
    final added = <FhirNode>[];
    var more = true;
    while (more) {
      added.clear();
      for (final item in current) {
        engine.getChildrenByName(
          item,
          '*',
          added,
          holders: execContext.holders,
        );
        // As org.hl7.fhir.core 7.0.10 funcDescendants.
        fpContext.checkLimits(exp, added, limits: execContext.limits);
      }
      more = added.isNotEmpty;
      result.addAll(added);
      fpContext.checkLimits(exp, result, limits: execContext.limits);
      current
        ..clear()
        ..addAll(added);
    }
    return result;
  }

  Future<List<FhirNode>> funcMemberOf(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final nl = await engine.execute(
      execContext,
      _this(execContext),
      exp.parameters[0],
      true,
    );

    if (nl.length != 1 || focus.length != 1) {
      return [];
    }

    final url = nl.first.primitiveValue;
    if (url == null) {
      return [];
    }
    final vs = fpContext.hostServices != null
        ? await fpContext.hostServices!
            .resolveValueSet(engine, execContext.appInfo, url)
        : await fpContext.worker.fetchValueSet(url);

    if (vs == null) {
      // The spec is explicit: "If the valueset cannot be resolved as a uri to
      // a value set, an error is thrown." Returning empty instead makes
      // `where(code.memberOf(...)).count()` answer 0, which is
      // indistinguishable from a genuine none — a caller cannot tell "nothing
      // matched" from "nobody could look".
      throw PathEngineException(
        'Unable to resolve value set $url',
        location: exp.start,
        expression: exp.toString(),
      );
    }

    // `memberOf` asks one question: is this code IN this value set. The spec
    // is worded as membership throughout — "returns true if the code is a
    // member of the given valueset", "returns true if any code in the concept
    // is a member of the given valueset" — and says nothing about the code
    // also being valid in its own code system.
    //
    // That difference decides real answers. A value set enumerating SNOMED
    // concepts is answerable from the enumeration alone, and SNOMED is
    // licensed, so no offline deployment has the code system to hand. Asking
    // the wider question there produces `false` for a code that is plainly
    // listed in the value set — a confident wrong answer, and silent.
    final options = fpContext.terminologyServiceOptions.withCheckValueSetOnly();

    final l = focus.first;
    if (['code', 'string', 'uri'].contains(l.fhirType)) {
      final result = await fpContext.worker.validateCodeForCodingValue(
        // A bare code carries no system, so the system is taken from the value
        // set — which is why the spec qualifies this case with "so long as the
        // valueset only contains one codesystem".
        options.withGuessSystem(),
        l,
        vs,
      );
      return utilities.makeBoolean(
        result.isOk,
      );
    } else if (l.fhirType == 'Coding') {
      final result = await fpContext.worker.validateCodeForCodingValue(
        options,
        l,
        vs,
      );
      return utilities.makeBoolean(
        result.isOk,
      );
    } else if (l.fhirType == 'CodeableConcept') {
      final result = await fpContext.worker.validateCodeForCodeableConceptValue(
        options,
        l,
        vs,
      );
      return utilities.makeBoolean(result.isOk);
    }
    return [];
  }

  Future<List<FhirNode>> funcTrace(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final nl = await engine.execute(
      execContext,
      _this(execContext),
      exp.parameters[0],
      true,
    );
    final name = nl.first.primitiveValue.toString();

    if (exp.parameters.length == 2) {
      final n2 = await engine.execute(
        execContext,
        _this(execContext),
        exp.parameters[1],
        true,
      );
      writeToLog(name, n2);
    } else {
      writeToLog(name, focus);
    }
    return focus;
  }

  Future<List<FhirNode>> funcDefineVariable(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final nl =
        await engine.execute(execContext, focus, exp.parameters[0], true);
    final name = nl.first.primitiveValue.toString();
    // AWAITED. This was `engine.execute(...)` with no await, so the
    // two-parameter form stored a Future rather than the value it resolves
    // to. setDefinedVariable takes `dynamic`, so nothing complained and every
    // use of defineVariable(name, expression) was quietly wrong: the variable
    // was never equal to anything and the expression returned nothing.
    final value = exp.parameters.length == 2
        ? await engine.execute(execContext, focus, exp.parameters[1], true)
        : focus;

    execContext.setDefinedVariable(name, value, fpContext.worker);
    return focus;
  }

  Future<List<FhirNode>> funcCheck(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    final n1 =
        await engine.execute(execContext, focus, expr.parameters[0], true);

    if (!utilities.convertToBoolean(n1)) {
      final n2 =
          await engine.execute(execContext, focus, expr.parameters[1], true);
      final name = n2.first.primitiveValue.toString();
      throw FhirPathException('Check failed for $name');
    }
    return focus;
  }

  List<FhirNode> funcToday(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return <FhirNode>[fpContext.factory.todayFrom(EvaluationClock.now())];
  }

  List<FhirNode> funcNow(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return <FhirNode>[fpContext.factory.nowFrom(EvaluationClock.now())];
  }

  List<FhirNode> funcTimeOfDay(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return <FhirNode>[fpContext.factory.timeOfDayFrom(EvaluationClock.now())];
  }

  Future<List<FhirNode>> funcAllFalse(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    if (exp.parameters.length == 1) {
      var all = true;
      final pc = <FhirNode>[];
      for (final item in focus) {
        pc
          ..clear()
          ..add(item);
        final res =
            await engine.execute(execContext, pc, exp.parameters.first, true);
        final v = utilities.asBoolList(res, exp);
        if (v != FpEquality.false_) {
          // Assuming FpEquality.falseValue corresponds to `FpEquality.False`
          all = false;
          break;
        }
      }
      result.add(fpContext.factory.boolean(all));
    } else {
      var all = true;
      for (final item in focus) {
        if (!utilities.canConvertToBoolean(item)) {
          throw PathEngineException(
            "Unable to convert '${utilities.convertToString(item)}' "
            'to a boolean',
          );
        }

        final v = utilities.asBool(item, true);
        if (v != FpEquality.false_) {
          all = false;
          break;
        }
      }
      result.add(fpContext.factory.boolean(all));
    }
    return result;
  }

  Future<List<FhirNode>> funcAnyFalse(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    if (exp.parameters.length == 1) {
      var any = false;
      final pc = <FhirNode>[];
      for (final item in focus) {
        pc
          ..clear()
          ..add(item);
        final res =
            await engine.execute(execContext, pc, exp.parameters.first, true);
        final v = utilities.asBoolList(res, exp);
        if (v == FpEquality.false_) {
          any = true;
          break;
        }
      }
      result.add(fpContext.factory.boolean(any));
    } else {
      var any = false;
      for (final item in focus) {
        if (!utilities.canConvertToBoolean(item)) {
          throw PathEngineException(
            "Unable to convert '${utilities.convertToString(item)}' "
            'to a boolean',
          );
        }

        final v = utilities.asBool(item, true);
        if (v == FpEquality.false_) {
          any = true;
          break;
        }
      }
      result.add(fpContext.factory.boolean(any));
    }
    return result;
  }

  Future<List<FhirNode>> funcAnyTrue(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];

    if (exp.parameters.length == 1) {
      var any = false;
      final pc = <FhirNode>[];

      for (final item in focus) {
        pc
          ..clear()
          ..add(item);
        final res =
            await engine.execute(execContext, pc, exp.parameters[0], true);
        final v = utilities.asBoolList(res, exp);
        if (v == FpEquality.true_) {
          any = true;
          break;
        }
      }
      result.add(fpContext.factory.boolean(any));
    } else {
      var any = false;
      for (final item in focus) {
        if (!utilities.canConvertToBoolean(item)) {
          throw PathEngineException(
            "Unable to convert '${utilities.convertToString(item)}' "
            'to a boolean',
          );
        }
        final v = utilities.asBool(item, true);
        if (v == FpEquality.true_) {
          any = true;
          break;
        }
      }
      result.add(fpContext.factory.boolean(any));
    }
    return result;
  }

  Future<List<FhirNode>> funcAllTrue(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];

    if (exp.parameters.length == 1) {
      var all = true;
      final pc = <FhirNode>[];

      for (final item in focus) {
        pc
          ..clear()
          ..add(item);
        final res =
            await engine.execute(execContext, pc, exp.parameters[0], true);
        final v = utilities.asBoolList(res, exp);
        if (v != FpEquality.true_) {
          all = false;
          break;
        }
      }
      result.add(fpContext.factory.boolean(all));
    } else {
      var all = true;
      for (final item in focus) {
        if (!utilities.canConvertToBoolean(item)) {
          throw PathEngineException(
            "Unable to convert '${utilities.convertToString(item)}' "
            'to a boolean',
          );
        }
        final v = utilities.asBool(item, true);
        if (v != FpEquality.true_) {
          all = false;
          break;
        }
      }
      result.add(fpContext.factory.boolean(all));
    }
    return result;
  }

  List<FhirNode> funcResolve(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final result = <FhirNode>[];
    FhirNode? refContext;

    for (final item in focus) {
      // As org.hl7.fhir.core 7.0.10 funcResolve.
      fpContext.checkLimits(exp, null, limits: execContext.limits);
      String? s = utilities.convertToString(item);
      if (item.fhirType == 'Reference') {
        refContext = item;
        // Java (org.hl7.fhir.r4.fhirpath FHIRPathEngine.funcResolve, read
        // 2026-09-14): `Property p = item.getChildByName("reference"); if (p
        // != null && p.hasValues()) { url = convertToString(p.getValues()
        // .get(0)); }`. The reference element is a primitive; its string IS
        // the value. This used to look for a primitive CHILD of it and so
        // never resolved a literal reference: `subject.where(resolve() is
        // Patient)` was empty for every stored reference.
        final property = item.getChildByName('reference');
        if (property == null) {
          s = null;
        } else if (property.isPrimitive) {
          s = property.primitiveValue;
        } else if (utilities.nodeHasValues(property)) {
          s = null;
          for (final child in property.listChildrenNames()) {
            final prop = property.getChildByName(child);
            if (prop != null && prop.isPrimitive) {
              s = prop.primitiveValue;
              break;
            }
          }
        } else {
          s = null;
        }
      }

      if (item.fhirType == 'canonical') {
        s = item.primitiveValue;
        refContext = item;
      }

      if (s != null) {
        FhirNode? res;
        if (s.startsWith('#')) {
          // The contained resource whose id the reference names, as the
          // Java engine finds it (org.hl7.fhir.r5 FHIRPathEngine.funcResolve,
          // hapifhir/org.hl7.fhir.core 89a4df6d: `for (Base c :
          // p.getValues()) { if (t.equals(c.getIdBase())) { res = c;`).
          // getChildByName('contained') threw with more than one contained
          // resource, and a match answered the child's name as a string.
          // The resource searched is the one holding the reference: HL7's
          // funcResolve (org.hl7.fhir.core 7.0.2) asks
          // hostServices.findContainingResource, which the validator
          // answers by climbing to the first resource that is not itself
          // contained (InstanceValidator.ValidatorHostServices), and falls
          // back to %rootResource. A Bundle rule resolving an entry's
          // `#id` looked in the Bundle and found nothing.
          // ResourceHolders.of falls back to %rootResource itself.
          final holder = execContext.holders.of(item);
          final contained =
              holder?.getChildrenByName('contained') ?? const <FhirNode>[];
          for (final c in contained) {
            final id = c.getChildByName('id')?.primitiveValue;
            if (id != null && chompHash(s) == chompHash(id)) {
              // HL7 answers the contained element itself, whose parent is
              // the container: a `#id` inside it is looked up there too.
              execContext.holders.handOut(holder!, 'contained', c);
              res = c;
              break;
            }
          }
        } else if (fpContext.hostServices != null && refContext != null) {
          try {
            res = fpContext.hostServices?.resolveReference(
              engine,
              execContext.appInfo ?? '',
              s,
              refContext,
            );
          } on Exception catch (_) {
            // Whatever the host's resolver throws: an unresolvable
            // reference is an empty result, as in the Java engine.
            res = null;
          }
          // What the host returns is the root of its own tree, unless it
          // is a resource of this one: one the evaluation reached, or one
          // contained in %rootResource, which HL7 would climb from to its
          // container.
          if (res != null) execContext.holders.fromHost(res);
        }

        if (res != null) {
          result.add(res);
        }
      }
    }

    return result;
  }

  String? chompHash(String? theId) {
    var retVal = theId;
    while (retVal?.startsWith('#') ?? false) {
      retVal = retVal!.substring(1);
    }
    return retVal;
  }

  Future<List<FhirNode>> funcExtension(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    final nl = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    // An empty url: "If a single-input operator or function is passed an
    // empty collection as an argument, the result is an empty collection"
    // (FHIRPath 3.0.0, read 2026-12-19).
    if (nl.isEmpty) return result;
    final url = nl.first.primitiveValue;

    for (final item in focus) {
      final ext = <FhirNode>[];
      engine
        ..getChildrenByName(
          item,
          'extension',
          ext,
          holders: execContext.holders,
        )
        ..getChildrenByName(
          item,
          'modifierExtension',
          ext,
          holders: execContext.holders,
        );
      for (final ex in ext) {
        final vl = <FhirNode>[];
        engine.getChildrenByName(ex, 'url', vl);
        if (utilities.convertListToString(vl) == url) {
          result.add(ex);
        }
      }
    }

    return result;
  }

  List<FhirNode> funcHasValue(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    if (focus.length == 1) {
      // Only something with a primitive value has a value. As HL7's
      // FHIRPathEngine.funcHasValue (hapifhir/org.hl7.fhir.core 89a4df6d):
      // `b.isPrimitive() ? convertToString(b) : b.hasPrimitiveValue() ?
      // b.primitiveValue() : null`. convertToString gave every complex item
      // a non-blank text, so ele-1 (`hasValue() or (children().count() >
      // id.count())`) held for an element with nothing but an id.
      final b = focus.first;
      final s = b.isPrimitive ? utilities.convertToString(b) : b.primitiveValue;
      return [
        fpContext.factory.boolean(!Utilities.noString(s)),
      ];
    } else {
      return [fpContext.factory.boolean(false)];
    }
  }

  /// A regular expression that matches characters (Unicode scalar values),
  /// so `.` matches a whole emoji: FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en,
  /// matches(), read 2026-12-17) says regular expressions should "allow
  /// Unicode characters", and its String section defines a string as "a
  /// sequence of Unicode scalar values". Dart's unicode mode refuses the
  /// identity escapes and stray brackets that FHIR patterns written for
  /// Java and PCRE use (`\@`, `\'`, a lone `]`, `[\d\w-.]`), so
  /// [_unicodePattern] rewrites those to their literal meaning first. Only
  /// a pattern still refused after that keeps Dart's default mode.
  static RegExp _characterRegExp(
    String source, {
    bool dotAll = false,
    bool caseSensitive = true,
    bool multiLine = false,
  }) {
    try {
      return RegExp(
        _unicodePattern(source),
        dotAll: dotAll,
        caseSensitive: caseSensitive,
        multiLine: multiLine,
        unicode: true,
      );
    } on FormatException {
      return RegExp(
        source,
        dotAll: dotAll,
        caseSensitive: caseSensitive,
        multiLine: multiLine,
      );
    }
  }

  static const _syntaxChars = r'^$\.*+?()[]{}|/';
  static const _classEscapes = 'dDwWsS';
  static final _quantifier = RegExp(r'^\{\d+(,\d*)?\}');

  /// [source] with the same meaning, written so Dart's unicode mode accepts
  /// it: an escaped character that is not a letter, digit or regex syntax
  /// character is that character (`\@` is `@`); a `]` or `}` outside a
  /// class, and a `{` that does not start a repetition, are literal; and a
  /// `-` next to a class escape inside a class (`[\d\w-.]`) is a literal
  /// hyphen.
  static String _unicodePattern(String source) {
    final out = StringBuffer();
    var inClass = false;
    var lastWasClassEscape = false;
    var i = 0;
    while (i < source.length) {
      final c = source[i];
      if (c == r'\' && i + 1 < source.length) {
        final n = source[i + 1];
        // \p{L}, \P{L} and \u{1F525} are Unicode-mode escapes whose braces
        // belong to them: copy through the closing brace.
        if ('pPu'.contains(n) &&
            i + 2 < source.length &&
            source[i + 2] == '{') {
          final close = source.indexOf('}', i + 3);
          if (close != -1) {
            out.write(source.substring(i, close + 1));
            lastWasClassEscape = inClass && n != 'u';
            i = close + 1;
            continue;
          }
        }
        final isWord = RegExp('[A-Za-z0-9]').hasMatch(n);
        if (isWord || _syntaxChars.contains(n) || (n == '-' && inClass)) {
          out.write('$c$n');
          lastWasClassEscape = inClass && _classEscapes.contains(n);
        } else {
          out.write(n); // identity escape: the character itself
          lastWasClassEscape = false;
        }
        i += 2;
        continue;
      }
      if (inClass) {
        if (c == ']') {
          inClass = false;
          out.write(c);
        } else if (c == '-' &&
            (lastWasClassEscape ||
                (i + 2 < source.length &&
                    source[i + 1] == r'\' &&
                    _classEscapes.contains(source[i + 2])))) {
          out.write(r'\-');
        } else {
          out.write(c);
        }
        lastWasClassEscape = false;
        i++;
        continue;
      }
      if (c == '[') {
        inClass = true;
        out.write(c);
        if (i + 1 < source.length && source[i + 1] == '^') {
          out.write('^');
          i++;
        }
      } else if (c == ']' || c == '}') {
        out.write('\\$c');
      } else if (c == '{') {
        final q = _quantifier.firstMatch(source.substring(i));
        if (q == null) {
          out.write(r'\{');
        } else {
          out.write(q[0]);
          i += q[0]!.length;
          continue;
        }
      } else {
        out.write(c);
      }
      i++;
    }
    return out.toString();
  }

  Future<List<FhirNode>> funcEncode(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
    // verbatim: "If a single-input operator or function is passed an
    // empty collection as an argument, the result is an empty
    // collection". A value-less primitive is an empty one.
    final nl = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (nl.isEmpty) {
      return [];
    }
    final param = nl.first.primitiveValue;

    if (focus.length == 1) {
      final cnt = focus.first.primitiveValue;
      if (cnt != null) {
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-17).
        // String: "The String type represents string values up to 2^31-1
        // characters in length and is UTF-8 encoded." So the encodings
        // take its UTF-8 bytes. encode(): hex "The string is encoded using
        // hexadecimal characters (base 16) in lowercase"; ascii "The
        // string has any character above character code 127 replaced
        // with ?".
        final bytes = utf8.encode(cnt);
        if (param == 'hex') {
          return [
            fpContext.factory.string(bytesToHex(bytes)),
          ];
        } else if (param == 'base64') {
          return [
            fpContext.factory.string(base64Encode(bytes)),
          ];
        } else if (param == 'urlbase64') {
          return [
            fpContext.factory.string(
              base64UrlEncode(bytes),
            ),
          ];
        } else if (param == 'ascii') {
          return [
            fpContext.factory.string(
              String.fromCharCodes(
                cnt.runes.map((c) => c > 127 ? 0x3F : c),
              ),
            ),
          ];
        }
      }
    }
    return [];
  }

  String bytesToHex(List<int> bytes) {
    const hexArray = '0123456789abcdef';
    final hexChars = List<String>.filled(bytes.length * 2, '');

    for (var j = 0; j < bytes.length; j++) {
      final v = bytes[j] & 0xFF;
      hexChars[j * 2] = hexArray[v >> 4];
      hexChars[j * 2 + 1] = hexArray[v & 0x0F];
    }

    return hexChars.join();
  }

  Future<List<FhirNode>> funcDecode(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
    // verbatim: "If a single-input operator or function is passed an
    // empty collection as an argument, the result is an empty
    // collection". A value-less primitive is an empty one.
    final nl = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (nl.isEmpty) {
      return [];
    }
    final param = nl.first.primitiveValue;

    if (focus.length == 1) {
      final cnt = focus.first.primitiveValue;
      // FHIRPath 3.0.0, decode(): "If the content being decoded is not a
      // valid UTF-8 value, the result will be empty. It should not replace
      // with the unicode replacement character or allow ill formed UTF-8
      // content." Bad hex or base64 input is empty for the same reason.
      if (cnt != null) {
        try {
          return _decodeTo(cnt, param);
        } on FormatException {
          return [];
        }
      }
    }
    return [];
  }

  List<FhirNode> _decodeTo(String cnt, String? param) {
    if (param == 'hex') {
      return [
        fpContext.factory.string(
          utf8.decode(hexStringToByteArray(cnt)),
        ),
      ];
    } else if (param == 'base64') {
      return [
        fpContext.factory.string(
          utf8.decode(base64Decode(cnt)),
        ),
      ];
    } else if (param == 'urlbase64') {
      return [
        fpContext.factory.string(
          utf8.decode(base64Url.decode(cnt)),
        ),
      ];
    }
    return [];
  }

  List<int> hexStringToByteArray(String s) {
    final len = s.length;
    if (len % 2 != 0) {
      throw const FormatException(
        'Hex string must have an even number of characters',
      );
    }

    final data = List<int>.filled(len ~/ 2, 0);
    for (var i = 0; i < len; i += 2) {
      final high = int.parse(s[i], radix: 16);
      final low = int.parse(s[i + 1], radix: 16);
      data[i ~/ 2] = (high << 4) + low;
    }
    return data;
  }

  Future<List<FhirNode>> funcEscape(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
    // verbatim: "If a single-input operator or function is passed an
    // empty collection as an argument, the result is an empty
    // collection". A value-less primitive is an empty one.
    final nl = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (nl.isEmpty) {
      return [];
    }
    final param = nl.first.primitiveValue;

    if (focus.length == 1) {
      final cnt = focus.first.primitiveValue;
      if (cnt != null) {
        if (param == 'html') {
          return [
            fpContext.factory.string(cnt.escapeXml()),
          ];
        } else if (param == 'json') {
          return [
            fpContext.factory.string(cnt.escapeJson()),
          ];
        }
      }
    }
    return [];
  }

  Future<List<FhirNode>> funcUnescape(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
    // verbatim: "If a single-input operator or function is passed an
    // empty collection as an argument, the result is an empty
    // collection". A value-less primitive is an empty one.
    final nl = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (nl.isEmpty) {
      return [];
    }
    final param = nl.first.primitiveValue;

    if (focus.length == 1) {
      final cnt = focus.first.primitiveValue;
      if (cnt != null) {
        if (param == 'html') {
          return [
            fpContext.factory.string(cnt.unescapeXml()),
          ];
        } else if (param == 'json') {
          return [
            fpContext.factory.string(cnt.unescapeJson()),
          ];
        }
      }
    }
    return [];
  }

  List<FhirNode> funcTrim(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    if (focus.length == 1) {
      final cnt = focus.first.primitiveValue;
      if (cnt != null) {
        return [
          fpContext.factory.string(cnt.trim()),
        ];
      }
    }
    return [];
  }

  Future<List<FhirNode>> funcSplit(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
    // verbatim: "If a single-input operator or function is passed an
    // empty collection as an argument, the result is an empty
    // collection". A value-less primitive is an empty one.
    final nl = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (nl.isEmpty) {
      return [];
    }
    final param = nl.first.primitiveValue;

    if (focus.length == 1) {
      final cnt = focus.first.primitiveValue;
      if (cnt != null && param != null) {
        // An empty separator splits between characters (Unicode scalar
        // values, FHIRPath 3.0.0 String), never inside a surrogate pair.
        final parts = param.isEmpty
            ? [for (final c in cnt.runes) String.fromCharCode(c)]
            : cnt.split(param);
        // Java reference funcToChars: new StringType(...).
        return parts.map(fpContext.factory.string).toList();
      }
    }
    return [];
  }

  /// join([separator: String]) : String. FHIRPath 3.0.0
  /// (hl7.org/fhirpath/STU3/en, join): "The join function takes a
  /// collection of strings and joins them into a single string, optionally
  /// using the given separator. If the input is empty, the result is empty.
  /// If no separator is specified, the strings are directly concatenated."
  /// An item that is not a string is an error, as in fhirpath.js ("Join
  /// requires a collection of strings").
  Future<List<FhirNode>> funcJoin(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // An item with no value adds nothing and has no value to be the wrong
    // type; HL7's fhirpath.js (joinFn) skips it before its type check. The
    // spec says nothing on such items.
    final strings = [...focus.where((n) => !utilities.hasNoValue(n))];
    for (final item in strings) {
      if (!item.hasType(fpContext.FHIR_TYPES_STRING) &&
          !fpContext.doImplicitStringConversion) {
        throw fpContext.makeException(exp, 'FHIRPATH_WRONG_PARAM_TYPE', [
          'join',
          '(focus)',
          item.fhirType,
          'String',
        ]);
      }
    }
    if (strings.isEmpty) return <FhirNode>[];
    final separator = exp.parameters.isEmpty
        ? ''
        : utilities.convertListToString(
            await _singleArg(
              execContext,
              _this(execContext),
              exp,
              0,
              _ArgType.string,
            ),
          );
    // As org.hl7.fhir.core 7.0.10 funcJoin: how long the result will be is
    // checked before it is made.
    var length = 0;
    for (final item in strings) {
      length += (item.primitiveValue?.length ?? 0) + separator.length;
    }
    fpContext.checkLength(exp, length);
    final joined = strings.map((item) => item.primitiveValue).join(separator);
    return [fpContext.factory.string(joined)];
  }

  /// `htmlChecks()`: txt-1, the narrative's markup. As HL7's FHIRPathEngine
  /// (hapifhir/org.hl7.fhir.core 430c03b, read 2026-10-21): empty unless
  /// there is one item; an xhtml value is checked as it is, a string is
  /// wrapped in a `div` first; anything else is empty. From R6 on, txt-1
  /// also asks for content, so the content check is added. The model
  /// decides the markup rules ([FhirModelBinding.narrativeMarkupProblems]);
  /// a model that does not check gets the old answer, false.
  List<FhirNode> funcHtmlChecks1(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    if (focus.length != 1) return [];
    final node = focus.first;
    final value = node.primitiveValue;
    final String xhtml;
    if (node.fhirType == 'xhtml' && value != null) {
      xhtml = value;
    } else if (node.fhirType == 'string' && value != null) {
      xhtml = '<div xmlns="http://www.w3.org/1999/xhtml">$value</div>';
    } else {
      return [];
    }
    final binding = _binding;
    final problems = binding?.narrativeMarkupProblems(xhtml);
    if (binding == null || problems == null) {
      return [fpContext.factory.boolean(false)];
    }
    var ok = problems.isEmpty;
    if (ok && VersionUtilities.isR6Ver(fpContext.worker.getVersion())) {
      ok = binding.narrativeHasContent(xhtml) ?? false;
    }
    return [fpContext.factory.boolean(ok)];
  }

  /// `htmlChecks2()`: txt-2, some text or an image. As HL7's FHIRPathEngine:
  /// false unless there is one xhtml item.
  List<FhirNode> funcHtmlChecks2(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    final value = focus.length == 1 && focus.first.fhirType == 'xhtml'
        ? focus.first.primitiveValue
        : null;
    final ok = value == null ? null : _binding?.narrativeHasContent(value);
    return [fpContext.factory.boolean(ok ?? false)];
  }

  /// [base] as a System Quantity with [value]: a FHIR Quantity with a UCUM
  /// time code becomes the calendar duration
  /// (FhirPathUtilities.fhirCalendarWord), 1 'a' as 1 year; any other
  /// Quantity keeps its unit, system and code.
  FhirNode _systemQuantity(FhirNode base, String? value) {
    final word = utilities.fhirCalendarWord(base);
    return word == null
        ? fpContext.factory.quantityWithValueString(base, value)
        : FhirPathArithmetic(fpContext, utilities)
            .calendarQuantity(value ?? '', word);
  }

  FhirModelBinding? get _binding {
    final worker = fpContext.worker;
    return worker is FhirWorkerContext ? worker.binding : null;
  }

  /// The document functions: org.hl7.fhir.core master FHIRPathEngine
  /// funcSection, funcEntry, funcEntryIn, funcResources, funcResourcesIn,
  /// funcSameSubject, funcHasCoding, funcIsKnown and funcHasData (read
  /// 2026-12-25). Each parameter is evaluated against `$this`, as Java's
  /// docParam does; see DocumentFunctions for what each function does.
  Future<List<FhirNode>> funcDocument(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final p = <List<FhirNode>>[
      for (final param in exp.parameters)
        await engine.execute(execContext, _this(execContext), param, true),
    ];
    List<FhirNode>? at(int i) => p.length > i ? p[i] : null;
    List<FhirNode> boolOrEmpty(bool? b) =>
        b == null ? <FhirNode>[] : utilities.makeBoolean(b);
    final df = DocumentFunctions(engine, fpContext, execContext, exp);
    final f = exp.function!;
    if (f == FpFunction.SameSubject) {
      // other is the one parameter that may be a collection: given as more
      // than one item, or as empty, the result is empty.
      return boolOrEmpty(df.sameSubject(focus, at(0)));
    }
    if (f == FpFunction.IsKnown) return boolOrEmpty(df.isKnown(focus));
    if (f == FpFunction.HasData) return boolOrEmpty(df.hasData(focus));
    if (DocumentFunctions.anyCollection(p)) return <FhirNode>[];
    String? str(int i) => DocumentFunctions.single(at(i));
    final name = f.toCode();
    switch (f) {
      case FpFunction.Section:
        return df.section(
          focus,
          str(0),
          str(1),
          df.bounds(name, at(2), at(3), DocBounds.one),
        );
      case FpFunction.Entry:
        return df.entry(
          focus,
          str(0),
          str(1),
          df.bounds(name, at(2), at(3), DocBounds.any),
        );
      case FpFunction.EntryIn:
        final vs = df.valueSet(name, at(0));
        return df.entryIn(
          focus,
          name,
          vs,
          df.bounds(name, at(1), at(2), DocBounds.any),
        );
      case FpFunction.Resources:
        return df.resources(
          focus,
          str(0),
          str(1),
          df.resourceType(name, at(2)),
        );
      case FpFunction.ResourcesIn:
        final vs = df.valueSet(name, at(0));
        return df.resourcesIn(focus, name, vs, df.resourceType(name, at(1)));
      case FpFunction.HasCoding:
        return boolOrEmpty(df.hasCoding(focus, str(0), str(1), str(2)));
      // ignore: no_default_cases
      default:
        throw StateError('not a document function: $name');
    }
  }

  Future<List<FhirNode>> funcComparable(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3, saved text, read 2026-12-25),
    // comparable(), verbatim: "If either or both inputs are empty, or
    // either input is not a single Quantity value, the result is empty
    // ({ })." A Quantity or one of its specialisations (Age, Duration ...)
    // is read as the System Quantity it is (FhirPathUtilities.qtyCode/
    // qtySystem: FHIR 1 'a' is 1 year), so comparable() agrees with = and
    // <.
    // A number converts implicitly to a Quantity of the UCUM default unit
    // '1' (Conversion table: Integer, Long and Decimal to Quantity are
    // Implicit), as the section's own examples need: "2 '1'.comparable(3)
    // // true" and "1.comparable(2) // true".
    FhirNode? asQuantity(List<FhirNode> items) {
      if (items.length != 1) return null;
      final item = items.first;
      if (utilities.isQuantityNode(item)) return item;
      if (const {'Integer', 'Long', 'Decimal'}
              .contains(utilities.systemTypeOf(item)) &&
          FhirPathArithmetic.isNormalSizeDecimalText(item.primitiveValue)) {
        return quantityFromUcum(item.primitiveValue ?? '', '1');
      }
      return null;
    }

    final left = asQuantity(focus);
    if (left == null) return [];

    final argument = await engine.execute(
      execContext,
      _this(execContext),
      exp.parameters[0],
      true,
    );
    final right = asQuantity(argument);
    if (right == null) return [];
    // "Comparable means that both have values, and the units are the same
    // (irrespective of the system), or both have code and system values,
    // and the system is recognized by the FHIRPath implementation, and the
    // codes are comparable within that system".
    if (utilities.qtyValue(left) == null || utilities.qtyValue(right) == null) {
      return utilities.makeBoolean(false);
    }
    if (utilities.sameQuantityUnit(left, right)) {
      return utilities.makeBoolean(true);
    }

    // Two calendar durations compare by FHIRPath 3.0.0's conversion table
    // (FhirPathUtilities.calendarScaled), so they are comparable: the spec
    // says "Returning true from this function indicates that a result from
    // equality or comparison functions will succeed".
    if (utilities.calendarScaled(left, right) != null) {
      return utilities.makeBoolean(true);
    }
    final s1 = utilities.qtySystem(left);
    final u1 = utilities.qtyCode(left);
    final s2 = utilities.qtySystem(right);
    final u2 = utilities.qtyCode(right);

    if (s1 == null || s2 == null || s1 != s2) {
      return utilities.makeBoolean(false);
    }
    if (u1 == null || u2 == null) {
      return utilities.makeBoolean(false);
    }
    if (u1 == u2) {
      return utilities.makeBoolean(true);
    }
    if (s1 == 'http://unitsofmeasure.org') {
      try {
        return utilities
            .makeBoolean(fpContext.worker.ucumService.isComparable(u1, u2));
      } on UcumException catch (_) {
        return utilities.makeBoolean(false);
      }
    } else {
      return utilities.makeBoolean(false);
    }
  }

  /// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read
  /// 2026-12-24), Conversion: each to...() names the input types it
  /// converts, and "If the item is not one of the above types, the result is
  /// empty." So each conversion first reads the item's FHIRPath System type
  /// ([FhirPathUtilities.systemTypeOf]: a uri, code or id is a String, a
  /// positiveInt an Integer, an instant a DateTime, an Age a Quantity), and
  /// an item of a type the function does not name is empty, whatever its
  /// text looks like (a date 2020 is not the Integer 2020). The input types
  /// per function, verbatim from each section.
  static const Map<FpFunction, Set<String>> _convertsFrom = {
    FpFunction.ToBoolean: {'Boolean', 'Integer', 'Decimal', 'String'},
    FpFunction.ToInteger: {'Integer', 'Long', 'String', 'Boolean'},
    FpFunction.ToDecimal: {'Integer', 'Long', 'Decimal', 'String', 'Boolean'},
    FpFunction.ToQuantity: {
      'Integer',
      'Long',
      'Decimal',
      'Quantity',
      'String',
      'Boolean',
    },
    FpFunction.ToString: {
      'String',
      'Integer',
      'Long',
      'Decimal',
      'Date',
      'Time',
      'DateTime',
      'Quantity',
      'Boolean',
    },
    FpFunction.ToDate: {'Date', 'DateTime', 'String'},
    FpFunction.ToDateTime: {'DateTime', 'Date', 'String'},
    FpFunction.ToTime: {'Time', 'String'},
  };

  /// The to...() function [to] on [focus] (one item at most: more is an
  /// error before this, an item with no value is empty).
  Future<List<FhirNode>> _convert(
    FpFunction to,
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    if (focus.length > 1) {
      throw fpContext.makeException(exp, 'FHIRPATH_NO_COLLECTION', [
        exp.name ?? '',
        focus.length,
      ]);
    }
    if (focus.isEmpty) return [];
    final type = utilities.systemTypeOf(focus.first);
    if (type == null || !_convertsFrom[to]!.contains(type)) {
      // The unit of toQuantity() and the format of toDate() and
      // toDateTime() are still read, so a wrong argument is an error
      // whatever the input (as for an input that converts).
      if (exp.parameters.isNotEmpty &&
          const {
            FpFunction.ToQuantity,
            FpFunction.ToDate,
            FpFunction.ToDateTime,
          }.contains(to)) {
        await _singleArg(
          execContext,
          _this(execContext),
          exp,
          0,
          _ArgType.string,
        );
      }
      return [];
    }
    switch (to) {
      case FpFunction.ToInteger:
        return _toInteger(focus.first, type);
      case FpFunction.ToDecimal:
        return _toDecimal(focus.first, type);
      case FpFunction.ToString:
        return [
          fpContext.factory.string(utilities.convertToString(focus.first)),
        ];
      case FpFunction.ToBoolean:
        return _toBoolean(focus.first, type);
      case FpFunction.ToQuantity:
        return funcToQuantity(execContext, focus, exp);
      case FpFunction.ToDateTime:
        if (exp.parameters.isNotEmpty) {
          return _byFormat(execContext, focus, exp, dateTime: true);
        }
        return funcToDateTime(execContext, focus, exp);
      case FpFunction.ToDate:
        if (exp.parameters.isNotEmpty) {
          return _byFormat(execContext, focus, exp, dateTime: false);
        }
        return funcToDate(execContext, focus, exp);
      case FpFunction.ToTime:
        return funcToTime(execContext, focus, exp);
      // ignore: no_default_cases
      default:
        throw StateError('not a conversion: $to');
    }
  }

  /// convertsTo...(): FHIRPath 3.0.0 gives each the same input types and
  /// the same rules as its to...(), with false where to...() is empty, so
  /// it is computed as that.
  Future<List<FhirNode>> _convertsTo(
    FpFunction to,
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = await _convert(to, execContext, focus, exp);
    // A primitive with no value is not a converted value.
    final converts = result.isNotEmpty &&
        (!result.first.isPrimitive ||
            (result.first.primitiveValue ?? '').isNotEmpty);
    return [fpContext.factory.boolean(converts)];
  }

  /// toInteger(): "the item is an Integer or Long"; "the item is a String
  /// and is convertible to an integer" (the regex format (\+|-)?\d+); "the
  /// item is a Boolean, where true results in a 1 and false results in a
  /// 0." A Long outside the Integer range has no Integer: empty.
  List<FhirNode> _toInteger(FhirNode item, String type) {
    final value = item.primitiveValue;
    if (value == null) return [];
    switch (type) {
      case 'Boolean':
        return value == 'true'
            ? [fpContext.factory.integer(1)]
            : value == 'false'
                ? [fpContext.factory.integer(0)]
                : [];
      case 'Integer':
      case 'Long':
      case 'String':
        return Utilities.isInteger(value)
            ? [fpContext.factory.integer(int.parse(value))]
            : [];
    }
    return [];
  }

  /// toDecimal(): "the item is an Integer, Long or Decimal"; "the item is a
  /// String and is convertible to a Decimal" (the regex format
  /// (\+|-)?\d+(\.\d+)?); "the item is a Boolean, where true results in a
  /// 1.0 and false results in a 0.0." The value keeps its written form
  /// (Java: new DecimalType(s)).
  List<FhirNode> _toDecimal(FhirNode item, String type) {
    final value = item.primitiveValue;
    if (value == null) return [];
    switch (type) {
      case 'Boolean':
        return value == 'true'
            ? [fpContext.factory.decimalFromString('1.0')]
            : value == 'false'
                ? [fpContext.factory.decimalFromString('0.0')]
                : [];
      case 'String':
        return isDecimalText(value)
            ? [fpContext.factory.decimalFromString(value)]
            : [];
      case 'Integer':
      case 'Long':
      case 'Decimal':
        return [fpContext.factory.decimalFromString(value)];
    }
    return [];
  }

  /// FHIRPath 3.0.0 toDecimal(), a String's format, verbatim:
  /// (\+|-)?\d+(\.\d+)?, the whole string. Read character by character:
  /// a regular expression overflows the stack on a string of millions of
  /// digits (HL7 testHackerNumberLongString).
  static bool isDecimalText(String s) {
    var i = s.startsWith('+') || s.startsWith('-') ? 1 : 0;
    final whole = i;
    while (i < s.length && _isAsciiDigit(s.codeUnitAt(i))) {
      i++;
    }
    if (i == whole) return false;
    if (i == s.length) return true;
    if (s.codeUnitAt(i) != 0x2E) return false; // '.'
    final fraction = ++i;
    while (i < s.length && _isAsciiDigit(s.codeUnitAt(i))) {
      i++;
    }
    return i > fraction && i == s.length;
  }

  static bool _isAsciiDigit(int c) => c >= 0x30 && c <= 0x39;

  /// toBoolean(): a Boolean; an Integer or Decimal equal to 1 or 0 ("1.0
  /// (or decimal equivalent)"); a String among 'true', 't', 'yes', 'y',
  /// '1', '1.0' or 'false', 'f', 'no', 'n', '0', '0.0', "case is ignored".
  List<FhirNode> _toBoolean(FhirNode item, String type) {
    final value = item.primitiveValue;
    if (value == null) return [];
    switch (type) {
      case 'Boolean':
        return value == 'true' || value == 'false'
            ? [fpContext.factory.boolean(value == 'true')]
            : [];
      case 'Integer':
      case 'Decimal':
        final n = utilities.nodeNum(item);
        return n == 1
            ? [fpContext.factory.boolean(true)]
            : n == 0
                ? [fpContext.factory.boolean(false)]
                : [];
      case 'String':
        final lower = value.toLowerCase();
        if (const {'true', 't', 'yes', 'y', '1', '1.0'}.contains(lower)) {
          return [fpContext.factory.boolean(true)];
        }
        if (const {'false', 'f', 'no', 'n', '0', '0.0'}.contains(lower)) {
          return [fpContext.factory.boolean(false)];
        }
    }
    return [];
  }

  Future<List<FhirNode>> funcToQuantity(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final result = <FhirNode>[];
    if (exp.parameters.isNotEmpty) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19),
      // toQuantity(), verbatim: "If the unit argument is provided, it must
      // be the string representation of a UCUM code (or a FHIRPath
      // calendar duration keyword). If the unit argument is provided and
      // the input can be converted, the result is the converted quantity,
      // otherwise the result is empty." with "52 'cm'.toQuantity('m') //
      // 0.52 'm'", "45.toQuantity('m') // { } empty", "24
      // 'm'.toQuantity('kg') // empty" and "1 'a'.toQuantity('d') //
      // 365.25 'd'". fhirpath.js 6.0.0 agrees on each (run 2026-12-19).
      final unit = await _singleArg(
        execContext,
        _this(execContext),
        exp,
        0,
        _ArgType.string,
      );
      if (unit.isEmpty) return result;
      final plain = _toQuantityPlain(focus);
      if (plain == null) return result;
      final arithmetic = FhirPathArithmetic(fpContext, utilities);
      final q = arithmetic.makeQuantity(plain);
      if (q == null) return result;
      final converted =
          arithmetic.convertQuantity(q, unit.first.primitiveValue ?? '');
      if (converted != null) result.add(converted);
      return result;
    }
    final plain = _toQuantityPlain(focus);
    if (plain != null) result.add(plain);
    return result;
  }

  /// toQuantity() with no unit: the input as a Quantity, or null.
  FhirNode? _toQuantityPlain(List<FhirNode> focus) {
    final result = <FhirNode>[];
    if (focus.length == 1) {
      final item = focus.first;
      // Java funcToQuantity: `instanceof Quantity`, so an Age, Duration or
      // other Quantity profile too.
      if (FhirPathArithmetic.isQuantityValue(item)) {
        // FHIRPath 3.0.0 `toQuantity() : Quantity`, a System Quantity: the
        // same quantity, its value string kept (a UCUM time code as its
        // calendar duration, _systemQuantity).
        result.add(
          _systemQuantity(
            item,
            item.getChildByName('value')?.primitiveValue,
          ),
        );
      } else if (utilities.systemTypeOf(item) == 'String') {
        final q = parseQuantityString(item.primitiveValue);
        if (q != null) {
          result.add(q);
        }
      } else if (const {'Integer', 'Long', 'Decimal'}
          .contains(utilities.systemTypeOf(item))) {
        // A System Quantity, as Java funcToQuantity marks it (noExtensions,
        // core 7.0.10). A value too large to write out gives empty, as in
        // Java (isNormalSizeDecimal).
        if (FhirPathArithmetic.isNormalSizeDecimalText(item.primitiveValue)) {
          result.add(quantityFromUcum(item.primitiveValue ?? '', '1'));
        }
      } else if (item.fhirType == 'boolean') {
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19),
        // toQuantity(), verbatim: "the item is a Boolean, where true
        // results in the quantity 1.0 '1', and false results in the
        // quantity 0.0 '1'". fhirpath.js 6.0.0 and fhirpathpy 3.0.3 give
        // a quantity (run 2026-12-19).
        final value = switch (item.primitiveValue) {
          'true' => '1.0',
          'false' => '0.0',
          _ => null,
        };
        if (value != null) {
          result.add(
            quantityFromUcum(value, '1'),
          );
        }
      }
    }
    return result.isEmpty ? null : result.first;
  }

  /// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read
  /// 2026-12-21), toQuantity(), verbatim: a String "convertible to a
  /// Quantity using the regex format:
  /// (?'value'(\+|-)?\d+(\.\d+)?)\s*('(?'unit'[^']+)'|(?'time'[a-zA-Z]+))?"
  /// and "where the resulting quantity has no unit, it will have the UCUM
  /// default unit ('1')". A quoted unit is a UCUM code. An unquoted word can
  /// only be a calendar duration keyword (the Quantity type, verbatim: the
  /// unit "is required to be either a valid ... [UCUM] unit or one of the
  /// calendar duration keywords"), so '1 year' is the calendar year, as the
  /// literal 1 year is. The spec never says this in so many words; fhirpath.js
  /// 6.0.0, fhirpathpy and Firely SDK 5.13.4 make '1 year'.toQuantity() =
  /// 1 year true, HL7 Java 7.0.10 uses the UCUM 'a' "until the committee
  /// decides" (run 2026-12-21; Grey, 2026-12-21). The value keeps its
  /// written precision ('1.50' stays 1.50), as HL7 Java's does.
  FhirNode? parseQuantityString(String? str) {
    if (str == null) {
      return null;
    }
    final m = _quantityString.firstMatch(str.trim());
    if (m == null) return null;
    final v = m.group(1)!;
    // A value too large to write out (HL7 Java parseQuantityString:
    // isNormalSizeDecimal). The regex has no exponent, so this is only a
    // very long run of digits.
    if (!FhirPathArithmetic.isNormalSizeDecimalText(v)) return null;
    final unit = m.group(2);
    final word = m.group(3);
    if (unit != null) {
      try {
        return quantityFromUcum(v, unit);
      } on FormatException {
        // A unit this model cannot hold as a code (' ').
        return null;
      }
    }
    if (word != null) {
      // Only the calendar keywords may appear unquoted. A bare UCUM code
      // like `1 wk` does NOT convert: UCUM codes must be quoted (HL7
      // testStringQuantityWeekConvertsToQuantityFalse).
      return FhirPathArithmetic.isCalendarWord(word)
          ? FhirPathArithmetic(fpContext, utilities)
              .calendarQuantity(_plainDecimal(v), word)
          : null;
    }
    return quantityFromUcum(v, '1');
  }

  /// FHIRPath 3.0.0 toQuantity(), the string format, verbatim:
  /// (?'value'(\+|-)?\d+(\.\d+)?)\s*('(?'unit'[^']+)'|(?'time'[a-zA-Z]+))?
  /// anchored to the whole string. No exponent, no bare `.5` or `5.`, and a
  /// quoted unit of at least one character (HL7 Java rejects the same
  /// values: Utilities.isDecimal(v, false)).
  static final _quantityString =
      RegExp(r"^((?:\+|-)?\d+(?:\.\d+)?)\s*(?:'([^']+)'|([a-zA-Z]+))?$");

  /// The Java reference's RegexConstants.DATE_TIME_REGEX
  /// (hapifhir/org.hl7.fhir.core master, read 2026-12-13), anchored as its
  /// String.matches is. convertsToDateTime and toDateTime both test a
  /// string with it ('2015T' is neither), and both need a real date-time.
  static final RegExp _javaDateTimeRegex = RegExp(
    '^([0-9]([0-9]([0-9][1-9]|[1-9]0)|[1-9]00)|[1-9]000)'
    '(-(0[1-9]|1[0-2])(-(0[1-9]|[1-2][0-9]|3[0-1])'
    r'(T([01][0-9]|2[0-3])(:[0-5][0-9](:([0-5][0-9]|60))?)?(\.[0-9]+)?'
    r'(Z|(\+|-)((0[0-9]|1[0-3]):[0-5][0-9]|14:00))?)?)?)?$',
  );

  /// toDate(format) and toDateTime(format): FHIRPath 3.0.0
  /// (hl7.org/fhirpath/STU3/en, read 2026-12-19), verbatim: "When the
  /// optional format parameter is provided, it is used as a template
  /// instead of the default format. If the input is not a string, the
  /// format parameter it ignored." with "'150124'.toDate('ddMMyy') //
  /// returns @2024-01-15", "'15-01-2024'.toDate('dd-MM-yyyy') // returns
  /// @2024-01-15" and "'12-27'.toDate('MM-yy') // returns @2027-12 (a
  /// partial date with just year and month entered)". The codes are read
  /// by [dateByFormat] and [dateTimeByFormat]. HL7 Java (core 7.0.10),
  /// fhirpath.js 6.0.0 and fhirpathpy 3.0.3 refuse the argument, and
  /// Firely SDK 5.13.4 has no toDate (run 2026-12-19).
  Future<List<FhirNode>> _byFormat(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp, {
    required bool dateTime,
  }) async {
    if (focus.length > 1) {
      throw fpContext.makeException(exp, 'FHIRPATH_NO_COLLECTION', [
        exp.name ?? '',
        focus.length,
      ]);
    }
    final format = await _singleArg(
      execContext,
      _this(execContext),
      exp,
      0,
      _ArgType.string,
    );
    if (focus.isEmpty) return [];
    final item = focus.first;
    // Every FHIR type whose value is a System.String (uri, id, canonical
    // ...) is a string here, as funcToDate reads it with no format.
    if (utilities.systemTypeOf(item) != 'String') {
      return dateTime
          ? funcToDateTime(execContext, focus, exp)
          : funcToDate(execContext, focus, exp);
    }
    final value = item.primitiveValue;
    if (format.isEmpty || value == null) return [];
    final template = format.first.primitiveValue ?? '';
    if (dateTime) {
      final text = dateTimeByFormat(value, template);
      final node = text == null ? null : fpContext.factory.tryDateTime(text);
      return node == null ? [] : [node];
    }
    final text = dateByFormat(value, template);
    final node = text == null ? null : fpContext.factory.tryDate(text);
    return node == null ? [] : [node];
  }

  List<FhirNode> funcToDateTime(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.length > 1) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_NO_COLLECTION',
        ['toDateTime', focus.length],
      );
    }
    if (focus.isEmpty) return [];
    final item = focus.first;
    // FHIRPath 3.0.0 `toDateTime() : DateTime`, a System DateTime. Java
    // core 7.0.10 marks a converted date (noExtensions) and returns its own
    // DateTimeType unchanged, but gives empty for a dateTime read from
    // content and for an instant; here each becomes a System DateTime.
    if (utilities.isDateTimeNode(item) && item.primitiveValue != null) {
      return [
        fpContext.factory.dateTimeOfType(
          'dateTime',
          item.primitiveValue!,
          disallowExtensions: true,
        ),
      ];
    }
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-13), toDateTime(),
    // verbatim: "If the item is not one of the above types, the result is
    // empty." A string converts only if it matches the Java reference's
    // DATE_TIME_REGEX and is a real date-time (funcToDateTime). Java tests
    // `item instanceof StringType` (string, code and markdown, not uri or
    // id); FHIRPath 3.0.0 converts "a String", and a uri or id is a
    // System.String (FHIR fhirpath.html mapping), so every one converts.
    final value = item.primitiveValue;
    if (utilities.systemTypeOf(item) == 'String' &&
        value != null &&
        _javaDateTimeRegex.hasMatch(value)) {
      final dateTime = fpContext.factory.tryDateTime(value);
      return dateTime == null ? [] : [dateTime];
    }
    return [];
  }

  List<FhirNode> funcToDate(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.length > 1) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_NO_COLLECTION',
        ['toDate', focus.length],
      );
    }
    if (focus.isEmpty) return [];
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-13), toDate(),
    // verbatim: "If the item is not one of the above types, the result is
    // empty." This threw for any other type, sent a string to tryDateTime
    // (so '2025-03-07'.toDate() was a DateTime), and sent a DateTime's
    // whole string to tryDate.
    final date = _asFhirPathDate(focus.first);
    if (date == null) return [];
    final result = fpContext.factory.tryDate(date);
    return result == null ? [] : [result];
  }

  /// The item as a FHIRPath date string, or null: a date as it is, the
  /// date part of a dateTime or instant (its offset not applied), or a
  /// string of the form YYYY[-MM[-DD]] that is a real date. As the Java
  /// reference's FHIRPathEngine.asFHIRPathDate and FHIRPathDates.isDate /
  /// datePart (hapifhir/org.hl7.fhir.core master, read 2026-12-13), with
  /// one difference: Java's datePart cuts only at `T`, so it gives no date
  /// for R5 and R6's offset straight after a date (`2025-03-07+05:30`),
  /// which Java's R4B parser cannot read either. That value has a date
  /// (N1 5.5.4 toDate(): "the item is a DateTime"), so it is cut at the
  /// offset too.
  String? _asFhirPathDate(FhirNode item) {
    final type = item.fhirType;
    final value = type == 'dateTime' || type == 'instant'
        ? SystemDateTime.rollLeapSecondString(item.primitiveValue)
        : item.primitiveValue;
    if (value == null) return null;
    if (type == 'dateTime' || type == 'instant') {
      // The date before a time or an offset. R5 and R6 allow an offset
      // straight after a date or month (2025-03-07+05:30, 2025-03Z); cut
      // only at `T`, such a value gave no date.
      for (final length in [10, 7, 4]) {
        if (value.length < length) continue;
        final rest = value.substring(length);
        if (rest.isEmpty || _afterDate.hasMatch(rest)) {
          final part = value.substring(0, length);
          return _isFhirPathDate(part) ? part : null;
        }
      }
      return null;
    }
    if (type == 'date' || utilities.systemTypeOf(item) == 'String') {
      return _isFhirPathDate(value) ? value : null;
    }
    return null;
  }

  /// What may follow the date part of a dateTime: a time, or an offset.
  static final RegExp _afterDate = RegExp(r'^(T|Z$|[+-][0-9]{2}:[0-9]{2}$)');

  /// FHIRPathDates.isDate: YYYY, YYYY-MM or YYYY-MM-DD, year from 1, a
  /// month 1-12 and a day the month has.
  static bool _isFhirPathDate(String s) {
    final match = RegExp(r'^(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?$').firstMatch(s);
    if (match == null) return false;
    final year = int.parse(match.group(1)!);
    if (year < 1) return false;
    if (match.group(2) == null) return true;
    final month = int.parse(match.group(2)!);
    if (month < 1 || month > 12) return false;
    if (match.group(3) == null) return true;
    final day = int.parse(match.group(3)!);
    final leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    final days = switch (month) {
      2 => leap ? 29 : 28,
      4 || 6 || 9 || 11 => 30,
      _ => 31,
    };
    return day >= 1 && day <= days;
  }

  /// toTime(): "the item is a Time"; "the item is a String and is
  /// convertible to a Time". Any other type is empty (this threw for one).
  List<FhirNode> funcToTime(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.length != 1) return [];
    final item = focus.first;
    // A System Time, as toDateTime() makes a System DateTime.
    if (utilities.isTimeNode(item)) {
      final value = item.primitiveValue;
      return value == null ? [] : [fpContext.factory.time(value)];
    }
    if (utilities.systemTypeOf(item) == 'String') {
      // A leading T, as a Time literal has (@T12:22), is read too. The spec
      // is silent; HL7 Java, fhirpath.js and fhirpathpy accept 'T12:22',
      // Firely does not (run 2026-12-24).
      var value = item.primitiveValue;
      if (value != null && value.startsWith('T')) value = value.substring(1);
      if (value == null || value.isEmpty) return [];
      final time = fpContext.factory.tryTime(value);
      return time == null || (time.primitiveValue ?? '').isEmpty ? [] : [time];
    }
    return [];
  }

  /// conformsTo(structure) as the bound FHIR version defines it
  /// (hl7.org/fhir/R4B/fhirpath.html and hl7.org/fhir/R5/fhirpath.html,
  /// read 2026-12-24). R4 and R4B: "If the structure cannot be resolved to
  /// a valid profile, an error is thrown. If the input contains more than
  /// one element, an error is thrown. If the input is empty, the result is
  /// empty." R5 (and the 6.0.0 ballots): "If the input is not a single
  /// item, the structure is empty, or the structure cannot be resolved to a
  /// valid profile, the result is empty." HL7 Java 7.0.10
  /// (FHIRPathEngine.funcConformsTo) gives false for any input that is not
  /// one item; the spec gives a value there, so this follows the spec.
  Future<List<FhirNode>> funcConformsTo(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    // Java 7.0.10 funcConformsTo: with no host, conformsTo cannot run.
    if (fpContext.hostServices == null) {
      throw fpContext.makeException(expr, 'FHIRPATH_HO_HOST_SERVICES', [
        'conformsTo',
      ]);
    }
    final r5 = VersionUtilities.isR5VerOrLater(fpContext.worker.getVersion());
    if (focus.isEmpty) return [];
    if (focus.length > 1) {
      if (r5) return [];
      throw fpContext.makeException(expr, 'FHIRPATH_NO_COLLECTION', [
        'conformsTo',
        focus.length,
      ]);
    }
    final url = utilities.convertListToString(
      await engine.execute(execContext, focus, expr.parameters.first, true),
    );
    // An empty structure cannot be resolved to a profile.
    final conforms = url.isEmpty
        ? null
        : await fpContext.hostServices!.conformsToProfile(
            engine,
            execContext.appInfo,
            focus.single,
            url,
          );
    if (conforms != null) return [fpContext.factory.boolean(conforms)];
    if (r5) return [];
    // Java 7.0.10 InstanceValidator.conformsToProfile throws
    // UNABLE_TO_RESOLVE_ for a profile it cannot find.
    throw fpContext.makeException(expr, 'UNABLE_TO_RESOLVE_', [url]);
  }

  Future<List<FhirNode>> funcRound(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext
          .makeExceptionPlural(focus.length, expr, 'FHIRPATH_FOCUS', [
        'round',
        focus.length,
      ]);
    }

    final base = focus[0];
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-22), round(),
    // verbatim: "Accepts input types of Decimal, or Quantity." and "When
    // used with a Quantity, the result is a Quantity with the same units."
    final isQuantity = FhirPathArithmetic.isQuantityValue(base);
    if (!isQuantity &&
        !base.hasType(['integer', 'decimal', 'unsignedInt', 'positiveInt'])) {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'round',
        '(focus)',
        base.fhirType,
        'integer, decimal or Quantity',
      ]);
    }

    var precision = 0;
    if (expr.parameters.isNotEmpty) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
      // verbatim: "If a single-input operator or function is passed an
      // empty collection as an argument, the result is an empty
      // collection". A value-less primitive is an empty one.
      final n1 =
          await _singleArg(execContext, focus, expr, 0, _ArgType.integer);
      if (n1.isEmpty) {
        return [];
      }
      final p = int.tryParse(n1[0].toString());
      if (p == null) {
        throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
          'round',
          '0',
          n1[0].fhirType,
          'integer',
        ]);
      }
      precision = p;
    }
    // round(), verbatim: "If specified, the number of digits of precision
    // must be >= 0 or the evaluation will end and signal an error to the
    // calling environment."
    if (precision < 0) {
      throw PathEngineException(
        'round(): the precision must be >= 0, not $precision',
        location: expr.start,
        expression: expr.toString(),
      );
    }

    final text = isQuantity
        ? base.getChildByName('value')?.primitiveValue
        : base.primitiveValue;
    final value = JavaBigDecimal.tryParse(text);
    if (value == null) return [];
    // The spec sets no upper limit. A precision, or a value, too large to
    // write out gives empty (HL7 Java funcRound: precision below
    // MAX_DECIMAL_SIZE and isNormalSizeDecimal).
    if (precision >= FhirPathArithmetic.maxDecimalSize) return [];
    // A value below a tenth of the last kept place rounds to zero, which
    // the spec defines; this needs no digits written out, so it holds for
    // 1e-999999999 too (|value| < 10^(digits - scale)).
    final String rounded;
    if (value.precision - value.scale <= -precision - 1) {
      rounded = JavaBigDecimal(BigInt.zero, precision).toPlainString();
    } else if (!FhirPathArithmetic.isNormalSizeDecimal(value)) {
      return [];
    } else {
      // round(), verbatim: "a decimal value greater than or equal to 0.5
      // and less than 1.0 will round to 1, and a decimal value less than or
      // equal to -0.5 and greater than -1.0 will round to -1": a half
      // rounds away from zero, exactly (Java setScale(i,
      // RoundingMode.HALF_UP)).
      rounded = value.setScaleHalfUp(precision).toPlainString();
    }
    return [
      if (isQuantity)
        _systemQuantity(base, rounded)
      else
        fpContext.factory.decimalFromString(rounded),
    ];
  }

  List<FhirNode> funcSqrt(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['sqrt', focus.length],
      );
    }

    final base = focus[0];
    final result = <FhirNode>[];

    if (utilities.isNumericNode(base)) {
      final value = int.tryParse(base.primitiveValue ?? '') ??
          double.tryParse(base.primitiveValue ?? '');
      if (value != null) {
        // A result the decimal type cannot hold (NaN, infinity) is empty.
        final val = sqrt(value);
        if (val.isFinite) {
          result.add(fpContext.factory.decimal(val));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'sqrt',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  List<FhirNode> funcAbs(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['abs', focus.length],
      );
    }

    final base = focus[0];
    final result = <FhirNode>[];

    // FHIRPath 3.0.0 abs(): "Returns the absolute value of the input." The
    // written value without its sign: exact, where a double turned
    // 1e999999999 into Infinity and 1e-999999999 into 0.0.
    String? unsigned(String? v) {
      if (JavaBigDecimal.tryParse(v) == null) return null;
      return v!.startsWith('-') || v.startsWith('+') ? v.substring(1) : v;
    }

    if (utilities.isNumericNode(base) && utilities.nodeNum(base) != null) {
      final text = unsigned(base.primitiveValue);
      if (text != null) {
        result.add(
          base.hasType(['decimal'])
              ? fpContext.factory.decimalFromString(text)
              : fpContext.factory.numericAbs(base),
        );
      }
    } else if (FhirPathArithmetic.isQuantityValue(base)) {
      final text = unsigned(base.getChildByName('value')?.primitiveValue);
      if (text != null) {
        result.add(_systemQuantity(base, text));
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'abs',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  List<FhirNode> funcCeiling(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['ceiling', focus.length],
      );
    }

    final base = focus[0];
    final result = <FhirNode>[];

    if (utilities.isNumericNode(base)) {
      final value = utilities.nodeNum(base);
      if (value != null) {
        // ceil of an infinite or NaN double has no integer: empty.
        // Outside the Integer range (FHIRPath 3.0.0, Integer, saved text
        // line 608: -2^31 to 2^31-1), empty.
        final whole = value.isFinite ? value.ceilToDouble() : double.nan;
        if (whole >= -2147483648 && whole <= 2147483647) {
          result.add(fpContext.factory.integer(whole.toInt()));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'ceiling',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  List<FhirNode> funcFloor(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['floor', focus.length],
      );
    }

    final base = focus[0];
    final result = <FhirNode>[];

    if (utilities.isNumericNode(base)) {
      final value = utilities.nodeNum(base);
      if (value != null) {
        // floor of an infinite or NaN double has no integer: empty.
        // Outside the Integer range (FHIRPath 3.0.0, Integer, saved text
        // line 608: -2^31 to 2^31-1), empty.
        final whole = value.isFinite ? value.floorToDouble() : double.nan;
        if (whole >= -2147483648 && whole <= 2147483647) {
          result.add(fpContext.factory.integer(whole.toInt()));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'floor',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  List<FhirNode> funcLn(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['ln', focus.length],
      );
    }

    final base = focus[0];
    final result = <FhirNode>[];

    if (utilities.isNumericNode(base)) {
      final value = int.tryParse(base.primitiveValue ?? '') ??
          double.tryParse(base.primitiveValue ?? '');
      if (value != null) {
        // ln of zero or a negative is not a decimal: empty.
        final val = log(value);
        if (val.isFinite) {
          result.add(fpContext.factory.decimal(val));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'ln',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  Future<List<FhirNode>> funcPower(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['power', focus.length],
      );
    }

    final base = focus[0];
    final result = <FhirNode>[];

    if (base.hasType(['integer', 'decimal', 'unsignedInt', 'positiveInt'])) {
      final n1 = await _singleArg(execContext, focus, expr, 0, _ArgType.number);
      if (n1.isEmpty) {
        return [];
      }

      final exponent = int.tryParse(n1[0].primitiveValue ?? '') ??
          double.tryParse(n1[0].primitiveValue ?? '');
      final value = int.tryParse(base.primitiveValue ?? '') ??
          double.tryParse(base.primitiveValue ?? '');
      if (exponent != null && value != null) {
        // A power the decimal type cannot hold (NaN, infinity) is empty.
        final res = pow(value, exponent);
        if (res.isFinite) {
          result.add(fpContext.factory.decimal(res));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'power',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  List<FhirNode> funcSum(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    FhirNode? sum;

    // Every item is type-checked first. Then a total that includes an item
    // with no value is unknown: empty, as in fhirpath.js 6.0.0 and
    // fhirpathpy 3.0.3 (run 2026-12-18).
    final unknown = focus.any(utilities.hasNoValue);
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), sum(), verbatim:
    // "Accepts input collections with items of type: Integer, Long, Decimal
    // or Quantity." and "( 1.0 'mg' | 2.0 'mg' | 3.0 'mg' | 4.0 'mg' |
    // 5.0 'mg' ).sum() // 15.0 'mg'". Quantities add by the + operator,
    // which converts units (fhirpath.js 6.0.0 gives the same, run
    // 2026-12-18: (1 'g' | 500 'mg').sum() is 1500 'mg').
    if (focus.isNotEmpty && focus.every(FhirPathArithmetic.isQuantityValue)) {
      // A Quantity with no value makes the total unknown, as a value-less
      // number does.
      if (focus.any(
        (q) => q.getChildByName('value')?.primitiveValue == null,
      )) {
        return [];
      }
      // FHIRPath 3.0.0 `sum() : ... | Quantity`: one item is still a new
      // System Quantity, as a total of several is.
      var total = <FhirNode>[
        _systemQuantity(
          focus.first,
          focus.first.getChildByName('value')?.primitiveValue,
        ),
      ];
      for (final item in focus.skip(1)) {
        total = operations.opPlus(total, [item], expr);
        if (total.isEmpty) {
          return [];
        }
      }
      return total;
    }
    for (final item in focus) {
      if (utilities.isNumericNode(item)) {
        if (unknown) {
          continue;
        }
        if (sum == null) {
          sum = item;
        } else {
          sum = utilities.numericResult(
            utilities.nodeNum(sum)! + utilities.nodeNum(item)!,
            sum,
            item,
          );
        }
      } else {
        throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
          'sum',
          '(focus)',
          item.fhirType,
          'integer or decimal',
        ]);
      }
    }

    if (unknown || sum == null) return [];
    // One item: still a new System value (FHIRPath 3.0.0
    // `sum() : Integer | Long | Decimal | Quantity`), its text kept.
    if (identical(sum, focus.first)) {
      return [
        if (sum.fhirType == 'decimal')
          fpContext.factory.decimalFromString(sum.primitiveValue)
        else
          fpContext.factory.integer(utilities.nodeNum(sum)),
      ];
    }
    return [sum];
  }

  List<FhirNode> funcExp(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['exp', focus.length],
      );
    }

    final base = focus.first;
    final result = <FhirNode>[];
    if (utilities.isNumericNode(base)) {
      final d = int.tryParse(base.primitiveValue ?? '') ??
          double.tryParse(base.primitiveValue ?? '');
      if (d != null) {
        // exp past the double range is infinite: empty.
        final val = exp(d);
        if (val.isFinite) {
          result.add(fpContext.factory.decimal(val));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'exp',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  Future<List<FhirNode>> funcLog(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['log', focus.length],
      );
    }

    final base = focus.first;
    final result = <FhirNode>[];
    if (base.hasType(['integer', 'decimal', 'unsignedInt', 'positiveInt'])) {
      final n1 = await _singleArg(execContext, focus, expr, 0, _ArgType.number);
      if (n1.isEmpty) {
        return [];
      }
      final e = int.tryParse(n1.first.primitiveValue ?? '') ??
          double.tryParse(n1.first.primitiveValue ?? '');
      final d = int.tryParse(base.primitiveValue ?? '') ??
          double.tryParse(base.primitiveValue ?? '');
      if (e != null && d != null) {
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), log(), verbatim: "If
        // the input is 0 or negative, the evaluation will end and signal an
        // error to the calling environment. If the base argument is 0 or
        // negative, the evaluation will end and signal an error to the
        // calling environment." Firely SDK 5.13.4 raises an error for each
        // (run 2026-12-18).
        if (d <= 0 || e <= 0) {
          throw PathEngineException(
            'log: the ${d <= 0 ? 'input' : 'base'} must be greater than 0',
            location: expr.start,
            expression: expr.toString(),
          );
        }
        // Base 1 is not covered by the specification; the result is not a
        // decimal: empty.
        final val = log(d) / log(e);
        if (val.isFinite) {
          result.add(fpContext.factory.decimal(val));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'log',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  List<FhirNode> funcTruncate(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    if (focus.isEmpty) {
      return [];
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['truncate', focus.length],
      );
    }

    final base = focus.first;
    final result = <FhirNode>[];
    if (base.hasType(['integer', 'decimal', 'unsignedInt', 'positiveInt'])) {
      // FHIRPath 3.0.0 truncate(): "Returns the integer portion of the
      // input." Read exactly: a value too large to write out, or whose
      // integer part is outside a Dart int, gives empty (int.parse threw a
      // FormatException on 1e999999999).
      final value = JavaBigDecimal.tryParse(base.primitiveValue);
      if (value != null && FhirPathArithmetic.isNormalSizeDecimal(value)) {
        final whole = value.integerPart;
        // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text line 608, read 2026-12-22), Integer, verbatim: "The Integer
        // type represents whole numbers in the range -2^31 to 2^31-1".
        // Outside it, empty, as integer arithmetic overflow is.
        if (FhirPathArithmetic.inIntRange(whole)) {
          result.add(fpContext.factory.integer(whole.toInt()));
        }
      }
    } else {
      throw fpContext.makeException(expr, 'FHIRPATH_WRONG_PARAM_TYPE', [
        'truncate',
        '(focus)',
        base.fhirType,
        'integer or decimal',
      ]);
    }

    return result;
  }

  /// A dateTime's value with a leap second rolled into the next minute,
  /// for the boundary functions. At the end of 9999 that minute is in year
  /// 10000: an error, as N1 6.7 has date arithmetic do ("If the resulting
  /// year is out of range, an error is thrown").
  String _leapRolled(String? value, ExpressionNode expr) {
    final rolled = SystemDateTime.rollLeapSecondString(value);
    if (rolled == null && value != null) {
      throw PathEngineException(
        'The leap second in $value falls in year 10000, which is out of '
        'range',
        location: expr.start,
        expression: expr.toString(),
      );
    }
    return rolled ?? '';
  }

  /// A decimal or Quantity boundary is computed only for a precision of 0
  /// to 16, as in HL7 Java core 7.0.10 (funcLowBoundary/funcHighBoundary:
  /// `precision >= 0 && precision < 17`). FHIRPath 3.0.0, lowBoundary,
  /// verbatim: "If the precision is greater than the maximum possible
  /// precision of the implementation, the result is empty". The spec is
  /// silent on a negative precision; HL7 Java and fhirpath.js 6.0.0 give
  /// empty (run 2026-12-21), as does HL7's tests-fhir-r4b.xml.
  ///
  /// A value too large to expand (1e999999999) also gives empty: HL7 Java's
  /// isNormalSizeDecimal guard, and HL7's tests-fhir-r4b.xml
  /// (testLargeExponentDecLowBoundary). The spec is silent on magnitude.
  static bool _boundaryPrecisionOk(int? precision) =>
      precision == null || (precision >= 0 && precision < 17);

  Future<List<FhirNode>> funcLowBoundary(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    if (focus.isEmpty) {
      return utilities.makeNull();
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['lowBoundary', focus.length],
      );
    }

    // The input type is checked before the argument, so an empty
    // argument does not hide a wrong input (round() does the same).
    if (!focus.first.hasType(const [
      'decimal',
      'integer',
      'date',
      'dateTime',
      'time',
      'Quantity',
    ])) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_WRONG_PARAM_TYPE',
        ['lowBoundary', '(focus)', focus.first.fhirType, 'decimal or date'],
      );
    }

    int? precision;
    if (expr.parameters.isNotEmpty) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
      // verbatim: "If a single-input operator or function is passed an
      // empty collection as an argument, the result is an empty
      // collection". A value-less primitive is an empty one.
      final n1 =
          await _singleArg(execContext, focus, expr, 0, _ArgType.integer);
      if (n1.isEmpty) {
        return [];
      }
      precision = int.tryParse(n1.first.primitiveValue ?? '');
    }

    final base = focus.first;
    final result = <FhirNode>[];

    if (base.hasType(['decimal', 'integer'])) {
      if (_boundaryPrecisionOk(precision) &&
          FhirPathArithmetic.isNormalSizeDecimalText(base.primitiveValue)) {
        // The boundary is an exact decimal STRING (trailing zeros are
        // significant); construct from the string to preserve it (Java
        // reference: new DecimalType(Utilities.lowBoundaryForDecimal(...))).
        result.add(
          fpContext.factory.decimalFromString(
            (base.primitiveValue ?? '').lowBoundaryForDecimal(precision ?? 8),
          ),
        );
      }
    } else if (base.hasType(['date'])) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19),
      // lowBoundary(), verbatim: "returns the same type as the value in the
      // input collection", "If no precision is specified, the greatest
      // precision of the type of the input value is used" and "If the
      // precision is greater than the maximum possible precision of the
      // implementation, the result is empty". A Date's greatest precision
      // is 8 (YYYYMMDD). fhirpath.js 6.0.0 agrees on all three; HL7 Java
      // (core 7.0.10) and Firely SDK 5.13.4 return a DateTime (run
      // 2026-12-19). The spec's own "(i.e. ... 4 for Date ...)" contradicts
      // "greatest precision"; Java and fhirpath.js use 8.
      if (precision != null && precision > 8) return result;
      result.add(
        fpContext.factory.dateTimeOfType(
          'date',
          (base.primitiveValue ?? '').lowBoundaryForDate(precision ?? 8),
          disallowExtensions: true,
        ),
      );
    } else if (base.hasType(['dateTime'])) {
      result.add(
        fpContext.factory.dateTimeOfType(
          'dateTime',
          _leapRolled(base.primitiveValue, expr)
              .lowBoundaryForDate(precision ?? 17),
          disallowExtensions: true,
        ),
      );
    } else if (base.hasType(['time'])) {
      result.add(
        fpContext.factory.time(
          (base.primitiveValue ?? '').lowBoundaryForTime(precision ?? 9),
        ),
      );
    } else if (base.hasType(['Quantity'])) {
      // Quantity.value, read as Java's getNamedValue(base, "value") does
      // (core 7.0.10). The boundary string is preserved.
      final value = base.getChildByName('value')?.primitiveValue;
      if (_boundaryPrecisionOk(precision) &&
          FhirPathArithmetic.isNormalSizeDecimalText(value)) {
        result.add(
          _systemQuantity(
            base,
            (value ?? '').lowBoundaryForDecimal(precision ?? 8),
          ),
        );
      }
    } else {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_WRONG_PARAM_TYPE',
        ['lowBoundary', '(focus)', base.fhirType, 'decimal or date'],
      );
    }

    return result;
  }

  Future<List<FhirNode>> funcHighBoundary(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) async {
    if (focus.isEmpty) {
      return utilities.makeNull();
    }
    if (focus.length > 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['highBoundary', focus.length],
      );
    }

    // The input type is checked before the argument, so an empty
    // argument does not hide a wrong input (round() does the same).
    if (!focus.first.hasType(const [
      'decimal',
      'integer',
      'date',
      'dateTime',
      'time',
      'Quantity',
    ])) {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_WRONG_PARAM_TYPE',
        ['highBoundary', '(focus)', focus.first.fhirType, 'decimal or date'],
      );
    }

    int? precision;
    if (expr.parameters.isNotEmpty) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18),
      // verbatim: "If a single-input operator or function is passed an
      // empty collection as an argument, the result is an empty
      // collection". A value-less primitive is an empty one.
      final n1 =
          await _singleArg(execContext, focus, expr, 0, _ArgType.integer);
      if (n1.isEmpty) {
        return [];
      }
      precision = int.tryParse(n1.first.primitiveValue ?? '');
    }

    final base = focus.first;
    final result = <FhirNode>[];

    if (base.hasType(['decimal', 'integer'])) {
      if (_boundaryPrecisionOk(precision) &&
          FhirPathArithmetic.isNormalSizeDecimalText(base.primitiveValue)) {
        // See funcLowBoundary — the exact string form is preserved.
        result.add(
          fpContext.factory.decimalFromString(
            (base.primitiveValue ?? '').highBoundaryForDecimal(precision ?? 8),
          ),
        );
      }
    } else if (base.hasType(['date'])) {
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19),
      // highBoundary(), verbatim: "returns the same type as the value in the
      // input collection", "If no precision is specified, the greatest
      // precision of the type of the input value is used" and "If the
      // precision is greater than the maximum possible precision of the
      // implementation, the result is empty". A Date's greatest precision
      // is 8 (YYYYMMDD). fhirpath.js 6.0.0 agrees on all three; HL7 Java
      // (core 7.0.10) and Firely SDK 5.13.4 return a DateTime (run
      // 2026-12-19). The spec's own "(i.e. ... 4 for Date ...)" contradicts
      // "greatest precision"; Java and fhirpath.js use 8.
      if (precision != null && precision > 8) return result;
      result.add(
        fpContext.factory.dateTimeOfType(
          'date',
          (base.primitiveValue ?? '').highBoundaryForDate(precision ?? 8),
          disallowExtensions: true,
        ),
      );
    } else if (base.hasType(['dateTime'])) {
      result.add(
        fpContext.factory.dateTimeOfType(
          'dateTime',
          _leapRolled(base.primitiveValue, expr)
              .highBoundaryForDate(precision ?? 17),
          disallowExtensions: true,
        ),
      );
    } else if (base.hasType(['time'])) {
      result.add(
        fpContext.factory.time(
          (base.primitiveValue ?? '').highBoundaryForTime(precision ?? 9),
        ),
      );
    } else if (base.hasType(['Quantity'])) {
      // See the lowBoundary Quantity branch.
      final value = base.getChildByName('value')?.primitiveValue;
      if (_boundaryPrecisionOk(precision) &&
          FhirPathArithmetic.isNormalSizeDecimalText(value)) {
        result.add(
          _systemQuantity(
            base,
            (value ?? '').highBoundaryForDecimal(precision ?? 8),
          ),
        );
      }
    } else {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_WRONG_PARAM_TYPE',
        ['highBoundary', '(focus)', base.fhirType, 'decimal or date'],
      );
    }

    return result;
  }

  List<FhirNode> funcPrecision(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode expr,
  ) {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), precision(), verbatim: "If the input collection is empty,
    // the result is empty."
    if (focus.isEmpty) {
      return const [];
    }
    if (focus.length != 1) {
      throw fpContext.makeExceptionPlural(
        focus.length,
        expr,
        'FHIRPATH_FOCUS',
        ['precision', focus.length],
      );
    }

    final base = focus.first;
    final result = <FhirNode>[];

    if (base.hasType(['decimal'])) {
      result.add(
        fpContext.factory.integer(
          (base.primitiveValue ?? '').getDecimalPrecision(),
        ),
      );
    } else if (base.hasType(['date', 'dateTime'])) {
      result.add(
        fpContext.factory.integer(
          (base.primitiveValue ?? '').getDatePrecision(),
        ),
      );
    } else if (base.hasType(['time'])) {
      result.add(
        fpContext.factory.integer(
          (base.primitiveValue ?? '').getTimePrecision(),
        ),
      );
    } else {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_WRONG_PARAM_TYPE',
        ['highBoundary', '(focus)', base.fhirType, 'decimal or date'],
      );
    }

    return result;
  }

  /// Java FHIRPathEngine.getNamedValue (core 7.0.10): the primitive value
  /// of [base]'s single [name] child, or null. This read the child's own
  /// children instead, so a Quantity's system and code were always null and
  /// comparable() was false even for the same unit.
  String? getNamedValue(FhirNode base, String name) {
    final values = base.getChildrenByName(name);
    return values.length == 1 ? values.first.primitiveValue : null;
  }

  Future<List<FhirNode>> funcSupersetOf(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) async {
    final target = await engine.execute(
      execContext,
      execContext.focusResource == null ? focus : [execContext.focusResource!],
      exp.parameters[0],
      true,
    );

    var valid = true;
    for (final item in target) {
      // As org.hl7.fhir.core 7.0.10 funcSupersetOf.
      fpContext.checkLimits(
        exp,
        null,
        work: focus.length,
        limits: execContext.limits,
      );
      var found = false;
      for (final t in focus) {
        // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 5.1.8 and
        // 5.1.9: "Membership is determined using the = (Equals) (=)
        // operation." An empty `=` is not membership, as for `in`. Model
        // deep equality (HL7's Java engine uses compareDeep) matched a
        // time with no offset to one in UTC that `=` leaves empty.
        if (utilities.doEquals(item, t) ?? false) {
          found = true;
          break;
        }
      }
      if (!found) {
        valid = false;
        break;
      }
    }

    return [fpContext.factory.boolean(valid)];
  }

  List<FhirNode> funcType(
    ExecutionContext execContext,
    List<FhirNode> focus,
    ExpressionNode exp,
  ) {
    return focus.map(fpContext.factory.classTypeInfo).toList();
  }

  ///
  /// ***************************************
  /// UTILITIES
  /// ***************************************
  ///

  List<FhirNode> resolveConstantWithBase(
    ExecutionContext execContext,
    FhirNode? constant,
    bool beforeContext,
    ExpressionNode expr,
    bool explicitConstant,
  ) {
    if (constant == null) {
      return [];
    }

    if (constant is! FHIRConstant) {
      return [constant];
    }

    final c = constant;
    if (c.value.startsWith('%')) {
      final varName = c.value.substring(1);
      if (execContext.hasDefinedVariable(varName)) {
        return execContext.getDefinedVariable(varName);
      }
      final resolved = resolveConstantWithString(
        execContext,
        c.value,
        beforeContext,
        expr,
        explicitConstant,
      );
      return resolved;
    } else if (c.value.startsWith('@')) {
      return [
        processDateConstant(execContext.appInfo, c.value.substring(1), expr),
      ];
    } else {
      throw fpContext
          .makeException(expr, 'FHIRPATH_UNKNOWN_CONSTANT', [c.value]);
    }
  }

  List<FhirNode> resolveConstantWithString(
    ExecutionContext execContext,
    String s,
    bool beforeContext,
    ExpressionNode expr,
    bool explicitConstant,
  ) {
    switch (s) {
      case '%sct':
        return [fpContext.factory.string('http://snomed.info/sct')];
      case '%loinc':
        return [fpContext.factory.string('http://loinc.org')];
      case '%ucum':
        return [fpContext.factory.string('http://unitsofmeasure.org')];
      case '%resource':
        if (execContext.focusResource == null) {
          throw fpContext.makeException(
            expr,
            'FHIRPATH_CANNOT_USE',
            ['%resource', 'no focus resource'],
          );
        }
        return [execContext.focusResource!];
      case '%rootResource':
        if (execContext.rootResource == null) {
          throw fpContext.makeException(
            expr,
            'FHIRPATH_CANNOT_USE',
            ['%rootResource', 'no focus resource'],
          );
        }
        return [execContext.rootResource!];
      case '%context':
        return execContext.context == null ? [] : [execContext.context!];
      case '%us-zip':
        return [fpContext.factory.string('[0-9]{5}(-[0-9]{4}){0,1}')];
      default:
        if (s.startsWith('%`vs-')) {
          return [
            fpContext.factory.string(
              'http://hl7.org/fhir/ValueSet/${s.substring(5, s.length - 1)}',
            ),
          ];
        } else if (s.startsWith('%`cs-')) {
          return [
            fpContext.factory
                .string('http://hl7.org/fhir/${s.substring(5, s.length - 1)}'),
          ];
        } else if (s.startsWith('%`ext-')) {
          return [
            fpContext.factory.string(
              'http://hl7.org/fhir/StructureDefinition/${s.substring(6, s.length - 1)}',
            ),
          ];
        } else {
          // A host that does not know the name answers null: the same
          // unknown constant as with no host (Java resolveConstant: "the
          // value of the reference (or null, if it's not valid)").
          final value = fpContext.hostServices?.resolveConstant(
            engine,
            execContext.appInfo,
            s.substring(1),
            beforeContext,
            explicitConstant,
          );
          if (value == null) {
            throw fpContext.makeException(expr, 'FHIRPATH_UNKNOWN_CONSTANT', [
              s,
            ]);
          }
          return value;
        }
    }
  }

  FhirNode processDateConstant(
    Object? appInfo,
    String value,
    ExpressionNode expr,
  ) {
    FhirNode? result;

    if (value.startsWith('T')) {
      result = fpContext.factory.tryTime(value.replaceFirst('T', ''));
    } else if (value.contains('T')) {
      result = fpContext.factory.tryDateTime(value) ??
          fpContext.factory.tryTime(value);
    } else {
      result = fpContext.factory.tryDate(value) ??
          fpContext.factory.tryDateTime(value) ??
          fpContext.factory.tryTime(value);
    }
    if (result != null) return result;
    throw fpContext.makeException(
      expr,
      'FHIRPATH_INVALID_DATE',
      [value],
    );
  }

  bool equivalentNumberAsString(String? l, String? r) {
    if ((l == null || l.isEmpty) && (r == null || r.isEmpty)) {
      return true;
    }
    if ((l == null || l.isEmpty) || (r == null || r.isEmpty)) {
      return false;
    }
    if (!l.isDecimal() || !r.isDecimal()) {
      return false;
    }

    final dl = int.tryParse(l) ?? double.parse(l);
    final dr = int.tryParse(r) ?? double.parse(r);

    return dl == dr;
  }

  ExecutionContext changeThisExecutionContext(
    ExecutionContext execContext,
    FhirNode newThis,
  ) {
    final newContext = ExecutionContext(
      appInfo: execContext.appInfo,
      focusResource: execContext.focusResource,
      rootResource: execContext.rootResource,
      context: execContext.context,
      thisItem: newThis,
      holders: execContext.holders,
    );
    // append all of the defined variables from the context into the new context
    if (execContext.definedVariables != null) {
      for (final s in execContext.definedVariables?.keys ?? <String>[]) {
        newContext.setDefinedVariable(
          s,
          execContext.definedVariables![s],
          fpContext.worker,
        );
      }
    }
    return newContext;
  }

  ExecutionTypeContext changeThisExecutionTypeContext(
    ExecutionTypeContext execContext,
    TypeDetails newThis,
  ) {
    final newContext = ExecutionTypeContext(
      execContext.appInfo,
      execContext.resource,
      execContext.context,
      newThis,
    );
    // append all of the defined variables from the context into the new context
    if (execContext.definedVariables != null) {
      for (final s in execContext.definedVariables?.keys ?? <String>[]) {
        newContext.setDefinedVariable(s, execContext.definedVariables![s]);
      }
    }
    return newContext;
  }

  List<FhirNode> baseToList(FhirNode b) {
    return [b];
  }

  /// What a function's parameters are evaluated on: \$this, the item the
  /// expression is being evaluated for, not the function's input. HL7's
  /// FHIRPathEngine evaluates them on baseToList(context.thisItem) in every
  /// function but aggregate, iif and defineVariable
  /// (hapifhir/org.hl7.fhir.core, org.hl7.fhir.r5 FHIRPathEngine): in
  /// `select(path.substring(path.indexOf('.') + 1))` the parameter's
  /// `path` is the element's, as it is for the input.
  List<FhirNode> _this(ExecutionContext execContext) {
    final item = execContext.thisItem;
    return item == null ? <FhirNode>[] : [item];
  }

  /// Adds what trace() was given to the log (unless the host takes it). As
  /// org.hl7.fhir.core 7.0.10 addToLog: the log is limited to the run's
  /// string limit; past that it ends with an ellipsis and nothing more is
  /// added, since trace() can be called for each item of a big collection.
  void writeToLog(String name, List<FhirNode> contents) {
    if (fpContext.hostServices == null ||
        !fpContext.hostServices!.fpLog(name, contents)) {
      final max =
          ExecutionLimits.current?.maxStringLength ?? fpContext.maxStringLength;
      final log = fpContext.fpLog;
      if (_logIsFull(log, max)) return;
      if (log.length > 0) {
        log.write('; ');
      }
      log
        ..write(name)
        ..write(': ');
      var first = true;
      for (final b in contents) {
        if (_logIsFull(log, max)) return;
        if (first) {
          first = false;
        } else {
          log.write(',');
        }
        log.write(utilities.convertToString(b));
      }
      _logIsFull(log, max);
    }
  }

  /// Whether [log] has reached [max] characters (0 or less: no limit). When
  /// it first does, it is cut there and ends with an ellipsis
  /// (org.hl7.fhir.core 7.0.10 logIsFull).
  static bool _logIsFull(StringBuffer log, int max) {
    if (max <= 0 || log.length < max) {
      // The log was cleared (each evaluation starts with an empty one), so
      // it has not been cut.
      _logCut[log] = null;
      return false;
    }
    // A StringBuffer cannot be read a character at a time, so a log already
    // cut is remembered rather than copied out again on every call.
    if (log.length == max && _logCut[log] == max) return true;
    final text = log.toString();
    log
      ..clear()
      ..write(text.substring(0, max - 1))
      ..write('\u2026');
    _logCut[log] = max;
    return true;
  }

  static final Expando<int> _logCut = Expando<int>();

  String forLog() {
    if (fpContext.fpLog.length > 0) {
      return ' (${fpContext.fpLog})';
    } else {
      return '';
    }
  }

  bool hasType(FhirNode b, List<String> names) {
    final t = b.fhirType;
    for (final n in names) {
      if (n.equalsIgnoreCase(t)) return true;
    }
    return false;
  }

  /// [v] as HL7 Java's `new BigDecimal(v)` prints it: the written
  /// precision kept (1.50), a sign or leading zeros dropped (+5 and 005 are
  /// 5).
  static String _plainDecimal(String v) =>
      JavaBigDecimal.tryParse(v)?.toPlainString() ?? v;

  /// A System.Quantity [v] [code] in UCUM: the unit is the code, as in a
  /// quantity literal (FHIRPath 3.0.0: a Quantity's unit "is required to be
  /// either a valid ... [UCUM] unit or one of the calendar duration
  /// keywords"), and the value keeps its written string.
  FhirNode quantityFromUcum(String v, String code) {
    return FhirPathArithmetic(fpContext, utilities).makeSystemQuantity(
      value: _plainDecimal(v),
      unit: code,
      system: 'http://unitsofmeasure.org',
      code: code,
    );
  }
}

/// The type a single-value parameter takes, for [FhirPathFunctions._singleArg].
enum _ArgType {
  string('String'),
  integer('Integer'),
  number('Integer or Decimal');

  const _ArgType(this.label);

  final String label;
}
