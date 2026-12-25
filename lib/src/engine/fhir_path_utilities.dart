// ignore_for_file: public_member_api_docs, avoid_positional_boolean_parameters

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/context/fhir_worker_context.dart';
import 'package:fhir_path/src/internal.dart';
import 'package:fhir_path/src/utils/path_string_extensions.dart';
import 'package:fhir_path/src/validation/terminology_service_error_class.dart';
import 'package:fhir_path/src/validation/validation_result.dart';
import 'package:ucum/ucum.dart';

/// Internal utilities class for FHIRPath engine.
///
/// This class contains helper methods used by operations, functions, and
/// execution. It is not part of the public API - users should use
/// [FHIRPathEngine] instead.
class FhirPathUtilities {
  FhirPathUtilities(this.fpContext);

  final FhirPathContext fpContext;

  // String conversion helpers
  String convertToString(FhirNode item) {
    if (item.isPrimitive) {
      return item.primitiveValue ?? '';
    } else if (isQuantityNode(item)) {
      final unit = qtyUnit(item);
      final system = qtySystem(item);
      final valueStr = _firstChildPrimitive(item, 'value');
      if (unit != null &&
          [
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
          ].contains(unit) &&
          (system == null || system == 'http://unitsofmeasure.org')) {
        return '$valueStr $unit';
      }
      if (system == 'http://unitsofmeasure.org') {
        final u = "'${qtyCode(item)}'";
        return '$valueStr $u';
      } else {
        return item.toString();
      }
    } else {
      return item.toString();
    }
  }

  String convertListToString(List<FhirNode> items) {
    final b = StringBuffer();
    var first = true;
    for (final item in items) {
      if (first) {
        first = false;
      } else {
        b.write(',');
      }

      b.write(convertToString(item));
    }
    return b.toString();
  }

  /// Orders two strings by character (Unicode scalar value). FHIRPath 3.0.0
  /// (hl7.org/fhirpath/STU3/en, Comparison, read 2026-12-17): "String
  /// ordering is strictly lexical and is based on the Unicode value of the
  /// individual characters." Dart's compareTo orders UTF-16 code units,
  /// which puts U+1F525 before U+FFFF.
  static int compareByCharacter(String a, String b) {
    final ia = a.runes.iterator;
    final ib = b.runes.iterator;
    while (true) {
      final ha = ia.moveNext();
      final hb = ib.moveNext();
      if (!ha || !hb) return ha == hb ? 0 : (ha ? 1 : -1);
      final c = ia.current.compareTo(ib.current);
      if (c != 0) return c;
    }
  }

  List<FhirNode> makeBoolean(bool value) {
    return <FhirNode>[fpContext.factory.boolean(value)];
  }

  /// The FHIR primitive type names FHIRPath treats as numbers. Mirrors the
  /// `FhirNumber` hierarchy (note: `integer64` is NOT a `FhirNumber`).
  static const Set<String> numericTypeNames = {
    'decimal',
    'integer',
    'positiveInt',
    'unsignedInt',
  };

  /// The integer-kind FHIR primitive type names (the `FhirNumber` hierarchy
  /// minus `decimal`).
  static const Set<String> integerTypeNames = {
    'integer',
    'positiveInt',
    'unsignedInt',
  };

  /// The FHIR primitive type names FHIRPath treats as `System.DateTime` /
  /// `System.Date`. Mirrors the `FhirDateTimeBase` hierarchy.
  static const Set<String> dateTimeTypeNames = {
    'date',
    'dateTime',
    'instant',
  };

  /// Whether [node] is a date/dateTime/instant primitive — the
  /// model-independent equivalent of `node is FhirDateTimeBase`.
  bool isDateTimeNode(FhirNode node) =>
      node.isPrimitive && dateTimeTypeNames.contains(node.fhirType);

  /// Whether [node] is a `time` primitive — the model-independent equivalent
  /// of `node is FhirTime`.
  bool isTimeNode(FhirNode node) => node.isPrimitive && node.fhirType == 'time';

  /// Compares two date/dateTime/instant nodes under FHIRPath partial-precision
  /// semantics, reading each node's value string via the node contract.
  /// Returns null when the comparison is indeterminate (differing precision).
  bool? compareDateTimeNodes(
    FhirNode left,
    FhirNode right,
    TemporalComparator comparator,
  ) =>
      SystemDateTime.compareStrings(
        left.primitiveValue,
        right.primitiveValue,
        comparator,
      );

  /// Compares two `time` nodes component-wise, reading each value string via
  /// the node contract. Returns null when the operands differ in precision.
  bool? compareTimeNodes(
    FhirNode left,
    FhirNode right,
    TemporalComparator comparator,
  ) =>
      SystemTime.compareStrings(
        left.primitiveValue,
        right.primitiveValue,
        comparator,
      );

  /// Whether [node] is a numeric primitive — the model-independent equivalent
  /// of `node is FhirNumber`, decided from the node's [FhirNode.fhirType]
  /// rather than its Dart class so the engine needn't name FHIR value types.
  bool isNumericNode(FhirNode node) =>
      node.isPrimitive && numericTypeNames.contains(node.fhirType);

  /// Reads [node]'s numeric value as a Dart [num], mirroring
  /// `FhirNumber.valueNum` exactly (int for integer kinds, double for
  /// decimal). Returns null when the value is absent or unparseable.
  num? nodeNum(FhirNode node) {
    final s = node.primitiveValue;
    if (s == null) {
      return null;
    }
    return node.fhirType == 'decimal'
        ? double.tryParse(s)
        : int.tryParse(s) ?? double.tryParse(s);
  }

  /// Builds the FHIR-typed result of a binary numeric operation on operands
  /// [l] and [r] whose computed value is [value], mirroring
  /// `FhirNumber._operateOrNull`: a decimal when either operand is a decimal,
  /// otherwise an integer when [value] is a Dart `int` (`FhirNumber.fromNum`),
  /// else a decimal, as a System value. Used by sum(); the
  /// arithmetic operators are [FhirPathArithmetic]'s.
  FhirNode numericResult(num value, FhirNode l, FhirNode r) {
    final eitherDecimal = l.fhirType == 'decimal' || r.fhirType == 'decimal';
    return eitherDecimal || value is! int
        ? fpContext.factory.decimal(value)
        : fpContext.factory.integer(value);
  }

  /// Whether [node] is a FHIR primitive with no value (extensions only).
  /// FHIR R5 fhirpath.html 2.1.9.1.5, getValue(): "Return the underlying
  /// system value for the FHIR primitive if the input collection contains a
  /// single value which is a FHIR primitive, and it has a primitive value
  /// ... Otherwise the return value is empty." Where its value is read, it
  /// counts as an empty collection.
  bool hasNoValue(FhirNode node) =>
      node.isPrimitive && node.primitiveValue == null;

  /// [nodes] as an input or operand that must be one item: empty when it
  /// is one item with no value ([hasNoValue]). A collection of several is
  /// left as it is, so the caller's more-than-one-item error still fires.
  List<FhirNode> valued(List<FhirNode> nodes) =>
      nodes.length == 1 && hasNoValue(nodes.first) ? const [] : nodes;

  /// Whether [node] has any populated child — verbatim port of
  /// `FhirBase.hasValues`, expressed over the node contract.
  bool nodeHasValues(FhirNode node) {
    for (final child in node.listChildrenNames()) {
      if (node.getChildByName(child) != null) {
        return true;
      }
    }
    return false;
  }

  /// Whether [node] is a `Quantity` — the model-independent form of
  /// `node is Quantity`, decided from [FhirNode.fhirType].
  bool isQuantityNode(FhirNode node) =>
      FhirPathArithmetic.isQuantityValue(node);

