// ignore_for_file: public_member_api_docs

import 'dart:typed_data';

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/internal.dart';
import 'package:ucum/ucum.dart';

/// The arithmetic operators `+ - * / div mod &` as org.hl7.fhir.core
/// 7.0.10's FHIRPathEngine does them (opPlus, opMinus, opTimes,
/// opDivideBy, opDiv, opMod, opConcatenate, and the Quantity helpers they
/// call). Numbers are exact decimals with Java's scale (java.math.BigDecimal,
/// here [JavaBigDecimal]); `/` divides in UCUM's Decimal as Java does; every
/// result is a System value (Java's `.noExtensions()`); integers are 32-bit,
/// and a result outside that range is empty.
///
/// Read against the validator_cli jar that HL7's validator suite results
/// come from (its manifest lists org.hl7.fhir.core 7.0.10), source tag
/// 7.0.10.
class FhirPathArithmetic {
  FhirPathArithmetic(this.fpContext, this.utilities);

  final FhirPathContext fpContext;
  final FhirPathUtilities utilities;

  static const String ucum = 'http://unitsofmeasure.org';

  /// MAX_DECIMAL_SIZE: a number with this many digits, or this scale, is
  /// not calculated with.
  static const int maxDecimalSize = 1000;

  /// MAX_DATE_ARITHMETIC: 1E15, the most a date or time is moved by.
  static final JavaBigDecimal maxDateArithmetic =
      JavaBigDecimal(BigInt.from(10).pow(15), 0);

  IFhirValueFactory get _factory => fpContext.factory;

  // ---------------------------------------------------------------------
  // Types, as Java's Base.hasType reads them: the fhirType, any case, or
  // `FHIR.x` / `CDA.x`.

  static bool hasType(FhirNode node, List<String> names) {
    final t = node.fhirType;
    for (final n in names) {
      if (n.toLowerCase() == t.toLowerCase()) return true;
      final parts = n.split('.');
      if (parts.length == 2 &&
          (parts[0] == 'FHIR' || parts[0] == 'CDA') &&
          parts[1].toLowerCase() == t.toLowerCase()) {
        return true;
      }
    }
    return false;
  }

  /// isQuantityValue: a Quantity or one of its specialisations.
  static bool isQuantityValue(FhirNode b) =>
      quantityTypeNames.contains(b.fhirType);

  /// Quantity and the FHIR types that specialise it.
  static const Set<String> quantityTypeNames = {
    'Quantity',
    'Age',
    'Duration',
    'Distance',
    'Count',
    'SimpleQuantity',
    'MoneyQuantity',
  };

  /// Base.isDateTime(): a date, dateTime or instant.
  bool _isDateTime(FhirNode b) => utilities.isDateTimeNode(b);

  // ---------------------------------------------------------------------
  // Sizes.

  /// inIntRange: inside Java's 32-bit int.
  static bool inIntRange(BigInt v) =>
      v >= BigInt.from(-2147483648) && v <= BigInt.from(2147483647);

  /// isNormalSizeDecimal(BigDecimal).
  static bool isNormalSizeDecimal(JavaBigDecimal? value) =>
      value == null ||
      (value.precision < maxDecimalSize && value.scale.abs() < maxDecimalSize);

  /// isNormalSizeDecimal(String): too long, or not a number (which whatever
  /// handles it reports), as Java reads it.
  static bool isNormalSizeDecimalText(String? s) {
    if (s == null) return true;
    if (s.length > maxDecimalSize + 20) return false;
    final d = JavaBigDecimal.tryParse(s);
    if (d == null) return true;
    return isNormalSizeDecimal(d);
  }

  // ---------------------------------------------------------------------
  // Quantities.

  /// makeQuantity: a Quantity node's parts.
  ArithmeticQuantity? makeQuantity(FhirNode? base) {
    if (base == null || !isQuantityValue(base)) return null;
    // Unit, system and code as a System Quantity has them: a FHIR Quantity
    // with a UCUM time code reads as its calendar keyword
    // (FhirPathUtilities.fhirCalendarWord).
    return ArithmeticQuantity(
      value:
          JavaBigDecimal.tryParse(base.getChildByName('value')?.primitiveValue),
      unit: utilities.qtyUnit(base),
      system: utilities.qtySystem(base),
      code: utilities.qtyCode(base),
    );
  }

  /// isQuantityArithmetic: a Quantity on at least one side, and a Quantity
  /// or a number on each.
  static bool isQuantityArithmetic(FhirNode l, FhirNode r) =>
      (isQuantityValue(l) || isQuantityValue(r)) &&
      (isQuantityValue(l) || hasType(l, const ['integer', 'decimal'])) &&
      (isQuantityValue(r) || hasType(r, const ['integer', 'decimal']));

  /// asArithmeticQuantity: a Quantity, or a number as that many of UCUM
  /// '1'.
  ArithmeticQuantity? asArithmeticQuantity(FhirNode b) {
    if (isQuantityValue(b)) return makeQuantity(b);
    if (!isNormalSizeDecimalText(b.primitiveValue)) return null;
    final v = JavaBigDecimal.tryParse(b.primitiveValue);
    if (v == null) return null;
    return ArithmeticQuantity(value: v, system: ucum, code: '1');
  }

  /// isPlastic: no unit at all, or the unit '1'.
  static bool isPlastic(ArithmeticQuantity q) =>
      (!q.hasCode && !q.hasUnit) ||
      (q.code == '1' && (!q.hasSystem || q.system == ucum));

  /// hasNoDimension: a UCUM unit whose canonical form is dimensionless.
  bool hasNoDimension(ArithmeticQuantity q) {
    if (!q.hasCode || q.system != ucum) return false;
    try {
      final units = fpContext.worker.ucumService.getCanonicalUnits(q.code!);
      return units.isEmpty || units == '1';
    } on UcumException {
      return false;
    }
  }

  /// systemUnit: the UCUM code, or the unit it has.
  static String? systemUnit(ArithmeticQuantity q) {
    if (q.hasCode && (!q.hasSystem || q.system == ucum)) return q.code;
    return q.unit;
  }

  /// systemQuantity: a System.Quantity of [value] in [unitOf]'s unit;
  /// [unit] replaces the unit when given (a calendar keyword kept).
  FhirNode systemQuantity(
    JavaBigDecimal value,
    ArithmeticQuantity unitOf, {
    String? unit,
    bool plain = false,
  }) {
    return makeSystemQuantity(
      value: plain ? value.toPlainString() : value.toString(),
      unit: unit ?? systemUnit(unitOf),
      system: unitOf.system,
      code: unitOf.code,
    );
  }