  /// The FHIRPath System type of [node]: 'Boolean', 'String', 'Integer',
  /// 'Long', 'Decimal', 'Date', 'DateTime', 'Time' or 'Quantity', or null
  /// for any other type. A FHIR primitive maps as FHIR defines it: the
  /// System type of its `value` element in the published StructureDefinitions
  /// (hl7.fhir.r4b.core 4.3.0 and hl7.fhir.r5.core 5.0.0, read 2026-12-24),
  /// and FHIR fhirpath.html's mapping table (R4B and R5, read 2026-12-24):
  /// "FHIR.integer, FHIR.unsignedInt, FHIR.positiveInt System.Integer",
  /// "FHIR.integer64 System.Long" (R5). The definitions type positiveInt and
  /// unsignedInt's value as System.String; both derive from integer, the
  /// table says Integer, and every engine reads them as numbers. A
  /// Quantity the engine made (a literal, a conversion) is a Quantity. A
  /// FHIR Quantity, or one of its specialisations (Age, Duration ...), is
  /// one only with a UCUM code: fhirpath.html "Use of FHIR Quantity" (R4B
  /// and R5), verbatim: "The Mapping from FHIR Quantity to FHIRPath
  /// System.Quantity can only be applied if the FHIR Quantity has a UCUM
  /// code - i.e. a system of http://unitsofmeasure.org, and a code is
  /// present."
  String? systemTypeOf(FhirNode node) {
    final type = node.fhirType;
    final primitive = _systemTypeOfPrimitive[type];
    if (primitive != null) return primitive;
    if (!isQuantityNode(node)) return null;
    if (_isSystemValue(node)) return 'Quantity';
    // The stored parts: qtyCode/qtySystem give a year's mapped parts.
    final code = _firstChildPrimitive(node, 'code');
    return _firstChildPrimitive(node, 'system') ==
                'http://unitsofmeasure.org' &&
            code != null &&
            code.isNotEmpty
        ? 'Quantity'
        : null;
  }

  /// FHIR data, not a value the engine made: a JSON content tree always; a
  /// node the binding says is not a System value.
  bool isFhirData(FhirNode node) {
    if (node is JsonNode) return true;
    final worker = fpContext.worker;
    return worker is FhirWorkerContext && !worker.binding.isSystemValue(node);
  }

  /// A value the engine made (FHIRPath System value), as the binding tells
  /// it apart from FHIR data.
  bool _isSystemValue(FhirNode node) {
    final worker = fpContext.worker;
    return node is! JsonNode &&
        worker is FhirWorkerContext &&
        worker.binding.isSystemValue(node);
  }

  static const Map<String, String> _systemTypeOfPrimitive = {
    'boolean': 'Boolean',
    'string': 'String',
    'uri': 'String',
    'url': 'String',
    'canonical': 'String',
    'code': 'String',
    'oid': 'String',
    'id': 'String',
    'uuid': 'String',
    'sid': 'String',
    'markdown': 'String',
    'base64Binary': 'String',
    'xhtml': 'String',
    'integer': 'Integer',
    'unsignedInt': 'Integer',
    'positiveInt': 'Integer',
    'integer64': 'Long',
    'decimal': 'Decimal',
    'date': 'Date',
    'dateTime': 'DateTime',
    'instant': 'DateTime',
    'time': 'Time',
  };

  /// Negates a decimal STRING exactly — sign flip with the representation
  /// (scale, trailing zeros) preserved, and no negative zero. This is what
  /// the Java reference's BigDecimal arithmetic produces for unary minus
  /// (`BigDecimal.negate()` keeps the scale; a BigDecimal zero has no sign),
  /// where double arithmetic would render `-120.50` as `-120.5` and negate
  /// `0.0` to `-0.0`.
  String negateDecimalString(String s) {
    var v = s.startsWith('+') ? s.substring(1) : s;
    final negative = v.startsWith('-');
    if (negative) {
      v = v.substring(1);
    }
    // A zero has no sign.
    if (v.replaceAll('.', '').replaceAll('0', '').isEmpty) {
      return v;
    }
    return negative ? v : '-$v';
  }

  /// Whether [item] is in the value set [vs]: true or false, or null when
  /// that couldn't be decided. A port of HL7 Java's FHIRPathEngine
  /// .membership (org.hl7.fhir.core master, read 2026-12-25): a code,
  /// string or uri is checked with the system guessed from the value set, a
  /// Coding or CodeableConcept as itself, anything else is never a member;
  /// a check the options blocked, or one that failed for want of a code
  /// system or a service (an infrastructure error, CODESYSTEM_UNSUPPORTED,
  /// CODESYSTEM_UNSUPPORTED_VERSION, INTERNAL_ERROR, TOO_COSTLY,
  /// VALUESET_UNKNOWN), is undecided. Membership is the question asked
  /// (checkValueSetOnly): see FhirPathFunctions.funcMemberOf.
  ///
  /// A bare code, string or uri takes the value set's one code system:
  /// FHIR's memberOf (hl7.org/fhir/R4B/fhirpath.html, read 2026-12-25):
  /// "When invoked on a string, returns true if the string is equal to a
  /// code in the valueset, so long as the valueset only contains one
  /// codesystem. If the valueset in this case contains more than one
  /// codesystem, an error is thrown." [exp] places that error.
  Future<bool?> membership(
    FhirNode item,
    FhirNode vs, [
    ExpressionNode? exp,
  ]) async {
    final options = fpContext.terminologyServiceOptions.withCheckValueSetOnly();
    final IValidationOutcome vr;
    if (['code', 'string', 'uri'].contains(item.fhirType)) {
      final code = item.primitiveValue;
      if (code == null) return false;
      final systems = await valueSetSystems(vs);
      if (systems == null) return null;
      if (systems.length > 1) {
        throw PathEngineException(
          'memberOf on a ${item.fhirType} needs a value set with one code '
          'system; ${vs.getChildByName('url')?.primitiveValue} has '
          '${systems.length}: ${(systems.toList()..sort()).join(', ')}',
          location: exp?.start,
          expression: exp?.toString(),
        );
      }
      if (systems.isEmpty) return false;
      vr = await fpContext.worker.validateCodeForCodingValue(
        options,
        JsonNode({'system': systems.single, 'code': code}, 'Coding'),
        vs,
      );
    } else if (item.fhirType == 'Coding') {
      vr = await fpContext.worker.validateCodeForCodingValue(options, item, vs);
    } else if (item.fhirType == 'CodeableConcept') {
      vr = await fpContext.worker
          .validateCodeForCodeableConceptValue(options, item, vs);
    } else {
      return false;
    }
    final ec = vr is ValidationResult ? vr.errorClass : null;
    if (ec == TerminologyServiceErrorClass.blockedByOptions) return null;
    if (vr.isOk) return true;
    if (isUndecided(ec)) return null;
    return false;
  }

  /// The code systems a value set's codes come from, read where the
  /// membership check reads (ValueSetChecker.codeInValueSet): an expansion
  /// when there is one, its systems; else the compose's include systems,
  /// and those of the value sets its includes import. Null when an
  /// imported value set isn't available (or imports itself), so the count
  /// is unknown.
  Future<Set<String>?> valueSetSystems(
    FhirNode vs, [
    Set<String> visiting = const {},
  ]) async {
    final url = vs.getChildByName('url')?.primitiveValue;
    final seen = {...visiting, if (url != null) url};
    final compose = vs.getChildByName('compose');
    final systems = <String>{};
    final expansion = vs.getChildByName('expansion');
    if (compose != null && expansion == null) {
      for (final include in compose.getChildrenByName('include')) {
        final system = include.getChildByName('system')?.primitiveValue;
        if (system != null) systems.add(system);
        for (final import in include.getChildrenByName('valueSet')) {
          final importUrl = import.primitiveValue;
          if (importUrl == null || seen.contains(importUrl)) return null;
          final imported = await fpContext.worker.fetchValueSet(importUrl);
          if (imported == null) return null;
          final inner = await valueSetSystems(imported, seen);
          if (inner == null) return null;
          systems.addAll(inner);
        }
      }
      return systems;
    }
    void walk(List<FhirNode> contains) {
      for (final c in contains) {
        final system = c.getChildByName('system')?.primitiveValue;
        if (system != null) systems.add(system);
        walk(c.getChildrenByName('contains'));
      }
    }

    if (expansion != null) walk(expansion.getChildrenByName('contains'));
    return systems;
  }

  /// Whether a failed terminology check couldn't decide, rather than said
  /// no: HL7 Java's FHIRPathEngine.membership list.
  static bool isUndecided(TerminologyServiceErrorClass? ec) =>
      ec != null &&
      (ec.isInfrastructure() ||
          const {
            TerminologyServiceErrorClass.codeSystemUnsupported,
            TerminologyServiceErrorClass.codeSystemUnsupportedVersion,
            TerminologyServiceErrorClass.internalError,
            TerminologyServiceErrorClass.tooCostly,
            TerminologyServiceErrorClass.valueSetUnknown,
          }.contains(ec));

  String? _firstChildPrimitive(FhirNode node, String name) {
    final children = node.getChildrenByName(name);
    return children.isEmpty ? null : children.first.primitiveValue;
  }

  /// The `Quantity.value` of [node] as a Dart [num], read via the node
  /// contract (Quantity fields are 0..1).
  num? qtyValue(FhirNode node) {
    final children = node.getChildrenByName('value');
    return children.isEmpty ? null : nodeNum(children.first);
  }

  /// The `Quantity.unit` of [node] as a System Quantity has it: a FHIR
  /// Quantity with a UCUM time code reads as its calendar keyword
  /// ([fhirCalendarWord]).
  String? qtyUnit(FhirNode node) =>
      fhirCalendarWord(node) ?? _firstChildPrimitive(node, 'unit');

  /// The `Quantity.code` of [node] as a System Quantity has it: none for a
  /// FHIR Quantity read as year or month, which have no UCUM equal
  /// (FHIRPath 3.0.0, Time-valued Quantities table), as the literal
  /// `1 year` has none.
  String? qtyCode(FhirNode node) {
    final word = fhirCalendarWord(node);
    if (word == 'year' || word == 'month') return null;
    return _firstChildPrimitive(node, 'code');
  }

  /// The calendar keyword a FHIR Quantity's UCUM time code maps to, or
  /// null. FHIR fhirpath.html "Use of FHIR Quantity" (R4B 2.9.1.3 and R5
  /// 2.1.9.1.3, read 2026-12-24), verbatim: "As part of the mapping,
  /// time-valued UCUM units are mapped to the calendar duration units
  /// defined in FHIRPath, according to the following map: a year mo month d
  /// day h hour min minute s second e.g. the FHIR Quantity 1 'a' would be
  /// implicitly converted to the FHIRPath System.Quantity 1 'year'." The
  /// mapping applies only with a UCUM code (system
  /// http://unitsofmeasure.org and a code), and only to FHIR data: the
  /// literal `1 'a'` stays the UCUM year (FHIRPath 3.0.0: `1 year = 1 'a'`
  /// is empty).
  ///
  /// Telling FHIR data from a value the engine made needs the binding
  /// (FhirWorkerContext); with any other worker only a JSON content tree is
  /// known to be FHIR data, so nothing else maps.
  String? fhirCalendarWord(FhirNode node) {
    if (!isQuantityNode(node) || !isFhirData(node)) return null;
    if (_firstChildPrimitive(node, 'system') != 'http://unitsofmeasure.org') {
      return null;
    }
    return _fhirTimeCodeCalendarWord[_firstChildPrimitive(node, 'code')];
  }

  static const Map<String, String> _fhirTimeCodeCalendarWord = {
    'a': 'year',
    'mo': 'month',
    'd': 'day',
    'h': 'hour',
    'min': 'minute',
    's': 'second',
  };

  /// HL7 Java core 7.0.10 sameUnit (compareQuantities), on nodes: with a
  /// code on either side the codes decide, so a FHIR Quantity's display
  /// unit with no code ('mg') is not the UCUM 'mg'. FHIR R4B fhirpath.html
  /// 2.9.1.3: the mapping to a System.Quantity "can only be applied if the
  /// FHIR Quantity has a UCUM code". With no code on either side the units
  /// decide, singular and plural alike (tablets and tablets, 1 year and
  /// 1 years). [qtyEqual] applies the same rule to =.
  bool sameQuantityUnit(FhirNode left, FhirNode right) {
    final lc = qtyCode(left);
    final rc = qtyCode(right);
    if ((lc?.isNotEmpty ?? false) || (rc?.isNotEmpty ?? false)) {
      return lc != null && rc != null && lc == rc;
    }
    final lu = FhirPathArithmetic.calendarUnit(qtyUnit(left));
    final ru = FhirPathArithmetic.calendarUnit(qtyUnit(right));
    return lu == ru;
  }

  /// The `Quantity.system` of [node] as a System Quantity has it: none for
  /// a FHIR Quantity read as year or month ([qtyCode]).
  String? qtySystem(FhirNode node) {
    final word = fhirCalendarWord(node);
    if (word == 'year' || word == 'month') return null;
    return _firstChildPrimitive(node, 'system');
  }

  bool isBoolean(List<FhirNode> list, bool value) {
    return list.length == 1 &&
        list.first.fhirType == 'boolean' &&
        list.first.primitiveValue == (value ? 'true' : 'false');
  }

  FpEquality asBool(FhirNode item, [bool narrow = false]) {
    if (item.fhirType == 'boolean' && item.primitiveValue != null) {
      return item.primitiveValue == 'true'
          ? FpEquality.true_
          : FpEquality.false_;
    }

    if (!narrow) {
      if (integerTypeNames.contains(item.fhirType) &&
          item.primitiveValue != null) {
        return asBoolFromInt(item.primitiveValue!);
      } else if (item.fhirType == 'decimal' && item.primitiveValue != null) {
        return asBoolFromDec(item.primitiveValue!);
      } else if (item.fhirType == 'string') {
        final lowerValue = (item.primitiveValue ?? '').toLowerCase();
        if (['true', 't', 'yes', 'y', '1', '1.0'].contains(lowerValue)) {
          return FpEquality.true_;
        } else if (['false', 'f', 'no', 'n', '0', '0.0'].contains(lowerValue)) {
          return FpEquality.false_;
        }
      }
    }
    return FpEquality.null_;
  }

  FpEquality asBoolFromList(List<FhirNode> items, ExpressionNode expr) {
    if (items.isEmpty) return FpEquality.null_;

    if (items.length == 1) {
      // A boolean with no value (only extensions) is a single node whose
      // value does not convert: true, as before (Firely agrees).
      if (items.first.fhirType == 'boolean' &&
          items.first.primitiveValue != null) {
        return asBool(items.first, true);
      }
      return FpEquality.true_;
    }

    throw fpContext.makeException(
      expr,
      'FHIRPATH_UNABLE_BOOLEAN',
      items.map((e) => e.toString()).toList(),
    );
  }

  FpEquality asBoolFromInt(String value) {
    final parsedValue = int.tryParse(value);

    if (parsedValue == null) return FpEquality.null_;
    if (parsedValue == 0) return FpEquality.false_;
    if (parsedValue == 1) return FpEquality.true_;
    return FpEquality.null_;
  }

  FpEquality asBoolFromDec(String value) {
    try {
      final parsedValue = BigInt.parse(value);
      if (parsedValue == BigInt.zero) return FpEquality.false_;
      if (parsedValue == BigInt.one) return FpEquality.true_;
      return FpEquality.null_;
    } on FormatException catch (_) {
      return FpEquality.null_;
    }
  }