  /// A System.Quantity node; a part that is null or empty is left out
  /// (Java's hasX reads an empty string as absent).
  FhirNode makeSystemQuantity({
    required String value,
    String? unit,
    String? system,
    String? code,
  }) {
    String? present(String? s) => s == null || s.isEmpty ? null : s;
    final q = _factory.quantity(
      unit: present(unit),
      system: present(system),
      code: present(code),
      disallowExtensions: true,
    );
    return _factory.quantityWithValueString(q, value);
  }

  /// A FHIRPath calendar duration keyword ([FhirPathArithmetic.isCalendarWord])
  /// as a System.Quantity built from [value] (its exact string kept), as the
  /// quantity literal `4 days` is: unit the keyword, and for week and less
  /// the equal UCUM code (FHIRPath 3.0.0, Time-valued Quantities table:
  /// "day/days | 'day' | = 1 'd'"); year and month have no UCUM equal
  /// ("year/years | 'year' | ~ 1 'a'"), so no system or code.
  FhirNode calendarQuantity(String value, String word) {
    final ucum = calendarWordUcum(word);
    return makeSystemQuantity(
      value: value,
      unit: word,
      system: ucum == null ? null : 'http://unitsofmeasure.org',
      code: ucum,
    );
  }

  /// True for a calendar duration keyword, singular or plural.
  static bool isCalendarWord(String word) => _calendarWords.contains(word);

  /// A calendar duration: FHIR data with a UCUM time code
  /// (FhirPathUtilities.fhirCalendarWord), or a value the engine made with
  /// a calendar keyword as its unit (the literal `1 year`). Other FHIR data
  /// is judged by its code, never by its free-text unit: {2, unit 'weeks',
  /// code 'wk'} stays the UCUM week.
  bool _isCalendar(FhirNode node) {
    if (!isQuantityValue(node)) return false;
    if (utilities.fhirCalendarWord(node) != null) return true;
    if (utilities.isFhirData(node)) return false;
    final unit = node.getChildByName('unit')?.primitiveValue;
    return unit != null && isCalendarWord(unit);
  }

  /// The UCUM code equal to a calendar keyword (week and less), or null
  /// (year, month, or not a keyword).
  static String? calendarWordUcum(String word) => switch (word) {
        'week' || 'weeks' => 'wk',
        'day' || 'days' => 'd',
        'hour' || 'hours' => 'h',
        'minute' || 'minutes' => 'min',
        'second' || 'seconds' => 's',
        'millisecond' || 'milliseconds' => 'ms',
        _ => null,
      };