  bool canConvertToBoolean(FhirNode item) {
    if (item.fhirType == 'boolean') return true;

    if (item.isPrimitive) {
      final value = item.toString().toLowerCase();
      return [
        'true',
        't',
        'yes',
        'y',
        '1',
        '1.0',
        'false',
        'f',
        'no',
        'n',
        '0',
        '0.0',
      ].contains(value);
    }

    return false;
  }

  /// A collection as a Boolean, as HL7 Java convertToBoolean: one Boolean
  /// is its value; anything else is whether the collection has items.
  /// FHIRPath 3.0.0 Singleton Evaluation of Collections (saved text line
  /// 887, read 2026-12-23), verbatim: "IF the collection contains a single
  /// node AND the expected input type is Boolean THEN The collection
  /// evaluates to true"; the conversion table makes Integer, Decimal and
  /// String to Boolean "Explicit", so 0 and 'false' are not false here.
  bool convertToBoolean(List<FhirNode>? items) {
    if (items == null || items.isEmpty) return false;
    if (items.length == 1 &&
        items.first.fhirType == 'boolean' &&
        items.first.primitiveValue != null) {
      return items.first.primitiveValue == 'true';
    }
    return true;
  }

  /// Singleton evaluation to a Boolean, as HL7 Java asBool(List): empty is
  /// empty, one Boolean is its value, one other item is true ("The
  /// collection evaluates to true", Singleton Evaluation of Collections),
  /// several items an error. Integer 0 or the string 'false' convert only
  /// with toBoolean() (conversion table: "Explicit"); HL7 Java,
  /// fhirpath.js and Firely give `(0).not() = false` true (run 2026-12-23).
  FpEquality asBoolList(List<FhirNode> items, ExpressionNode expr) {
    if (items.isEmpty) {
      return FpEquality.null_;
    } else if (items.length == 1) {
      // A boolean with no value (only extensions) is a single node whose
      // value does not convert: true, as before (Firely agrees).
      if (items.first.fhirType == 'boolean' &&
          items.first.primitiveValue != null) {
        return asBool(items.first, true);
      }
      return FpEquality.true_;
    } else {
      throw fpContext.makeException(
        expr,
        'FHIRPATH_UNABLE_BOOLEAN',
        [convertListToString(items)],
      );
    }
  }

  FpEquality boolToTriState(bool b) {
    return b ? FpEquality.true_ : FpEquality.false_;
  }

  /// Deep equality where either side may be null (Java reference
  /// `Base.equalsDeepWithNull`).
  bool deepEqualWithNull(FhirNode? a, FhirNode? b) {
    if (a == null && b == null) {
      return true;
    }
    if (a == null || b == null) {
      return false;
    }
    return a.equalsDeep(b);
  }

  /// Deep equality with optional empty-tolerance and the metadata-based side
  /// driving the comparison (Java reference `Base.compareDeep`).
  bool deepEqual(FhirNode? a, FhirNode? b, [bool allowNull = false]) {
    if (allowNull) {
      final noLeft = a == null || a.isEmpty();
      final noRight = b == null || b.isEmpty();
      if (noLeft && noRight) {
        return true;
      }
    }
    if (a == null || b == null) {
      return false;
    }
    if (b.isMetadataBased && !a.isMetadataBased) {
      return b.equalsDeep(a);
    }
    return a.equalsDeep(b);
  }

  /// Pairwise deep equality of two lists (Java reference
  /// `Base.compareDeepLists`).
  bool deepEqualLists(
    List<FhirNode>? e1,
    List<FhirNode>? e2, [
    bool allowNull = false,
  ]) {
    final noLeft = e1 == null || e1.isEmpty;
    final noRight = e2 == null || e2.isEmpty;
    if (noLeft && noRight && allowNull) {
      return true;
    }
    if (noLeft || noRight) {
      return false;
    }
    if (e1.length != e2.length) {
      return false;
    }
    for (var i = 0; i < e1.length; i++) {
      if (!deepEqual(e1[i], e2[i], allowNull)) {
        return false;
      }
    }
    return true;
  }

  bool? doEquals(FhirNode left, FhirNode right) {
    if (isQuantityNode(left) && isQuantityNode(right)) {
      return qtyEqual(left, right);
    } else if (isQuantityNode(left) &&
        isNumericNode(right) &&
        nodeNum(right) != null) {
      return qtyEqual(
        left,
        fpContext.factory.quantity(
          value: nodeNum(right),
          system: 'http://unitsofmeasure.org',
          code: '1',
        ),
      );
    } else if (isDateTimeNode(left) && isDateTimeNode(right)) {
      return compareDateTimeNodes(left, right, TemporalComparator.equal);
    } else if (isTimeNode(left) && isTimeNode(right)) {
      // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 6.1, verbatim:
      // "For Date, DateTime and Time equality, the comparison is performed
      // by considering each precision in order". Compared as text,
      // `@T10:30:00 = @T10:30:00.0` was false and `@T10:00 = @T10:00:00`
      // false, not empty.
      return compareTimeNodes(left, right, TemporalComparator.equal);
    } else if (left.fhirType == 'decimal' || right.fhirType == 'decimal') {
      return decEqual(left.toString(), right.toString());
    } else if (left.isPrimitive && right.isPrimitive) {
      return left.primitiveValue == right.primitiveValue;
    } else if (!left.isPrimitive && !right.isPrimitive) {
      return _childrenMatch(left, right, equivalent: false);
    } else {
      return deepEqual(left, right);
    }
  }

  /// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-22), verbatim:
  /// "For complex types, equality requires all child elements to be equal,
  /// recursively" and "For complex types, equivalence requires all child
  /// elements to be equivalent, recursively." Child by child, by name and
  /// in order, as HL7 Java's doEquivalent walks children(). A nested
  /// primitive is compared with its own id and extensions, which are its
  /// child elements: for `=` HL7 Java, fhirpath.js and fhirpathpy agree
  /// (`family` with an extension is not `family` without one); for `~`
  /// fhirpath.js and fhirpathpy agree, HL7 Java and Firely ignore them
  /// (run 2026-12-22). For `=`, a nested primitive of another FHIR
  /// type is not equal (valueString 'x' = valueCode 'x' is false): the
  /// spec does not settle this; HL7 Java, fhirpath.js and fhirpathpy say
  /// false, Firely true (run 2026-12-22). Grey, 2026-12-22.
  bool _childrenMatch(
    FhirNode left,
    FhirNode right, {
    required bool equivalent,
  }) {
    // The same node is the same value (and a large resource compared
    // with itself need not be walked).
    if (identical(left, right)) return true;
    if (left.isPrimitive != right.isPrimitive) return false;
    if (left.isPrimitive) {
      // Numbers of different kinds compare by value ("implicitly
      // convertible to the same type"; an element model without a type
      // table reads 5 as integer and 5.0 as decimal).
      if (!equivalent &&
          left.fhirType != right.fhirType &&
          !(isNumericNode(left) && isNumericNode(right))) {
        return false;
      }
      final lv = left.primitiveValue;
      final rv = right.primitiveValue;
      // A primitive with no value (only an id or extensions, say a
      // data-absent-reason on a date) matches another with no value; its
      // extensions are compared below.
      if (lv == null || rv == null) {
        if (lv != rv) return false;
      } else {
        final same =
            equivalent ? doEquivalent(left, right) : doEquals(left, right);
        if (same != true) return false;
      }
    } else if ((left.isResource || right.isResource) &&
        left.fhirType != right.fhirType) {
      // = (Equals), verbatim: "they must be of the same type": a Patient is
      // not a Practitioner with the same fields (HL7 Java, fhirpath.js and
      // fhirpathpy; Firely says equal). Other complex types are not
      // checked: an element model without a type table (fhir_validation's
      // JsonNode) names them after the element, so two equal References
      // in managingOrganization and generalPractitioner would differ; and
      // only HL7 Java says a HumanName is not an Address with the same
      // text (fhirpath.js, fhirpathpy and Firely say equal; run
      // 2026-12-22).
      return false;
    }
    final names = {...left.listChildrenNames(), ...right.listChildrenNames()};
    if (names.isEmpty && !left.isPrimitive) {
      // A node that does not list its children: the model's own deep
      // equality.
      return equivalent
          ? deepEqualWithNull(left, right)
          : deepEqual(left, right);
    }
    for (final name in names) {
      final l = left.getChildrenByName(name);
      final r = right.getChildrenByName(name);
      if (l.isEmpty && r.isEmpty) continue;
      if (l.length != r.length) return false;
      for (var i = 0; i < l.length; i++) {
        if (!_childrenMatch(l[i], r[i], equivalent: equivalent)) return false;
      }
    }
    return true;
  }

  /// FHIRPath 3.0.0 = (Equals), Decimal, verbatim: "values must be equal,
  /// trailing zeroes after the decimal are ignored". Compared as values,
  /// without trailing zeros (so `-0.0 = 0`, where the text "-0.0" never
  /// matched "0"); exact and with no digits written out (1e999999999).
  /// Text that is not a number falls back to the text comparison.
  bool decEqual(String left, String right) {
    final l = JavaBigDecimal.tryParse(left)?.stripTrailingZeros();
    final r = JavaBigDecimal.tryParse(right)?.stripTrailingZeros();
    if (l != null && r != null) {
      return l.unscaled == r.unscaled && l.scale == r.scale;
    }
    return removeTrailingZeros(left) == removeTrailingZeros(right);
  }

  /// Strips insignificant FRACTIONAL trailing zeros (and a then-bare dot) so
  /// [decEqual] ignores them per FHIRPath §6.1.1: `1.10 = 1.1` and
  /// `10.0 = 10` are both true; an integer's zeros (`10`) are significant
  /// and kept.
  ///
  /// Deliberate deviation from the Java reference's `removeTrailingZeros`,
  /// which strips zeros from dot-less strings too (`'10'` -> `'1'`, making
  /// `10.0 = 10` false); an earlier port of it bailed out early instead,
  /// keeping `1.10` intact (making official testEquality14 false). The spec
  /// rule needs both to hold.
  String removeTrailingZeros(String s) {
    if (s.noString()) {
      return '';
    }
    if (!s.contains('.')) {
      return s;
    }
    var end = s.length;
    while (end > 0 && s[end - 1] == '0') {
      end--;
    }
    if (end > 0 && s[end - 1] == '.') {
      end--;
    }
    return s.substring(0, end);
  }

  bool? qtyEqual(FhirNode left, FhirNode right) {
    final lValue = qtyValue(left);
    final rValue = qtyValue(right);
    if (lValue == null && rValue == null) {
      return true;
    }
    if (lValue == null || rValue == null) {
      return null;
    }
    final calendar = calendarScaled(left, right);
    if (calendar != null) return doEquals(calendar[0], calendar[1]);
    final dl = qtyToCanonicalPair(left);
    final dr = qtyToCanonicalPair(right);

    if (dl != null && dr != null) {
      if (dl.unit == dr.unit) {
        // Exact, as Java's decEqual (BigDecimal.compareTo): a double loses
        // digits past 17
        // (1.0000000000000000001 'g' = 1 'g' was true).
        return dl.value.comparesTo(dr.value) == 0;
      } else {
        return false;
      }
    }
    final lCode = qtyCode(left);
    final rCode = qtyCode(right);
    final lUnit = qtyUnit(left);
    final rUnit = qtyUnit(right);
    if (lCode != null || rCode != null) {
      if (!(lCode != null && rCode != null) || lCode != rCode) {
        return null;
      }
    } else if (lUnit != null || rUnit != null) {
      // Verbatim Java qtyEqual/qtyEquivalent: `else if (left.hasUnit() ||
      // right.hasUnit())`. Two quantities with neither code nor unit fall
      // through to the values (HL7 Java, fhirpath.js, fhirpathpy and
      // Firely: `1 = 1` with no units is true; run 2026-12-23).
      // calendarUnit: "1 year is 1 years".
      if (!(lUnit != null && rUnit != null) ||
          _singularUnit(lUnit) != _singularUnit(rUnit)) {
        return null;
      }
    }
    // Same code, or same unit with no code: the values decide. This was
    // doEquals(left, right), which came straight back here and overflowed
    // the stack (`1 year = 12 months`, `2 'foo' = 2 'foo'`).
    if (lCode == null && _singularUnit(lUnit) != _singularUnit(rUnit)) {
      return null;
    }
    final lv = left.getChildByName('value');
    final rv = right.getChildByName('value');
    if (lv == null || rv == null) return null;
    return doEquals(lv, rv);
  }

  /// A plural calendar keyword made singular (`years` to `year`); any
  /// other unit, 'ms' and 's' included, as it is.
  static String? _singularUnit(String? unit) {
    if (unit == null || !unit.endsWith('s')) return unit;
    final singular = unit.substring(0, unit.length - 1);
    return _calendarMillis.containsKey(singular) ? singular : unit;
  }

  /// calendarScaled: two quantities written with calendar duration keywords
  /// (`1 year`, `12 months`, `30 days`), as two decimals in one unit, or
  /// null when either is not a calendar duration.
  ///
  /// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), Quantity
  /// Equality, verbatim: "When comparing time-valued quantities the quantity
  /// values must be converted to the least granular unit (without changing
  /// code system), then compare as described above with other quantities.",
  /// with "1 year = 12 months // true ; calendar unit conversion" and
  /// "(e.g. 1 year ~ 12 months and 1 month = 30 days, but 1 year ≠ 360
  /// days)". Its conversion table: 1 year is 12 months or 365 days, 1 month
  /// 30 days, 1 week 7 days, then 24 hours, 60 minutes, 60 seconds. Scaling
  /// both values to milliseconds (or months, for a year against a month)
  /// orders and equates them the same way converting to the coarser unit
  /// does, without a division. A UCUM-written 'a' or 'mo' is not a calendar
  /// keyword, so `1 year = 1 'a'` stays empty. fhirpath.js 6.0.0 gives the
  /// same answers (run 2026-12-18); HL7 Java and Firely give empty.
  List<FhirNode>? calendarScaled(FhirNode left, FhirNode right) {
    final lu = _calendarKeyword(left);
    final ru = _calendarKeyword(right);
    if (lu == null || ru == null) return null;
    final lv = JavaBigDecimal.tryParse(
      left.getChildByName('value')?.primitiveValue?.toString(),
    );
    final rv = JavaBigDecimal.tryParse(
      right.getChildByName('value')?.primitiveValue?.toString(),
    );
    // A value too large to write out is not expanded (Java
    // isNormalSizeDecimal): ten.pow(999999999) below would never finish.
    if (lv == null ||
        rv == null ||
        !FhirPathArithmetic.isNormalSizeDecimal(lv) ||
        !FhirPathArithmetic.isNormalSizeDecimal(rv)) {
      return null;
    }
    final yearAndMonth = {lu, ru}.containsAll(const ['year', 'month']);
    int size(String unit) =>
        yearAndMonth ? (unit == 'year' ? 12 : 1) : _calendarMillis[unit]!;
    String scaled(JavaBigDecimal v, String unit) =>
        v.multiply(JavaBigDecimal.fromInt(size(unit))).toPlainString();
    return [
      fpContext.factory
          .decimalFromString(scaled(lv, lu), disallowExtensions: false),
      fpContext.factory
          .decimalFromString(scaled(rv, ru), disallowExtensions: false),
    ];
  }