  static const _calendarWords = [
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

  /// calendarKeyword: the calendar duration keyword the Quantity was
  /// written with, plural, or null.
  static String? calendarKeyword(ArithmeticQuantity q) {
    if (!q.hasUnit || !_calendarWords.contains(q.unit)) return null;
    final unit = q.unit!;
    final keyword = unit.endsWith('s') ? unit : '${unit}s';
    if (q.hasCode) {
      if (q.hasSystem && q.system != ucum) return null;
      final ucumCode = switch (keyword) {
        'weeks' => 'wk',
        'days' => 'd',
        'hours' => 'h',
        'minutes' => 'min',
        'seconds' => 's',
        'milliseconds' => 'ms',
        _ => null,
      };
      if (q.code != ucumCode) return null;
    }
    return keyword;
  }

  /// Sizes of the calendar duration keywords, in milliseconds: FHIRPath
  /// 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19), Time-valued
  /// Quantities: 1 year is 365 days (or 12 months), 1 month 30 days, 1
  /// week 7 days, then 24 hours, 60 minutes, 60 seconds, 1000
  /// milliseconds.
  static final Map<String, JavaBigDecimal> _calendarMillis = {
    'years': JavaBigDecimal.fromInt(365 * 86400000),
    'months': JavaBigDecimal.fromInt(30 * 86400000),
    'weeks': JavaBigDecimal.fromInt(7 * 86400000),
    'days': JavaBigDecimal.fromInt(86400000),
    'hours': JavaBigDecimal.fromInt(3600000),
    'minutes': JavaBigDecimal.fromInt(60000),
    'seconds': JavaBigDecimal.fromInt(1000),
    'milliseconds': JavaBigDecimal.fromInt(1),
  };

  /// [q] converted to [target], a UCUM code or a calendar duration
  /// keyword (toQuantity(unit)), or null when it can't be.
  ///
  /// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19),
  /// Time-valued Quantities, verbatim: "When explicitly converting between
  /// UCUM definite durations and calendar units of differing magnitudes
  /// (e.g. days and weeks), perform the conversion within the unit system
  /// of the source, then change the unit to the corresponding target
  /// unit", with "7 days.toQuantity('wk') // 7 days → 1 week → 1 'wk'",
  /// "182.5 days.toQuantity('a') // 182.5 days → 0.5 year → 0.5 'a'" and
  /// "182.5 'd'.toQuantity('a') // 0.4996577686516085 'a' ; UCUM conversion
  /// result"; and Quantity Equality: "1 year.toQuantity('a') = 1 'a' //
  /// true ; intentionally converting to UCUM units". Within the calendar
  /// system a year is 12 months, otherwise the table's days ("1
  /// year.toQuantity('month') + 12 months // 24 months"). A number is a
  /// quantity of UCUM '1'.
  FhirNode? convertQuantity(ArithmeticQuantity q, String target) {
    final value = q.value;
    // A value too large to write out is not converted (Java
    // isNormalSizeDecimal): 1e999999999 days in hours never finished.
    if (value == null || target.isEmpty || !isNormalSizeDecimal(value)) {
      return null;
    }
    final from = calendarKeyword(q);
    final to = _calendarWords.contains(target)
        ? (target.endsWith('s') ? target : '${target}s')
        : null;
    if (from != null) {
      final calendarTarget = to ?? _calendarFor(target);
      if (calendarTarget != null) {
        final converted = _calendarConvert(value, from, calendarTarget);
        return to != null
            ? _calendarQuantity(converted, target, to)
            : _ucumQuantity(converted, target);
      }
      // A UCUM time unit with no calendar unit beside it (say 'us'): a
      // keyword from week down is its UCUM unit by definition.
      final code = _ucumCodeFor(from);
      if (code == null) return null;
      final converted = _ucumConvert(value, code, target);
      return converted == null ? null : _ucumQuantity(converted, target);
    }
    final fromCode = _ucumCodeOf(q);
    if (fromCode == null) return null;
    if (to != null) {
      final converted = _ucumConvert(value, fromCode, _ucumMatching(to));
      return converted == null
          ? null
          : _calendarQuantity(converted, target, to);
    }
    final converted = _ucumConvert(value, fromCode, target);
    return converted == null ? null : _ucumQuantity(converted, target);
  }

  /// [value] in calendar unit [from] as calendar unit [to], both plural.
  static JavaBigDecimal _calendarConvert(
    JavaBigDecimal value,
    String from,
    String to,
  ) {
    if (from == to) return value;
    if ({from, to}.containsAll(const ['years', 'months'])) {
      return from == 'years'
          ? value.multiply(JavaBigDecimal.fromInt(12))
          : value.divide(JavaBigDecimal.fromInt(12));
    }
    return value.multiply(_calendarMillis[from]!).divide(_calendarMillis[to]!);
  }

  FhirNode _calendarQuantity(JavaBigDecimal v, String unit, String plural) {
    final code = _ucumCodeFor(plural);
    return makeSystemQuantity(
      value: tidyConversion(v).toString(),
      unit: unit,
      system: code == null ? null : ucum,
      code: code,
    );
  }

  FhirNode _ucumQuantity(JavaBigDecimal v, String code) => makeSystemQuantity(
        value: tidyConversion(v).toString(),
        unit: code,
        system: ucum,
        code: code,
      );

  /// The calendar unit (plural) a UCUM time code stands beside in the
  /// Time-valued Quantities table, or null.
  static String? _calendarFor(String code) => switch (code) {
        'a' => 'years',
        'mo' => 'months',
        'wk' => 'weeks',
        'd' => 'days',
        'h' => 'hours',
        'min' => 'minutes',
        's' => 'seconds',
        'ms' => 'milliseconds',
        _ => null,
      };

  /// The UCUM code beside a calendar unit (plural) in the table.
  static String _ucumMatching(String plural) => switch (plural) {
        'years' => 'a',
        'months' => 'mo',
        _ => _ucumCodeFor(plural)!,
      };

  /// The UCUM code of a calendar keyword from week down, or null.
  static String? _ucumCodeFor(String plural) => switch (plural) {
        'weeks' => 'wk',
        'days' => 'd',
        'hours' => 'h',
        'minutes' => 'min',
        'seconds' => 's',
        'milliseconds' => 'ms',
        _ => null,
      };

  /// The UCUM code [q] is in: its code, or '1' for a bare number.
  static String? _ucumCodeOf(ArithmeticQuantity q) {
    if (q.hasCode) return !q.hasSystem || q.system == ucum ? q.code : null;
    return q.hasUnit ? null : '1';
  }

  /// [value] in UCUM [from] as UCUM [to], or null when either is not a
  /// valid unit or they measure different things.
  JavaBigDecimal? _ucumConvert(JavaBigDecimal value, String from, String to) {
    // Only values of a normal size go to the UCUM library, which works on
    // plain digits (Java isNormalSizeDecimal).
    if (!isNormalSizeDecimal(value)) return null;
    try {
      final service = fpContext.worker.ucumService;
      final fu = service.getCanonicalUnits(from);
      final tu = service.getCanonicalUnits(to);
      if (fu != tu) return null;
      if (from == to) return value;
      return _fromUcum(service.convert(_ucumDecimal(value), from, to));
    } on UcumException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// The plural calendar keyword for a UCUM definite-duration [code], or
  /// null (FHIRPath 3.0.0 Time-valued Quantities table).
  static String? _calendarKeywordFor(String? code) => switch (code) {
        'wk' => 'weeks',
        'd' => 'days',
        'h' => 'hours',
        'min' => 'minutes',
        's' => 'seconds',
        'ms' => 'milliseconds',
        _ => null,
      };

  /// calendarYearOrMonth: "year" or "month" for a calendar year or month
  /// (no code), or null.
  static String? calendarYearOrMonth(ArithmeticQuantity q) {
    if (q.hasCode || !q.hasUnit) return null;
    if (q.unit == 'year' || q.unit == 'years') return 'year';
    if (q.unit == 'month' || q.unit == 'months') return 'month';
    return null;
  }

  /// A plural calendar keyword made singular; any other unit as it is.
  static String? calendarUnit(String? unit) {
    const plural = [
      'years',
      'months',
      'weeks',
      'days',
      'hours',
      'minutes',
      'seconds',
      'milliseconds',
    ];
    if (unit != null && plural.contains(unit)) {
      return unit.substring(0, unit.length - 1);
    }
    return unit;
  }

  /// sameUnit: with a code on either side the codes decide; otherwise the
  /// units, singular and plural alike.
  static bool sameUnit(ArithmeticQuantity left, ArithmeticQuantity right) {
    if (left.hasCode || right.hasCode) {
      return left.hasCode && right.hasCode && left.code == right.code;
    }
    final lu = calendarUnit(left.unit);
    final ru = calendarUnit(right.unit);
    return lu == null ? ru == null : lu == ru;
  }

  /// tidyConversion: trailing zeros a conversion adds are dropped.
  static JavaBigDecimal tidyConversion(JavaBigDecimal value) =>
      value.stripTrailingZeros().setScaleZero();

  UcumDecimal _ucumDecimal(JavaBigDecimal v) =>
      UcumDecimal.fromString(v.toPlainString());

  /// new BigDecimal(decimal.asDecimal()).
  static JavaBigDecimal? _fromUcum(UcumDecimal d) =>
      JavaBigDecimal.tryParse(d.asUcumDecimal());

  /// addQuantities: left + right, or left - right ([subtract]).
  FhirNode? addQuantities(
    ArithmeticQuantity left,
    ArithmeticQuantity right,
    bool subtract,
  ) {
    if (left.value == null ||
        right.value == null ||
        !isNormalSizeDecimal(left.value) ||
        !isNormalSizeDecimal(right.value)) {
      return null;
    }
    final rv = subtract ? right.value!.negate() : right.value!;
    var l = left;
    var r = right;
    if (isPlastic(l)) {
      l = ArithmeticQuantity(value: l.value, system: ucum, code: '1');
    }
    if (isPlastic(r)) {
      r = ArithmeticQuantity(value: r.value, system: ucum, code: '1');
    }
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19), Math,
    // + (addition), verbatim: "Performing addition with mixed type
    // parameters of either Integer, Long or Decimal and Quantity will
    // result in an Implicit conversion of the Numeric argument to a
    // Quantity (with the UCUM default unit '1'). This means that unless the
    // unit of the quantity was '1' too, the addition will return empty as
    // the units are not commensurate." and "2 + 2 'cm' // empty ({ })".
    // Not Java's (validator_cli 7.0.10 keeps the other unit); fhirpath.js
    // 6.0.0 gives empty (run 2026-12-19). The number is now 1 '1', and the
    // UCUM check below decides.
    if (sameUnit(l, r)) {
      // A calendar keyword on either side keeps it: "When the operands come
      // from different time-valued unit systems, the result is expressed
      // in calendar units." (FHIRPath 3.0.0, + (addition), read
      // 2026-12-19).
      final keyword = calendarKeyword(l) ?? calendarKeyword(r);
      return systemQuantity(l.value!.add(rv), l, unit: keyword);
    }
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-18), Math,
    // + (addition), verbatim: "Quantity addition with month or year units
    // requires explicit conversion, otherwise the result is empty." and
    // "1 year + 12 months // empty ( {} )". Units differ here, so a
    // calendar year or month on either side gives empty.
    if (calendarYearOrMonth(l) != null || calendarYearOrMonth(r) != null) {
      return null;
    }
    // The same note across unit systems: a calendar keyword beside UCUM
    // 'a' or 'mo' is year or month arithmetic too. HL7 Java (core 7.0.10),
    // Firely SDK 5.13.4 and fhirpath.js 6.0.0 give empty for 1 'a' + 1 day
    // (run 2026-12-19).
    bool ucumYearOrMonth(ArithmeticQuantity q) =>
        q.system == ucum && (q.code == 'a' || q.code == 'mo');
    if ((calendarKeyword(l) != null && ucumYearOrMonth(r)) ||
        (calendarKeyword(r) != null && ucumYearOrMonth(l))) {
      return null;
    }
    if (!l.hasCode || !r.hasCode || l.system != ucum || r.system != ucum) {
      return null;
    }
    try {
      final service = fpContext.worker.ucumService;
      // Java's ucum Converter throws for a unit with an offset from zero
      // ("Not handled yet (special unit with offset from 0 at
      // intersect)", org.fhir.ucum.Converter in validator_cli 7.0.10), so
      // `1 'Cel' + 1 'K'` is empty there. The ucum package canonicalises a
      // bare Cel or [degF] through K so temperatures can be compared; that
      // must not make them add.
      if (_hasOffset(service, l.code!) || _hasOffset(service, r.code!)) {
        return null;
      }
      final lu = service
          .getCanonicalForm(Pair(value: UcumDecimal.fromInt(1), unit: l.code!));
      final ru = service
          .getCanonicalForm(Pair(value: UcumDecimal.fromInt(1), unit: r.code!));
      if (lu.unit != ru.unit) return null; // different dimensions
      final c = lu.value.comparesTo(ru.value);
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19), Math,
      // + (addition), verbatim: "When the operands come from different
      // time-valued unit systems, the result is expressed in calendar
      // units." with "60 's' + 2 minutes // 180 seconds", "1 'wk' + 2 days
      // // 9 days", "2 minutes + 60 seconds // 180 seconds" and "1 week +
      // 14 days // 21 days"; "3 'd' + 1 'wk' // 10 'd'" stays UCUM.
      final calendar = calendarKeyword(l) != null || calendarKeyword(r) != null;
      FhirNode result(JavaBigDecimal value, ArithmeticQuantity unitOf) =>
          systemQuantity(
            value,
            unitOf,
            unit: calendar ? _calendarKeywordFor(unitOf.code) : null,
          );
      if (c == 0) {
        return result(l.value!.add(rv), isPlastic(l) ? r : l);
      }
      if (c < 0) {
        final converted =
            _fromUcum(service.convert(_ucumDecimal(rv), r.code!, l.code!));
        if (converted == null) return null;
        return result(l.value!.add(tidyConversion(converted)), l);
      } else {
        final converted = _fromUcum(
          service.convert(_ucumDecimal(l.value!), l.code!, r.code!),
        );
        if (converted == null) return null;
        return result(tidyConversion(converted).add(rv), r);
      }
    } on UcumException {
      return null; // a unit that isn't valid
    } on FormatException {
      return null;
    }
  }

  /// Whether [code] is a UCUM special unit whose scale has an offset from
  /// zero (Cel, [degF]).
  static bool _hasOffset(UcumService service, String code) {
    final unit = service.model.getUnit(code);
    if (unit is! DefinedUnit || !(unit.isSpecial ?? false)) return false;
    return service.handlers.get(code)?.hasOffset() ?? false;
  }

  /// Whether either quantity has a UCUM special or invalid unit (UCUM §21
  /// ■1: Cel, [degF], [pH], ...). FHIRPath 3.0.0 (hl7.org/fhirpath/STU3, Math,
  /// read 2026-12-17), verbatim: "UCUM does not support math operations
  /// with "special" units on non-ratio scales in UCUM (e.g. Fahrenheit
  /// (degF) or Celsius (Cel)) where a function is required to transform the
  /// value. Attempting to operate on quantities with invalid or "special"
  /// units will result in empty ({ })." That covers the same unit on both
  /// sides (37 'Cel' + 1 'Cel') and a plain number (2 'Cel' * 2). Not
  /// Java's: validator_cli 7.0.10 gives 38 'Cel' and 4 'Cel'.
  bool _anySpecial(ArithmeticQuantity a, ArithmeticQuantity b) =>
      _isSpecial(a) || _isSpecial(b);

  /// A sign is not maths: FHIRPath 3.0.0, Unary operators, "The -
  /// operator will negate the numeric value. If the value is a Quantity,
  /// the unit remains unchanged." The engine evaluates a sign as 0 - x or
  /// 0 + x ([ExpressionNodeKind.unary]), so -40 'Cel' is -40 'Cel', while
  /// a written 0 - 40 'Cel' is maths and empty.
  bool _refused(
    ArithmeticQuantity a,
    ArithmeticQuantity b,
    ExpressionNode expr,
  ) =>
      expr.kind != ExpressionNodeKind.unary && _anySpecial(a, b);

  /// A signed Quantity: FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read
  /// 2026-12-19), Unary operators, verbatim: "The - operator will negate
  /// the numeric value. If the value is a Quantity, the unit remains
  /// unchanged." The engine evaluates a sign as 0 - x, and 0 is a number,
  /// which addition would refuse beside a unit other than '1'.
  FhirNode? _signed(ArithmeticQuantity q, {required bool negate}) {
    final value = q.value;
    if (value == null) return null;
    return systemQuantity(
      negate ? value.negate() : value,
      q,
      unit: q.hasUnit ? q.unit : null,
    );
  }

  /// Special, or not a valid UCUM unit: the same sentence covers both
  /// ("invalid or "special" units will result in empty"), and Addition
  /// repeats it: "Attempting to operate on quantities with invalid units
  /// will result in empty ({ })." So 2 'foo' + 2 'foo' is empty.
  bool _isSpecial(ArithmeticQuantity q) {
    if (q.system != ucum || !q.hasCode) return false;
    final service = fpContext.worker.ucumService;
    if (service.validate(q.code) != null) return true; // invalid
    try {
      return service.isSpecialUnit(q.code!);
    } on UcumException {
      return true; // does not parse: invalid
    }
  }

  /// scaleQuantity: q x n or q / n, in q's own unit; null for a divisor of
  /// 0.
  FhirNode? scaleQuantity(
    ArithmeticQuantity q,
    JavaBigDecimal by,
    bool divide,
  ) {
    try {
      JavaBigDecimal? r;
      if (divide) {
        // Not Java's: see the numeric branch of [divideBy]. Java divides in
        // UCUM's Decimal (5 'mg' / 3 is 2 'mg'); here it is exact division
        // to 34 significant digits (DECIMAL128), per FHIRPath N1 4.1.4.
        if (by.signum == 0) return null;
        r = q.value!.divide(by);
      } else {
        r = _fromUcum(_ucumDecimal(q.value!).multiply(_ucumDecimal(by)));
      }
      if (r == null) return null;
      return systemQuantity(r, q, unit: calendarKeyword(q), plain: divide);
    } on UcumException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// qtyToPair: a UCUM Quantity as a UCUM pair.
  Pair? qtyToPair(ArithmeticQuantity q) {
    if (q.system != ucum || q.value == null) return null;
    try {
      return Pair(value: _ucumDecimal(q.value!), unit: q.code ?? '');
    } on UcumException {
      return null;
    }
  }

  /// pairToQty: a UCUM pair as a System.Quantity; no code is '1'.
  FhirNode pairToQty(Pair p) {
    final code = p.unit.isEmpty ? '1' : p.unit;
    final value = JavaBigDecimal.tryParse(p.value.toString());
    return makeSystemQuantity(
      value: value?.toString() ?? p.value.toString(),
      unit: code,
      system: ucum,
      code: code,
    );
  }

  // ---------------------------------------------------------------------
  // The operators. The checks before the arithmetic are Java's, in its
  // order.

  void _checkSingle(
    List<FhirNode> side,
    ExpressionNode expr,
    String op,
    bool left,
  ) {
    if (side.length > 1) {
      throw fpContext.makeExceptionPlural(
        side.length,
        expr,
        left ? 'FHIRPATH_LEFT_VALUE' : 'FHIRPATH_RIGHT_VALUE',
        [op],
      );
    }
  }

  Never _wrongType(ExpressionNode expr, String op, FhirNode n, bool left) =>
      throw fpContext.makeException(
        expr,
        left
            ? 'FHIRPATH_LEFT_VALUE_WRONG_TYPE'
            : 'FHIRPATH_RIGHT_VALUE_WRONG_TYPE',
        [op, n.fhirType],
      );

  Never _incompatible(ExpressionNode expr, String op, FhirNode l, FhirNode r) =>
      throw fpContext.makeException(
        expr,
        'FHIRPATH_OP_INCOMPATIBLE',
        [op, l.fhirType, r.fhirType],
      );

  /// The right-hand check opPlus and opMinus share: a non-primitive right
  /// side is only a Quantity added to a date, time or number or Quantity.
  void _checkPlusMinusRight(
    FhirNode l,
    FhirNode r,
    ExpressionNode expr,
    String op,
  ) {
    if (!r.isPrimitive &&
        !((_isDateTime(l) ||
                hasType(l, const ['date', 'dateTime', 'instant', 'time']) ||
                hasType(l, const ['integer', 'decimal']) ||
                isQuantityValue(l)) &&
            isQuantityValue(r))) {
      _wrongType(expr, op, r, false);
    }
  }

  FhirNode _systemInteger(BigInt v) => _factory.integer(v.toInt());

  /// A System.Decimal written as BigDecimal.toString writes it, or with no
  /// exponent when [plain]: a quotient, per FHIRPath N1 4.1.4
  /// (hl7.org/fhirpath/N1, read 2026-12-15), verbatim: "implementations
  /// should use fixed-precision decimal formats".
  FhirNode _systemDecimal(JavaBigDecimal v, {bool plain = false}) =>
      _factory.decimalFromString(plain ? v.toPlainString() : v.toString());

  JavaBigDecimal? _number(FhirNode n) =>
      JavaBigDecimal.tryParse(n.primitiveValue);

  /// opPlus.
  List<FhirNode> plus(
    List<FhirNode> left,
    List<FhirNode> right,
    ExpressionNode expr,
  ) {
    if (left.isEmpty || right.isEmpty) return [];
    _checkSingle(left, expr, '+', true);
    if (!left.first.isPrimitive && !isQuantityValue(left.first)) {
      _wrongType(expr, '+', left.first, true);
    }
    _checkSingle(right, expr, '+', false);
    final l = left.first;
    final r = right.first;
    _checkPlusMinusRight(l, r, expr, '+');

    final result = <FhirNode>[];
    if (isQuantityArithmetic(l, r)) {
      final lq = asArithmeticQuantity(l);
      final rq = asArithmeticQuantity(r);
      if (expr.kind == ExpressionNodeKind.unary && rq != null) {
        final q = _signed(rq, negate: false);
        if (q != null) result.add(q);
      } else if (lq != null && rq != null && !_refused(lq, rq, expr)) {
        final q = addQuantities(lq, rq, false);
        if (q != null) result.add(q);
      }
    } else if (hasType(l, fpContext.FHIR_TYPES_STRING) &&
        hasType(r, fpContext.FHIR_TYPES_STRING)) {
      // As org.hl7.fhir.core 7.0.10 opPlus: checkLength before the string
      // is made.
      fpContext.checkLength(
        expr,
        (l.primitiveValue?.length ?? 0) + (r.primitiveValue?.length ?? 0),
      );
      result.add(_factory.string('${l.primitiveValue}${r.primitiveValue}'));
    } else if (hasType(l, const ['integer']) && hasType(r, const ['integer'])) {
      final v =
          BigInt.parse(l.primitiveValue!) + BigInt.parse(r.primitiveValue!);
      if (inIntRange(v)) result.add(_systemInteger(v));
    } else if (hasType(l, const ['decimal', 'integer']) &&
        hasType(r, const ['decimal', 'integer'])) {
      if (isNormalSizeDecimalText(l.primitiveValue) &&
          isNormalSizeDecimalText(r.primitiveValue)) {
        final a = _number(l);
        final b = _number(r);
        if (a != null && b != null) result.add(_systemDecimal(a.add(b)));
      }
    } else if ((hasType(l, const ['date']) ||
            _isDateTime(l) ||
            hasType(l, const ['dateTime', 'instant'])) &&
        isQuantityValue(r)) {
      if (isNormalSizeDecimal(makeQuantity(r)?.value)) {
        result.add(utilities.dateAdd(l, r, false, expr));
      }
    } else if (hasType(l, const ['time']) && isQuantityValue(r)) {
      // Java opPlus/opMinus (core 7.0.10): only a value of normal size
      // (isNormalSizeDecimal); timeAdd's range check never finished on
      // 1e999999999.
      final q = makeQuantity(r)!;
      if (isNormalSizeDecimal(q.value)) {
        final t = timeAdd(l, q, false, expr);
        if (t != null) result.add(t);
      }
    } else {
      _incompatible(expr, '+', l, r);
    }
    return result;
  }

  /// opMinus.
  List<FhirNode> minus(
    List<FhirNode> left,
    List<FhirNode> right,
    ExpressionNode expr,
  ) {
    if (left.isEmpty || right.isEmpty) return [];
    _checkSingle(left, expr, '-', true);
    if (!left.first.isPrimitive && !isQuantityValue(left.first)) {
      _wrongType(expr, '-', left.first, true);
    }
    _checkSingle(right, expr, '-', false);
    final l = left.first;
    final r = right.first;
    _checkPlusMinusRight(l, r, expr, '-');

    final result = <FhirNode>[];
    if (isQuantityArithmetic(l, r)) {
      final lq = asArithmeticQuantity(l);
      final rq = asArithmeticQuantity(r);
      if (expr.kind == ExpressionNodeKind.unary && rq != null) {
        final q = _signed(rq, negate: true);
        if (q != null) result.add(q);
      } else if (lq != null && rq != null && !_refused(lq, rq, expr)) {
        final q = addQuantities(lq, rq, true);
        if (q != null) result.add(q);
      }
    } else if (hasType(l, const ['integer']) && hasType(r, const ['integer'])) {
      final v =
          BigInt.parse(l.primitiveValue!) - BigInt.parse(r.primitiveValue!);
      if (inIntRange(v)) result.add(_systemInteger(v));
    } else if (hasType(l, const ['decimal', 'integer']) &&
        hasType(r, const ['decimal', 'integer'])) {
      if (isNormalSizeDecimalText(l.primitiveValue) &&
          isNormalSizeDecimalText(r.primitiveValue)) {
        final a = _number(l);
        final b = _number(r);
        if (a != null && b != null) result.add(_systemDecimal(a.subtract(b)));
      }
    } else if ((hasType(l, const ['date']) ||
            _isDateTime(l) ||
            hasType(l, const ['dateTime', 'instant'])) &&
        isQuantityValue(r)) {
      if (isNormalSizeDecimal(makeQuantity(r)?.value)) {
        result.add(utilities.dateAdd(l, r, true, expr));
      }
    } else if (hasType(l, const ['time']) && isQuantityValue(r)) {
      // Java opPlus/opMinus (core 7.0.10): only a value of normal size
      // (isNormalSizeDecimal); timeAdd's range check never finished on
      // 1e999999999.
      final q = makeQuantity(r)!;
      if (isNormalSizeDecimal(q.value)) {
        final t = timeAdd(l, q, true, expr);
        if (t != null) result.add(t);
      }
    } else {
      _incompatible(expr, '-', l, r);
    }
    return result;
  }

  /// opTimes.
  List<FhirNode> times(
    List<FhirNode> left,
    List<FhirNode> right,
    ExpressionNode expr,
  ) {
    if (left.isEmpty || right.isEmpty) return [];
    _checkSingle(left, expr, '*', true);
    if (!left.first.isPrimitive && !isQuantityValue(left.first)) {
      _wrongType(expr, '*', left.first, true);
    }
    _checkSingle(right, expr, '*', false);
    if (!right.first.isPrimitive && !isQuantityValue(right.first)) {
      _wrongType(expr, '*', right.first, false);
    }
    final l = left.first;
    final r = right.first;

    final result = <FhirNode>[];
    if (hasType(l, const ['integer']) && hasType(r, const ['integer'])) {
      final v =
          BigInt.parse(l.primitiveValue!) * BigInt.parse(r.primitiveValue!);
      if (inIntRange(v)) result.add(_systemInteger(v));
    } else if (hasType(l, const ['decimal', 'integer']) &&
        hasType(r, const ['decimal', 'integer'])) {
      if (isNormalSizeDecimalText(l.primitiveValue) &&
          isNormalSizeDecimalText(r.primitiveValue)) {
        final a = _number(l);
        final b = _number(r);
        if (a != null && b != null) result.add(_systemDecimal(a.multiply(b)));
      }
    } else if (isQuantityArithmetic(l, r) &&
        asArithmeticQuantity(l) != null &&
        asArithmeticQuantity(r) != null) {
      final lq = asArithmeticQuantity(l)!;
      final rq = asArithmeticQuantity(r)!;
      if (!isNormalSizeDecimal(lq.value) ||
          !isNormalSizeDecimal(rq.value) ||
          _anySpecial(lq, rq)) {
        return result;
      }
      if (isPlastic(lq) || isPlastic(rq)) {
        // n * q: scaled, in q's unit
        final lp = isPlastic(lq);
        final q = scaleQuantity(lp ? rq : lq, (lp ? lq : rq).value!, false);
        if (q != null) result.add(q);
        return result;
      }
      // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3, saved text, read
      // 2026-12-25), * (multiplication), verbatim: "Multiplication
      // involving calendar units (apart from the UCUM default unit '1')
      // will return empty", with "12 day * 45 'm' // empty".
      if (_isCalendar(l) || _isCalendar(r)) return result;
      final pl = qtyToPair(lq);
      final pr = qtyToPair(rq);
      if (pl == null || pr == null) return result;
      try {
        final p = fpContext.worker.ucumService.multiply(pl, pr);
        result.add(pairToQty(p));
      } on UcumException catch (e) {
        // Java: new PathEngineException(e.getMessage(), ...)
        throw PathEngineException(
          e.message,
          location: expr.opStart,
          expression: expr.toString(),
        );
      }
    } else {
      _incompatible(expr, '*', l, r);
    }
    return result;
  }

  /// opDivideBy.
  List<FhirNode> divideBy(
    List<FhirNode> left,
    List<FhirNode> right,
    ExpressionNode expr,
  ) {
    if (left.isEmpty || right.isEmpty) return [];
    _checkSingle(left, expr, '/', true);
    if (!left.first.isPrimitive && !isQuantityValue(left.first)) {
      _wrongType(expr, '/', left.first, true);
    }
    _checkSingle(right, expr, '/', false);
    if (!right.first.isPrimitive && !isQuantityValue(right.first)) {
      _wrongType(expr, '/', right.first, false);
    }
    final l = left.first;
    final r = right.first;

    final result = <FhirNode>[];
    const numbers = ['integer', 'decimal', 'unsignedInt', 'positiveInt'];
    if (hasType(l, numbers) && hasType(r, numbers)) {
      if (!isNormalSizeDecimalText(l.primitiveValue) ||
          !isNormalSizeDecimalText(r.primitiveValue)) {
        return result;
      }
      // Not Java's here. Java divides in UCUM's Decimal, which keeps the
      // significant figures of the operands: 1 / 3 is 0.3 and 1.2 / 1.8 is
      // 0.67. FHIRPath N1 4.1.4 (hl7.org/fhirpath/N1, read 2026-12-15),
      // verbatim: "The Decimal type represents real values in the range
      // (-10^28+1)/10^8 to (10^28-1)/10^8 with a step size of 10-8 ...
      // Implementations ... must provide at least the range and precision
      // defined here. In addition, implementations should use
      // fixed-precision decimal formats". So the quotient is exact decimal
      // division rounded to 34 significant digits, half-even
      // (java.math.BigDecimal.divide with MathContext.DECIMAL128), which
      // covers that whole range to 10^-8: 1 / 3 is
      // 0.3333333333333333333333333333333333, 10 / 4 is 2.5.
      final a = _number(l);
      final b = _number(r);
      if (a != null && b != null && b.signum != 0) {
        result.add(_systemDecimal(a.divide(b), plain: true));
      }
    } else if (isQuantityArithmetic(l, r) &&
        asArithmeticQuantity(l) != null &&
        asArithmeticQuantity(r) != null) {
      final lq = asArithmeticQuantity(l)!;
      final rq = asArithmeticQuantity(r)!;
      if (!isNormalSizeDecimal(lq.value) ||
          !isNormalSizeDecimal(rq.value) ||
          _anySpecial(lq, rq)) {
        return result;
      }
      if (isPlastic(rq)) {
        // q / n: scaled, in q's unit
        final q = scaleQuantity(lq, rq.value!, true);
        if (q != null) result.add(q);
        return result;
      }
      // FHIRPath 3.0.0, / (division), verbatim: "Division involving
      // calendar units (apart from the UCUM default unit '1') will return
      // empty".
      if (_isCalendar(l) || _isCalendar(r)) return result;
      final pl = qtyToPair(lq);
      final pr = qtyToPair(rq);
      if (pl == null || pr == null) return result;
      try {
        final p = fpContext.worker.ucumService.divideBy(pl, pr);
        result.add(pairToQty(p));
      } on UcumException {
        // just return nothing
      } on FormatException {
        // just return nothing
      }
    } else {
      _incompatible(expr, '/', l, r);
    }
    return result;
  }

  /// opDiv: truncated division.
  List<FhirNode> div(
    List<FhirNode> left,
    List<FhirNode> right,
    ExpressionNode expr,
  ) {
    if (left.isEmpty || right.isEmpty) return [];
    _checkSingle(left, expr, 'div', true);
    if (!left.first.isPrimitive) _wrongType(expr, 'div', left.first, true);
    _checkSingle(right, expr, 'div', false);
    if (!right.first.isPrimitive) _wrongType(expr, 'div', right.first, false);
    final l = left.first;
    final r = right.first;

    final result = <FhirNode>[];
    if (hasType(l, const ['integer']) && hasType(r, const ['integer'])) {
      final divisor = int.parse(r.primitiveValue!);
      final dividend = int.parse(l.primitiveValue!);
      // -2147483648 div -1 does not fit an int: no result
      if (divisor != 0 && !(dividend == -2147483648 && divisor == -1)) {
        result.add(_factory.integer(dividend ~/ divisor));
      }
    } else if (hasType(l, const ['decimal', 'integer']) &&
        hasType(r, const ['decimal', 'integer'])) {
      if (!isNormalSizeDecimalText(l.primitiveValue) ||
          !isNormalSizeDecimalText(r.primitiveValue)) {
        return result;
      }
      final d1 = _number(l);
      final d2 = _number(r);
      if (d1 != null && d2 != null && d2.signum != 0) {
        // truncated toward zero; a quotient too big for an int: nothing
        final q = d1.divideToIntegralValue(d2).intValueExact();
        if (q != null) result.add(_factory.integer(q));
      }
    } else {
      _incompatible(expr, 'div', l, r);
    }
    return result;
  }

  /// opMod: the remainder of truncated division, with the dividend's sign.
  List<FhirNode> mod(
    List<FhirNode> left,
    List<FhirNode> right,
    ExpressionNode expr,
  ) {
    if (left.isEmpty || right.isEmpty) return [];
    _checkSingle(left, expr, 'mod', true);
    if (!left.first.isPrimitive) _wrongType(expr, 'mod', left.first, true);
    _checkSingle(right, expr, 'mod', false);
    if (!right.first.isPrimitive) _wrongType(expr, 'mod', right.first, false);
    final l = left.first;
    final r = right.first;

    final result = <FhirNode>[];
    if (hasType(l, const ['integer']) && hasType(r, const ['integer'])) {
      final modulus = int.parse(r.primitiveValue!);
      if (modulus != 0) {
        // Java's %: the sign of the dividend
        final dividend = int.parse(l.primitiveValue!);
        result.add(_factory.integer(dividend.remainder(modulus)));
      }
    } else if (hasType(l, const ['decimal', 'integer']) &&
        hasType(r, const ['decimal', 'integer'])) {
      if (!isNormalSizeDecimalText(l.primitiveValue) ||
          !isNormalSizeDecimalText(r.primitiveValue)) {
        return result;
      }
      final d1 = _number(l);
      final d2 = _number(r);
      if (d1 != null && d2 != null && d2.signum != 0) {
        result.add(_systemDecimal(d1.remainder(d2)));
      }
    } else {
      _incompatible(expr, 'mod', l, r);
    }
    return result;
  }

  /// opConcatenate: `&`, an empty side read as ''.
  List<FhirNode> concatenate(
    List<FhirNode> left,
    List<FhirNode> right,
    ExpressionNode expr,
  ) {
    _checkSingle(left, expr, '&', true);
    if (left.isNotEmpty && !hasType(left.first, fpContext.FHIR_TYPES_STRING)) {
      _wrongType(expr, '&', left.first, true);
    }
    _checkSingle(right, expr, '&', false);
    if (right.isNotEmpty &&
        !hasType(right.first, fpContext.FHIR_TYPES_STRING)) {
      _wrongType(expr, '&', right.first, false);
    }
    final l = left.isEmpty ? '' : (left.first.primitiveValue ?? '');
    final r = right.isEmpty ? '' : (right.first.primitiveValue ?? '');
    // As org.hl7.fhir.core 7.0.10 opConcatenate.
    fpContext.checkLength(expr, l.length + r.length);
    return [_factory.string('$l$r')];
  }

  // ---------------------------------------------------------------------
  // Time arithmetic: FHIRPathEngine.timeAdd and the TimeType.add it calls.

  /// timeAdd: a time moved by hours, minutes, seconds or milliseconds;
  /// empty when the amount is too big.
  FhirNode? timeAdd(
    FhirNode d,
    ArithmeticQuantity q,
    bool negate,
    ExpressionNode holder,
  ) {
    var time = d.primitiveValue ?? '';
    final amount = q.value ?? JavaBigDecimal(BigInt.zero, 0);
    if (amount.abs().compareTo(maxDateArithmetic) > 0) return null;
    final whole = amount.integerPart;
    final value = negate ? -whole : whole;
    final unit = q.hasCode ? q.code : q.unit;
    switch (unit) {
      case 'hours' || 'hour' || 'h':
        if (!inIntRange(value)) return null;
        time = _timeTypeAdd(time, _Field.hour, value.toInt());
      case 'minutes' || 'minute' || 'min':
        if (!inIntRange(value)) return null;
        time = _timeTypeAdd(time, _Field.minute, value.toInt());
      case 'seconds' || 'second' || 's':
        if (!inIntRange(value)) return null;
        time = _timeTypeAdd(time, _Field.second, value.toInt());
        // the fraction, in milliseconds, as Java's double arithmetic gives it
        final asDouble = double.parse(amount.toString());
        final decValue = (negate ? 0 - asDouble : asDouble) - value.toDouble();
        final ms = (decValue * 1000).truncate();
        if (ms != 0) time = _timeTypeAdd(time, _Field.millisecond, ms);
      case 'milliseconds' || 'millisecond' || 'ms':
        if (!inIntRange(value)) return null;
        time = _timeTypeAdd(time, _Field.millisecond, value.toInt());
      default:
        throw PathEngineException(
          'Error in date arithmetic: unrecognized time unit ${q.code}',
          location: holder.opStart,
          expression: holder.toString(),
        );
    }
    return _factory.time(time);
  }

  static final Float32List _f = Float32List(1);

  /// Java float arithmetic: the nearest float.
  static double _float(double v) {
    _f[0] = v;
    return _f[0];
  }

  /// Utilities.isInteger: an optional '-' and digits.
  static bool _isInteger(String s) => RegExp(r'^-?\d+$').hasMatch(s);

  /// TimeType.add(field, value) on the time text [s]: hour, minute and
  /// second (a float) read from their places, the field moved, carried
  /// into the next field up, the hour wrapped at 24, and written
  /// `HH:mm:ss`, or `HH:mm:ss.SSS` when the time has milliseconds or
  /// milliseconds were added.
  static String _timeTypeAdd(String s, _Field field, int value) {
    var hour = s.length < 2
        ? 0
        : (_isInteger(s.substring(0, 2)) ? int.parse(s.substring(0, 2)) : 0);
    var minute = s.length < 5
        ? 0
        : (_isInteger(s.substring(3, 5)) ? int.parse(s.substring(3, 5)) : 0);
    var second = 0.0;
    if (s.length >= 8) {
      final rest = s.substring(6);
      second = RegExp(r'^-?\d+(\.\d+)?$').hasMatch(rest)
          ? _float(double.parse(rest))
          : 0.0;
    }
    var milli = s.length > 9;
    switch (field) {
      case _Field.hour:
        hour += value;
      case _Field.minute:
        minute += value;
      case _Field.second:
        second = _float(second + _float(value.toDouble()));
      case _Field.millisecond:
        second = _float(second + _float(_float(value.toDouble()) / 1000.0));
        milli = true;
    }
    // Java's int and float division and remainder truncate toward zero.
    // Not Java's on a negative exact multiple: TimeType.add borrows one
    // more and adds 60 to a zero remainder, so `@T10:00 - 60 minutes` is
    // 08:60:00 and `@T00:00 - 24 hours` is 24:00:00. FHIRPath N1 4.1.6
    // (hl7.org/fhirpath/N1, read 2026-12-15), verbatim: "The Time type
    // represents time-of-day ... values in the range @T00:00:00.000 to
    // @T23:59:59.999". A zero remainder borrows nothing here.
    if (second >= 60) {
      minute += second.truncate() ~/ 60;
      second = _float(second.remainder(60));
    } else if (second < 0) {
      final rem = _float(second.remainder(60));
      if (rem == 0) {
        minute += second.truncate() ~/ 60;
        second = 0;
      } else {
        minute += second.truncate() ~/ 60 - 1;
        second = _float(60 + rem);
      }
    }
    if (minute >= 60) {
      hour += minute ~/ 60;
      minute = minute.remainder(60);
    } else if (minute < 0) {
      final rem = minute.remainder(60);
      if (rem == 0) {
        hour += minute ~/ 60;
        minute = 0;
      } else {
        hour += minute ~/ 60 - 1;
        minute = 60 + rem;
      }
    }
    if (hour >= 24) {
      hour = hour.remainder(24);
    } else if (hour < 0) {
      final rem = hour.remainder(24);
      hour = rem == 0 ? 0 : 24 + rem;
    }
    String two(int n) => n.toString().padLeft(2, '0');
    if (milli) {
      return '${two(hour)}:${two(minute)}:${_format063(second)}';
    }
    return '${two(hour)}:${two(minute)}:${two(second.truncate())}';
  }

  /// String.format("%06.3f", float): the float's shortest decimal digits,
  /// rounded half up to three places, padded to six characters.
  static String _format063(double value) {
    final digits = JavaBigDecimal.tryParse(_javaDoubleText(value))!;
    final rounded = _roundHalfUp(digits, 3);
    return rounded.toPlainString().padLeft(6, '0');
  }

  /// The shortest decimal text of a double (Dart's toString), without an
  /// exponent Dart writes for small values.
  static String _javaDoubleText(double v) {
    final t = v.toString();
    if (!t.contains('e')) return t;
    final d = JavaBigDecimal.tryParse(t)!;
    return d.toPlainString();
  }

  static JavaBigDecimal _roundHalfUp(JavaBigDecimal v, int places) {
    if (v.scale <= places) {
      return JavaBigDecimal(
        v.unscaled * BigInt.from(10).pow(places - v.scale),
        places,
      );
    }
    final drop = BigInt.from(10).pow(v.scale - places);
    var q = v.unscaled.abs() ~/ drop;
    final rem = v.unscaled.abs() % drop;
    if (rem * BigInt.two >= drop) q += BigInt.one;
    return JavaBigDecimal(v.unscaled.isNegative ? -q : q, places);
  }
}

enum _Field { hour, minute, second, millisecond }

/// The parts of a Quantity that the arithmetic reads (Java's Quantity
/// with hasValue/hasUnit/hasSystem/hasCode: an empty string is absent).
class ArithmeticQuantity {
  ArithmeticQuantity({this.value, this.unit, this.system, this.code});

  final JavaBigDecimal? value;
  final String? unit;
  final String? system;
  final String? code;

  bool get hasUnit => unit != null && unit!.isNotEmpty;
  bool get hasSystem => system != null && system!.isNotEmpty;
  bool get hasCode => code != null && code!.isNotEmpty;
}