  /// calendarEquivalent: `~` for two quantities written with calendar
  /// duration keywords, or null when either is not one.
  ///
  /// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19), Quantity
  /// Equivalence, verbatim: "When the units are different the quantity
  /// values must be converted to the least granular unit before
  /// comparison." and "Once the units are the same, the values can be
  /// compared using decimal equivalence: values must be equal, comparison
  /// is done on values rounded to the precision of the least precise
  /// operand. Trailing zeroes after the decimal are ignored in determining
  /// precision", with "1 year ~ 11 months // true ; convert to least
  /// granular year (1 ~ 0.9166666), round to least precise and compare (1
  /// = 1)". The conversion is the Time-valued Quantities table (a year is
  /// 12 months, otherwise [_calendarMillis]). fhirpath.js 6.0.0 gives the
  /// same answers (run 2026-12-19); HL7 Java and Firely give false.
  bool? calendarEquivalent(FhirNode left, FhirNode right) {
    final lu = _calendarKeyword(left);
    final ru = _calendarKeyword(right);
    if (lu == null || ru == null) return null;
    final lv = JavaBigDecimal.tryParse(
      left.getChildByName('value')?.primitiveValue?.toString(),
    );
    final rv = JavaBigDecimal.tryParse(
      right.getChildByName('value')?.primitiveValue?.toString(),
    );
    // A value too large to write out is not expanded (Java
    // isNormalSizeDecimal): ten.pow(999999999) below would never finish.
    if (lv == null ||
        rv == null ||
        !FhirPathArithmetic.isNormalSizeDecimal(lv) ||
        !FhirPathArithmetic.isNormalSizeDecimal(rv)) {
      return null;
    }
    final yearAndMonth = {lu, ru}.containsAll(const ['year', 'month']);
    BigInt size(String unit) => BigInt.from(
          yearAndMonth ? (unit == 'year' ? 12 : 1) : _calendarMillis[unit]!,
        );
    final leftCoarse = size(lu) >= size(ru);
    final coarse = leftCoarse ? lv : rv;
    final fine = leftCoarse ? rv : lv;
    // Each value as a fraction numerator / denominator, the fine one in
    // the coarse unit.
    final ten = BigInt.from(10);
    (BigInt, BigInt) fraction(JavaBigDecimal v) => v.scale >= 0
        ? (v.unscaled, ten.pow(v.scale))
        : (v.unscaled * ten.pow(-v.scale), BigInt.one);
    final (an, ad) = fraction(coarse);
    final (fn, fd) = fraction(fine);
    final bn = fn * size(leftCoarse ? ru : lu);
    final bd = fd * size(leftCoarse ? lu : ru);
    final places = [_decimalPlaces(an, ad), _decimalPlaces(bn, bd)]
        .whereType<int>()
        .reduce((a, b) => a < b ? a : b);
    return _roundHalfUp(an, ad, places) == _roundHalfUp(bn, bd, places);
  }

  /// The decimal places of numerator / denominator with trailing zeros
  /// dropped, or null when its decimal expansion does not end.
  static int? _decimalPlaces(BigInt n, BigInt d) {
    if (n == BigInt.zero) return 0;
    final g = n.gcd(d);
    var den = d ~/ g;
    var twos = 0;
    var fives = 0;
    final two = BigInt.two;
    final five = BigInt.from(5);
    while (den % two == BigInt.zero) {
      den ~/= two;
      twos++;
    }
    while (den % five == BigInt.zero) {
      den ~/= five;
      fives++;
    }
    if (den != BigInt.one) return null;
    return twos > fives ? twos : fives;
  }

  /// numerator / denominator rounded half up to [places] decimal places,
  /// as an integer count of 10^-places.
  static BigInt _roundHalfUp(BigInt n, BigInt d, int places) {
    final negative = n.isNegative != d.isNegative && n != BigInt.zero;
    final scaled = n.abs() * BigInt.from(10).pow(places);
    final q = (scaled * BigInt.two + d.abs()) ~/ (d.abs() * BigInt.two);
    return negative ? -q : q;
  }

  /// The singular calendar keyword a quantity was written with, or null. A
  /// keyword from week down carries its UCUM code at parse time ('wk', 'd',
  /// 'h', 'min', 's', 'ms'); year and month carry none.
  String? _calendarKeyword(FhirNode q) {
    final unit = _singularUnit(qtyUnit(q));
    if (unit == null || !_calendarMillis.containsKey(unit)) return null;
    final code = qtyCode(q);
    if (code != null && _calendarUnitRank[code] != _calendarUnitRank[unit]) {
      return null;
    }
    final system = qtySystem(q);
    if (system != null && system != 'http://unitsofmeasure.org') return null;
    return unit;
  }

  static const Map<String, int> _calendarMillis = {
    'year': 365 * 86400000,
    'month': 30 * 86400000,
    'week': 7 * 86400000,
    'day': 86400000,
    'hour': 3600000,
    'minute': 60000,
    'second': 1000,
    'millisecond': 1,
  };

  /// A Quantity's value for the UCUM library, from its exact string as
  /// Java's BigDecimal.toPlainString() gives it: a double loses digits past
  /// 17 and writes 1e21 or 1e-7 in exponent form, which the conversion then
  /// refused. Only values of a normal size are converted (Java
  /// isNormalSizeDecimal); null otherwise.
  UcumDecimal? ucumValue(FhirNode q) {
    final text = _firstChildPrimitive(q, 'value');
    if (text == null || !FhirPathArithmetic.isNormalSizeDecimalText(text)) {
      return null;
    }
    final plain = JavaBigDecimal.tryParse(text)?.toPlainString();
    return plain == null ? null : UcumDecimal.fromString(plain);
  }

  /// [qtyToCanonicalPair] with the FHIRPath §6.1.2 equivalence extension:
  /// a system-less calendar-duration quantity (`1 year`, `1 month`, ... —
  /// which the parser deliberately leaves without a UCUM code) is mapped to
  /// its definite-duration UCUM equivalent so that `1 year ~ 1 'a'` is true.
  /// Used by equivalence ONLY — equality keeps them un-comparable.
  Pair? qtyToEquivalenceCanonicalPair(FhirNode q) {
    if (qtySystem(q) == null && qtyCode(q) == null) {
      const calendarToUcum = {
        'year': 'a', 'years': 'a', //
        'month': 'mo', 'months': 'mo',
        'week': 'wk', 'weeks': 'wk',
        'day': 'd', 'days': 'd',
        'hour': 'h', 'hours': 'h',
        'minute': 'min', 'minutes': 'min',
        'second': 's', 'seconds': 's',
        'millisecond': 'ms', 'milliseconds': 'ms',
      };
      final ucum = calendarToUcum[qtyUnit(q)];
      if (ucum != null) {
        final value = ucumValue(q);
        if (value == null) return null;
        try {
          final p = Pair(value: value, unit: ucum);
          return fpContext.worker.ucumService.getCanonicalForm(p);
        } on UcumException catch (_) {
          return null;
        }
      }
    }
    return qtyToCanonicalPair(q);
  }

  /// Canonicalises a UCUM quantity. A quantity whose system is not UCUM —
  /// notably the calendar-duration literals `1 year`/`1 month`, which the
  /// parser deliberately leaves without a system/code ("this is not the UCUM
  /// year", Java reference) — returns null, which is what makes
  /// `1 'mo' = 1 month` EMPTY (calendar and definite durations are not
  /// comparable) while `1 'wk' = 1 week` is true (week and below get UCUM
  /// codes at parse time). Verbatim Java `qtyToCanonicalPair`.
  Pair? qtyToCanonicalPair(FhirNode q) {
    if (qtySystem(q) != 'http://unitsofmeasure.org') {
      return null;
    }
    final value = ucumValue(q);
    if (value == null) return null;
    try {
      final p = Pair(
        value: value,
        unit: qtyCode(q) ?? '1',
      );
      return fpContext.worker.ucumService.getCanonicalForm(p);
    } on UcumException catch (_) {
      return null;
    }
  }

  /// HL7 Java core 7.0.10 compareQuantities, canonical branch: both
  /// quantities in UCUM canonical form, compared only when the canonical
  /// units match; otherwise null (empty). FHIRPath 3.0.0 (saved text, read
  /// 2026-12-21), Comparison, verbatim: "units of 'cm' and 'm' can be
  /// compared, but units of 'cm2' and 'cm' cannot" and "If this process
  /// returns empty (e.g. because the units are not valid, or not
  /// commensurable), then the result of the comparison is empty". A UCUM
  /// quantity with no code is read as unit '1', as Java does.
  int? compareCanonical(FhirNode left, FhirNode right) {
    final dl = qtyToCanonicalPair(left);
    final dr = qtyToCanonicalPair(right);
    if (dl == null || dr == null || dl.unit != dr.unit) return null;
    return dl.value.comparesTo(dr.value);
  }

  bool? doEquivalent(FhirNode left, FhirNode right) {
    if (isQuantityNode(left) && isQuantityNode(right)) {
      return qtyEquivalent(left, right);
    }
    if (isQuantityNode(left) && isNumericNode(right)) {
      return qtyEquivalent(
        left,
        fpContext.factory.quantity(
          value: nodeNum(right),
          system: 'http://unitsofmeasure.org',
          code: '1',
        ),
      );
    }
    if (left.fhirType == 'boolean' && right.fhirType == 'boolean') {
      return doEquals(left, right);
    }
    if (isNumericNode(left) && isNumericNode(right)) {
      return equivalentDecimalText(left.primitiveValue, right.primitiveValue);
    }
    if (isDateTimeNode(left) && isDateTimeNode(right)) {
      // Equivalence is never empty: an indeterminate datetime comparison is
      // "not equivalent" (Java compareDateTimeElements equivalence path maps
      // equalsUsingFhirPathRules == TRUE ? 0 : 1).
      return compareDateTimeNodes(left, right, TemporalComparator.equivalent) ??
          false;
    }
    if (isTimeNode(left) && isTimeNode(right)) {
      return compareTimeNodes(left, right, TemporalComparator.equivalent) ??
          false;
    }
    if (fpContext.FHIR_TYPES_STRING.contains(left.fhirType) &&
        fpContext.FHIR_TYPES_STRING.contains(right.fhirType)) {
      return equivalentString(
        convertToString(left),
        convertToString(right),
      );
    }
    if (left.isPrimitive && right.isPrimitive) {
      return equivalentString(
        left.toString(),
        right.toString(),
      );
    }
    if (!left.isPrimitive && !right.isPrimitive) {
      return _childrenMatch(left, right, equivalent: true);
    } else {
      return false;
    }
  }

  /// FHIRPath 3.0.0 ~ (Equivalent), Decimal, verbatim: "values must be
  /// equal, comparison is done on values rounded to the precision of the
  /// least precise operand. Trailing zeroes after the decimal are ignored
  /// in determining precision." Exact, on the written values (HL7 Java
  /// Utilities.equivalentNumber with roundToScale), so `-0.0 ~ 0`; a
  /// double made it "-0" against "0".
  bool equivalentDecimalText(String? left, String? right) {
    if ((left ?? '').isEmpty && (right ?? '').isEmpty) return true;
    var l = JavaBigDecimal.tryParse(left);
    var r = JavaBigDecimal.tryParse(right);
    if (l == null || r == null) return false;
    int precisionOf(JavaBigDecimal v) {
      if (v.scale <= 0) return v.scale;
      final stripped = v.stripTrailingZeros().scale;
      return stripped < 0 ? 0 : stripped;
    }

    final pl = precisionOf(l);
    final pr = precisionOf(r);
    final scale = pl < pr ? pl : pr;
    l = _roundToScale(l, scale);
    r = _roundToScale(r, scale);
    return l.compareTo(r) == 0;
  }

  /// HL7 Java Utilities.roundToScale: HALF_UP to a smaller scale, and zero
  /// at once when the leading digit is more than one place below it, so no
  /// digits of 1e-999999999 are written out.
  static JavaBigDecimal _roundToScale(JavaBigDecimal v, int scale) {
    if (scale >= v.scale) return v;
    final leadingDigit = v.precision - v.scale - 1;
    if (leadingDigit < -scale - 1) return JavaBigDecimal(BigInt.zero, scale);
    return v.setScaleHalfUp(scale);
  }

  bool equivalentString(String l, String r) {
    if (Utilities.noString(l) && Utilities.noString(r)) return true;
    if (Utilities.noString(l) || Utilities.noString(r)) return false;
    return l.toLowerCase() == r.toLowerCase();
  }

  bool? qtyEquivalent(FhirNode left, FhirNode right) {
    final lValue = qtyValue(left);
    final rValue = qtyValue(right);
    if (lValue == null && rValue == null) {
      return true;
    }
    if (lValue == null || rValue == null) {
      return null;
    }
    // Unlike equality (where FHIRPath §6.1.1 keeps calendar durations and
    // definite durations un-comparable, so `1 'mo' = 1 month` is empty),
    // equivalence treats them as the same: §6.1.2 "For time-valued
    // quantities, calendar durations and definite quantity durations are
    // considered equivalent" (spec example: 1 year ~ 1 'a' // true). The
    // Java reference omits this rule; the spec governs.
    final calendar = calendarEquivalent(left, right);
    if (calendar != null) return calendar;
    final dl = qtyToEquivalenceCanonicalPair(left);
    final dr = qtyToEquivalenceCanonicalPair(right);

    if (dl != null && dr != null) {
      if (dl.unit == dr.unit) {
        return doEquivalent(
          fpContext.factory
              .decimal(dl.value.asDouble, disallowExtensions: false),
          fpContext.factory
              .decimal(dr.value.asDouble, disallowExtensions: false),
        );
      } else {
        return false;
      }
    }
    final lCode = qtyCode(left);
    final rCode = qtyCode(right);
    final lUnit = qtyUnit(left);
    final rUnit = qtyUnit(right);
    if (lCode != null || rCode != null) {
      if (!(lCode != null && rCode != null) || lCode != rCode) {
        return null;
      }
    } else if (lUnit != null || rUnit != null) {
      // Verbatim Java qtyEqual/qtyEquivalent: `else if (left.hasUnit() ||
      // right.hasUnit())`. Two quantities with neither code nor unit fall
      // through to the values (HL7 Java, fhirpath.js, fhirpathpy and
      // Firely: `1 = 1` with no units is true; run 2026-12-23).
      // calendarUnit: "1 year is 1 years".
      if (!(lUnit != null && rUnit != null) ||
          _singularUnit(lUnit) != _singularUnit(rUnit)) {
        return null;
      }
    }
    return doEquivalent(
      left.getChildrenByName('value').first,
      right.getChildrenByName('value').first,
    );
  }

  bool doContains(List<FhirNode> list, FhirNode item) {
    for (final test in list) {
      final eq = doEquals(test, item);
      if (eq != null && eq) {
        return true;
      }
    }
    return false;
  }

  List<FhirNode> makeNull() => <FhirNode>[];

  FhirNode dateAdd(
    FhirNode d,
    FhirNode q,
    bool negate,
    ExpressionNode holder,
  ) {
    final base = SystemDateTime.parse(d.primitiveValue);
    if (base == null) {
      throw PathEngineException(
        'Error in date arithmetic: invalid date/time value ${d.primitiveValue}',
      );
    }

    final unit = qtyCode(q) ?? qtyUnit(q);
    final rank = _calendarUnitRank[unit];
    // N1 6.7 (hl7.org/fhirpath/N1, read 2026-12-14) says two things here.
    // Verbatim: "If a definite-quantity duration above seconds appears in a
    // date/time arithmetic calculation, the evaluation will end and signal
    // an error", which refuses 'd' and 'wk' too; and 6.7.1 allows a unit
    // "(or an equivalent unit)", where its table makes 1 day ~ 1 'd' and
    // 1 year ~ 1 'a' alike. HL7's official tests (fhir-test-cases
    // tests-fhir-r4.xml testPlusDate13-17) settle it the way HL7's Java
    // engine does: 'd' and 'wk' add, 'mo' and 'a' are errors.
    if (unit == 'a' || unit == 'mo') {
      throw PathEngineException(
        'Error in date arithmetic: attempt to add a definite quantity '
        'duration time unit $unit',
        location: holder.opStart,
        expression: holder.toString(),
      );
    }
    if (rank == null) {
      throw PathEngineException(
        'Error in date arithmetic: unrecognized time unit $unit',
      );
    }
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 6.7.1 + (addition),
    // verbatim: "For Date values, the quantity unit must be one of: years,
    // months, weeks, or days". HL7's Java engine adds hours to a Date (and
    // drops what is left over); this follows the specification.
    if (d.fhirType == 'date' && rank > _rankDay) {
      throw PathEngineException(
        'Error in date arithmetic: a Date takes years, months, weeks or '
        'days, not $unit',
        location: holder.opStart,
        expression: holder.toString(),
      );
    }
    final amount = qtyValue(q)!;
    // N1 6.7, year: "If the resulting year is out of range, an error is
    // thrown." An amount past 10,000 years in its unit is out of range from
    // any start; checked first, so the sums below cannot wrap a 64-bit int
    // (`@2025-01-01 + 213503982 days` came back 2024-12-31).
    if (amount.abs() > _maxAmount[rank]!) {
      throw PathEngineException(
        'Error in date arithmetic: the resulting year is out of range',
        location: holder.opStart,
        expression: holder.toString(),
      );
    }
    // N1 6.7.1, verbatim: "For precisions above seconds, the decimal portion
    // of the time-valued quantity is ignored". Read alone that keeps 1.5
    // seconds; HL7's official testPlusDate19 has `+ 0.1 's'` add nothing,
    // and HL7's Java engine drops the decimal for every unit. This follows
    // the test.
    final raw = amount.toInt();
    var value = negate ? -raw : raw;
    var unitRank = rank == _rankWeek ? _rankDay : rank;
    if (rank == _rankWeek) value *= 7;

    // N1 6.7.1, verbatim: "For partial date/time values where the
    // time-valued quantity is more precise than the partial date/time, the
    // operation is performed by converting the time-valued quantity to the
    // highest precision in the partial (removing any decimal value off) and
    // then adding to the date/time value." Its example: "@2016 + 365 days
    // ... returns 2017 because even though 2016 is a leap-year, the
    // time-valued quantity (365 days) is converted to 1 year". Conversion
    // factors are N1 5.5.7's: 1 year = 12 months or 365 days, 1 month = 30
    // days, 1 day = 24 hours. HL7's Java engine adds the days (2016); this
    // follows the specification.
    final precision = base.month == null
        ? _rankYear
        : base.day == null
            ? _rankMonth
            : base.hour == null
                ? _rankDay
                : base.minute == null
                    ? _rankHour
                    : base.second == null
                        ? _rankMinute
                        : base.millisecond == null && base.microsecond == null
                            ? _rankSecond
                            : _rankMillisecond;
    if (unitRank > precision) {
      if (unitRank == _rankMonth) {
        value ~/= 12;
      } else {
        final ms = value * _msPerUnit[unitRank]!;
        value = switch (precision) {
          _rankYear => ms ~/ (365 * _msPerUnit[_rankDay]!),
          _rankMonth => ms ~/ (30 * _msPerUnit[_rankDay]!),
          _ => ms ~/ _msPerUnit[precision]!,
        };
      }
      unitRank = precision;
    }

    // The amount is bounded above, so this stays inside DateTime's range.
    final result = base.plus(
      switch (unitRank) {
        _rankYear => TemporalDuration(years: value),
        _rankMonth => TemporalDuration(months: value),
        _rankDay => TemporalDuration(days: value),
        _rankHour => TemporalDuration(hours: value),
        _rankMinute => TemporalDuration(minutes: value),
        _rankSecond => TemporalDuration(seconds: value),
        _ => TemporalDuration(milliseconds: value),
      },
    );
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 6.7 year,
    // verbatim: "If the resulting year is out of range, an error is
    // thrown." A FHIR year is 0001 to 9999. With fhir_r4 0.15.3 this gave
    // a wrong year (`@9999-12-31 + 1 day` was 1000). HL7's official tests
    // testHackerNumberDateAdd and testHackerNumberDateAddSeconds expect
    // empty for such sums; this follows N1's sentence. HL7's Java engine
    // (validator_cli, core 7.0.2, TZ=UTC, run 2026-12-14) gives
    // 10000-01-01 for `@9999-12-31 + 1 day` and 267015011-02-14 for
    // `@2015-01-01 + 999999999999999999 years`, and wraps
    // `@2015-01-01T00:00:00Z + 999999999999999999 seconds` to
    // 1967-11-22T18:22:55Z.
    final year = result.year;
    if (year == null || year < 1 || year > 9999) {
      throw PathEngineException(
        'Error in date arithmetic: the resulting year $year is out of range',
        location: holder.opStart,
        expression: holder.toString(),
      );
    }

    // A System value, as Java's dateAdd makes (noExtensions).
    return fpContext.factory.dateTimeOfType(
      d.fhirType,
      result.toDateTimeString()!,
      disallowExtensions: true,
    );
  }

  Pair? qtyToPair(FhirNode q) {
    if (qtySystem(q) != 'http://unitsofmeasure.org') {
      return null;
    }
    final value = ucumValue(q);
    if (value == null) return null;
    try {
      return Pair(value: value, unit: qtyCode(q) ?? '1');
    } on UcumException catch (_) {
      return null;
    }
  }

  FhirNode pairToQty(Pair pair) {
    return fpContext.factory.quantity(
      value: pair.value.asDouble,
      system: 'http://unitsofmeasure.org',
      code: pair.unit.isEmpty ? null : pair.unit,
      disallowExtensions: true,
    );
  }
}

const int _rankYear = 0;
const int _rankMonth = 1;
const int _rankWeek = 2;
const int _rankDay = 3;
const int _rankHour = 4;
const int _rankMinute = 5;
const int _rankSecond = 6;
const int _rankMillisecond = 7;

/// FHIRPath N1 6.7's calendar duration units, and the UCUM codes HL7's
/// official tests accept for them ('wk', 'd', 'h', 'min', 's', 'ms'; see
/// dateAdd), coarsest first.
const Map<String, int> _calendarUnitRank = {
  'year': _rankYear,
  'years': _rankYear,
  'month': _rankMonth,
  'months': _rankMonth,
  'week': _rankWeek,
  'weeks': _rankWeek,
  'wk': _rankWeek,
  'day': _rankDay,
  'days': _rankDay,
  'd': _rankDay,
  'hour': _rankHour,
  'hours': _rankHour,
  'h': _rankHour,
  'minute': _rankMinute,
  'minutes': _rankMinute,
  'min': _rankMinute,
  'second': _rankSecond,
  'seconds': _rankSecond,
  's': _rankSecond,
  'millisecond': _rankMillisecond,
  'milliseconds': _rankMillisecond,
  'ms': _rankMillisecond,
};

/// Milliseconds in a day and the units below it.
const Map<int, int> _msPerUnit = {
  _rankDay: 86400000,
  _rankHour: 3600000,
  _rankMinute: 60000,
  _rankSecond: 1000,
  _rankMillisecond: 1,
};

/// The largest amount of each unit that can land inside years 1-9999 from
/// some start: a little over 10,000 years.
const Map<int, num> _maxAmount = {
  _rankYear: 10000,
  _rankMonth: 120000,
  _rankWeek: 530000,
  _rankDay: 3700000,
  _rankHour: 3700000 * 24,
  _rankMinute: 3700000 * 1440,
  _rankSecond: 3700000 * 86400,
  _rankMillisecond: 3700000 * 86400000,
};
