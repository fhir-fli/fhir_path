// ignore_for_file: public_member_api_docs

/// Model-independent FHIRPath temporal value types (`System.Date`,
/// `System.DateTime`, `System.Time`) and their comparison semantics.
///
/// FHIRPath's date/time comparison rules — partial-precision comparison that
/// yields "empty" (null) when two operands have differing precision, plus
/// timezone normalisation — are defined by the FHIRPath specification, not by
/// FHIR. They apply to date/time *literals* (`@2014-01-25`, `@T12:00`) that
/// carry no FHIR data at all, so the engine must own them without depending on
/// any FHIR model. This is the port of `FhirDateTimeBase`'s logic into the
/// model-independent engine layer (mirrors Firely's `P.DateTime` and
/// fhirpath.js's `FP_DateTime`). Behaviour is preserved exactly.
library;

import 'package:fhir_path/src/types/evaluation_clock.dart';

/// The comparison kinds used by the FHIRPath relational/equality operators.
enum TemporalComparator {
  equal,
  equivalent,
  greaterThan,
  greaterThanEqual,
  lessThan,
  lessThanEqual,
}

/// A plain carrier of calendar-unit amounts for date/time arithmetic.
///
/// Deliberately does NO cross-unit normalisation: [SystemDateTime.plus] hands
/// each part to Dart's [DateTime], whose constructor normalises overflow
/// exactly (the Java reference adds each unit via `Calendar.add` the same
/// way). The `ExtendedDuration`-style folding this replaces silently
/// corrupted amounts — `days ~/ 7` was folded into `weeks` (which the
/// arithmetic never read, making `@1973-12-25 + 7 days` a no-op) and
/// `weeks ~/ 4` into `months` (a month is not 4 weeks).
class TemporalDuration {
  TemporalDuration({
    this.years = 0,
    this.months = 0,
    this.weeks = 0,
    this.days = 0,
    this.hours = 0,
    this.minutes = 0,
    this.seconds = 0,
    this.milliseconds = 0,
    this.microseconds = 0,
  });

  final int years;
  final int months;
  final int weeks;
  final int days;
  final int hours;
  final int minutes;
  final int seconds;
  final int milliseconds;
  final int microseconds;
}

/// A model-independent FHIRPath `System.DateTime` / `System.Date` value.
class SystemDateTime {
  const SystemDateTime({
    required this.year,
    required this.isUtc,
    this.month,
    this.day,
    this.hour,
    this.minute,
    this.second,
    this.millisecond,
    this.microsecond,
    this.timeZoneOffset,
  });

  final int? year;
  final int? month;
  final int? day;
  final int? hour;
  final int? minute;
  final int? second;
  final int? millisecond;
  final String? microsecond;
  final num? timeZoneOffset;
  final bool isUtc;

  // The offset may follow a month or a date with no time: R5 and R6's
  // dateTime regex allows `2025-03-07+05:30` and `2025-03Z`
  // (profiles-types.json). It was read only after
  // a `T`, so arithmetic on such a value dropped it. On a date it shifts
  // no field when comparing ([_offsetSeconds]), but the value counts as
  // having a timezone ([hasTimezone]) and its moment starts at midnight
  // at that offset ([_lowEdgeUtcMs]).
  static final RegExp _exp = RegExp(
    r'(?<year>[0-9]{4})(-(?<month>0[1-9]|1[0-2])(-(?<day>0[1-9]|[1-2][0-9]|3[0-1])(T((?<hour>[01][0-9]|2[0-3])(:(?<minute>[0-5][0-9])(:(?<second>[0-5][0-9]|60)(\.(?<fraction>[0-9]+))?)?)?)?)?)?(?<timezone>Z|(\+|-)([0-1][0-9]|2[0-3])(:[0-5][0-9])?)?)?',
  );

  /// Parses a FHIR/FHIRPath date-time string into components (full precision,
  /// i.e. `FhirDateTime` semantics — extract whatever the string carries).
  static SystemDateTime? parse(String? input) {
    if (input == null) {
      return null;
    }
    final match = _exp.firstMatch(input);
    if (match == null) {
      return null;
    }
    final year = int.tryParse(match.namedGroup('year') ?? '');
    if (year == null) {
      return null;
    }
    final fraction = match.namedGroup('fraction');
    int? millisecond;
    String? microsecond;
    if (fraction != null) {
      millisecond = fraction.length >= 3
          ? int.tryParse(fraction.substring(0, 3))
          : int.tryParse(fraction.padRight(3, '0'));
      if (fraction.length > 3) {
        microsecond = fraction.substring(3, fraction.length);
      }
    }
    final tz = match.namedGroup('timezone');
    final tzOffset = _timeZoneOffset(tz);
    final isUtc =
        (tz?.contains('Z') ?? false) || ((tzOffset ?? 0) == 0 && tz != null);
    return SystemDateTime(
      year: year,
      month: int.tryParse(match.namedGroup('month') ?? ''),
      day: int.tryParse(match.namedGroup('day') ?? ''),
      hour: int.tryParse(match.namedGroup('hour') ?? ''),
      minute: int.tryParse(match.namedGroup('minute') ?? ''),
      second: int.tryParse(match.namedGroup('second') ?? ''),
      millisecond: millisecond,
      microsecond: microsecond,
      timeZoneOffset: tzOffset,
      isUtc: isUtc,
    );
  }

  static double? _timeZoneOffset(String? tz) {
    if (tz == null) {
      return null;
    }
    final positive = !tz.startsWith('-');
    final parts = tz.substring(1).split(':');
    if (parts.length != 2) {
      return null;
    }
    final hours = int.tryParse(parts[0]) ?? 0;
    final minutes = int.tryParse(parts[1]) ?? 0;
    final total = hours + minutes / 60.0;
    return positive ? total : -total;
  }

  /// Adds [o], preserving this value's precision. FHIRPath N1
  /// (hl7.org/fhirpath/N1, read 2026-12-13), 6.7 Date/Time Arithmetic,
  /// month, verbatim: "If the resulting date is not a valid date in the
  /// resulting year, the last day of the resulting calendar month is used."
  /// Years and months move the month and the day is clamped; smaller units
  /// roll over. On the value's own wall clock as UTC fields: a local
  /// DateTime moved values across the machine's daylight-saving change, and
  /// 2025-01-31 + 1 month was 2025-03-03. [microsecond] holds the fraction
  /// digits after the millisecond: its first three are microseconds, any
  /// more stay as they are (this padded them to six).
  SystemDateTime _plusOnWall(TemporalDuration o) {
    final extra = microsecond;
    final micros =
        extra == null ? 0 : int.parse(extra.padRight(3, '0').substring(0, 3));
    final belowMicro =
        extra != null && extra.length > 3 ? extra.substring(3) : '';
    final monthIndex =
        (year ?? 0) * 12 + (month ?? 1) - 1 + o.years * 12 + o.months;
    final y = (monthIndex / 12).floor();
    final m = monthIndex - y * 12 + 1;
    final lastDay = DateTime.utc(y, m + 1, 0).day;
    final baseDay = day ?? 1;
    // A week is exactly 7 days (Java reference dateAdd: Calendar.DAY_OF_MONTH,
    // value * 7).
    final dt = DateTime.utc(
      y,
      m,
      (baseDay > lastDay ? lastDay : baseDay) + o.days + o.weeks * 7,
      (hour ?? 0) + o.hours,
      (minute ?? 0) + o.minutes,
      (second ?? 0) + o.seconds,
      (millisecond ?? 0) + o.milliseconds,
      micros + o.microseconds,
    );
    return SystemDateTime(
      year: dt.year,
      month: month != null ? dt.month : null,
      day: day != null ? dt.day : null,
      hour: hour != null ? dt.hour : null,
      minute: minute != null ? dt.minute : null,
      second: second != null ? dt.second : null,
      millisecond: millisecond != null ? dt.millisecond : null,
      microsecond: extra != null
          ? _keepFractionLength(
              '${dt.microsecond.toString().padLeft(3, '0')}$belowMicro',
              extra.length,
            )
          : null,
      timeZoneOffset: timeZoneOffset,
      isUtc: isUtc,
    );
  }

  /// Adds [o] field by field on the value's own clock ([_plusOnWall]), as
  /// FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14) 6.7 says, verbatim:
  /// day "added to the day component", hour "added to the hour component,
  /// with each 24 hour block counting as a calendar day". A value with no
  /// offset is not on any machine's clock, so `@2025-03-08T12:00:00 + 24
  /// hours` is `2025-03-09T12:00:00` in every zone and
  /// `(@2025-03-07T10:00:00 + 0 days) = @2025-03-07T10:00:00` is true.
  /// HL7's Java engine (FHIRPathEngine.dateAdd: BaseDateTimeType.add, a
  /// GregorianCalendar; validator_cli, core 7.0.2) adds in the machine's
  /// zone and writes the machine's offset, even on a value with an offset:
  /// in New York it gives `2025-03-09T13:00:00-04:00` for the first, makes
  /// the second empty, gives `2025-03-09T19:00:00Z` for
  /// `@2025-03-08T20:00:00Z + 1 day` (20:00:00Z here), and in Apia
  /// `@2011-12-29 + 1 day` is 2011-12-31 there (2011-12-30 here).
  SystemDateTime plus(TemporalDuration o) => _plusOnWall(o);

  /// [digits] (a fraction's digits after the millisecond) cut back to
  /// [length], or to the last digit that is not zero if that is longer:
  /// .1234 + 1 ms is .1244 (it was written .124400).
  static String _keepFractionLength(String digits, int length) {
    final trimmed = digits.replaceFirst(RegExp(r'0+$'), '');
    final keep = trimmed.length > length ? trimmed.length : length;
    return digits.length > keep ? digits.substring(0, keep) : digits;
  }

  /// Serialises this value back to a canonical FHIR/FHIRPath date-time string,
  /// emitting only the components present (partial precision preserved). Port
  /// of `FhirDateTimeBase._buildString`; returns null when [year] is absent.
  String? toDateTimeString() {
    if (year == null) {
      return null;
    }
    final buffer = StringBuffer(year!.toString().padLeft(4, '0'));
    if (month != null) {
      buffer.write('-${month!.toString().padLeft(2, '0')}');
    }
    if (day != null) {
      buffer.write('-${day!.toString().padLeft(2, '0')}');
    }
    if (hour != null) {
      buffer.write('T${hour!.toString().padLeft(2, '0')}');
      if (minute != null) {
        buffer.write(':${minute!.toString().padLeft(2, '0')}');
        if (second != null) {
          buffer.write(':${second!.toString().padLeft(2, '0')}');
          if (millisecond != null || microsecond != null) {
            buffer
              ..write('.')
              ..write(millisecond?.toString().padLeft(3, '0') ?? '000');
            if (microsecond != null) {
              buffer.write(microsecond);
            }
          }
        }
      }
    }
    // The offset straight after the value, in whole minutes with its sign.
    // This wrote a `T` before an offset on a date (`2025-03-07TZ`, which no
    // FHIR version reads) and `:00` for every offset, so +05:30 + 1 hour
    // came back +05:00.
    if (isUtc) {
      final signedZero = timeZoneOffset != null && timeZoneOffset == 0;
      buffer.write(
        signedZero ? (timeZoneOffset!.isNegative ? '-00:00' : '+00:00') : 'Z',
      );
    } else if (timeZoneOffset != null) {
      final totalMinutes = (timeZoneOffset!.abs() * 60).round();
      buffer.write(
        '${timeZoneOffset!.isNegative ? '-' : '+'}'
        '${(totalMinutes ~/ 60).toString().padLeft(2, '0')}:'
        '${(totalMinutes % 60).toString().padLeft(2, '0')}',
      );
    }
    return buffer.toString();
  }

  int? _compareWithPrecision(SystemDateTime rhs) {
    final lhs = this;
    if (lhs.year != null || rhs.year != null) {
      if (lhs.year == null || rhs.year == null) {
        return null;
      }
      if (lhs.year != rhs.year) {
        return lhs.year!.compareTo(rhs.year!);
      }
    }
    if (lhs.month != null || rhs.month != null) {
      if (lhs.month == null || rhs.month == null) {
        return null;
      }
      if (lhs.month != rhs.month) {
        return lhs.month!.compareTo(rhs.month!);
      }
    }
    if (lhs.day != null || rhs.day != null) {
      if (lhs.day == null || rhs.day == null) {
        return null;
      }
      if (lhs.day != rhs.day) {
        return lhs.day!.compareTo(rhs.day!);
      }
    }
    if (lhs.hour != null || rhs.hour != null) {
      if (lhs.hour == null || rhs.hour == null) {
        return null;
      }
      if (lhs.hour != rhs.hour) {
        return lhs.hour!.compareTo(rhs.hour!);
      }
    }
    if (lhs.minute != null || rhs.minute != null) {
      if (lhs.minute == null || rhs.minute == null) {
        return null;
      }
      if (lhs.minute != rhs.minute) {
        return lhs.minute!.compareTo(rhs.minute!);
      }
    }
    if (lhs.second != null || rhs.second != null) {
      if (lhs.second == null || rhs.second == null) {
        return null;
      }
      if (lhs.second != rhs.second) {
        return lhs.second!.compareTo(rhs.second!);
      }
    }
    if (lhs.millisecond != null || rhs.millisecond != null) {
      // Seconds and their fraction are one decimal (N1 6.1, "decimal
      // equality semantics"): the digits compared padded to one length.
      // Joined and parsed as an int, more digits counted for more
      // (.1000000001 > .2) and 20 digits threw a FormatException.
      final a = lhs._fractionDigits;
      final b = rhs._fractionDigits;
      final length = a.length > b.length ? a.length : b.length;
      return a.padRight(length, '0').compareTo(b.padRight(length, '0'));
    }
    return 0;
  }

  static bool? _comparatorResult(TemporalComparator comparator, int? result) {
    if (result == null) {
      return null;
    }
    switch (comparator) {
      case TemporalComparator.equal:
      case TemporalComparator.equivalent:
        return result == 0;
      case TemporalComparator.greaterThan:
        return result > 0;
      case TemporalComparator.greaterThanEqual:
        return result >= 0;
      case TemporalComparator.lessThan:
        return result < 0;
      case TemporalComparator.lessThanEqual:
        return result <= 0;
    }
  }

  /// The seconds to take off this value's clock to reach UTC. A date-time
  /// with no offset is read at the common offset, the machine zone's
  /// offset at the evaluation's instant ([EvaluationClock.offsetSeconds]).
  /// FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14), 6.1, verbatim:
  /// "To support comparison of DateTime values, either both values have no
  /// timezone offset specified, or both values are converted to a common
  /// timezone offset. The timezone offset to use is an implementation
  /// decision. In the simplest case, it's the timezone offset of the local
  /// server." HL7's Java engine reads each such value in the machine's
  /// zone on its own date instead (FHIRPathEngine.compareDateTimeElements),
  /// an hour apart across a daylight-saving change, so three values could
  /// order in a circle. In seconds, since a historic zone's offset can
  /// have them (Amsterdam 1920: +1:19:32). A date alone is not moved.
  int get _offsetSeconds {
    if (hour == null || isUtc) return 0;
    if (timeZoneOffset != null) return (timeZoneOffset! * 3600).round();
    return EvaluationClock.offsetSeconds();
  }

  /// The fraction of a second as its digits, trailing zeros dropped: the
  /// millisecond's three, then any after them.
  String get _fractionDigits =>
      '${(millisecond ?? 0).toString().padLeft(3, '0')}${microsecond ?? ''}'
          .replaceFirst(RegExp(r'0+$'), '');

  /// Whether this value carries an explicit timezone (a numeric offset or
  /// `Z`).
  bool get hasTimezone => isUtc || timeZoneOffset != null;

  /// The instant of this value's low edge in UTC epoch milliseconds (the
  /// missing finer components default to their minimums, and the timezone
  /// offset is applied). Millisecond resolution, like the Java reference's
  /// `getValue().getTime()`.
  int get _lowEdgeUtcMs => _lowEdgeAt(_ownOffsetOrZero);

  /// The value's own offset in seconds; none is read as UTC. Used for `=`
  /// between a value with no offset and one with an offset
  /// ([_couldBeTheSameTime]), where the offset is taken as unknown: the
  /// wall clock is read as UTC and widened by 14 hours, so every real
  /// offset is inside. Read at the machine's offset east of +09:00
  /// (Sydney, Auckland, Kiritimati), the window missed and HL7's
  /// testEquality23 (`@2012-04-15T15:00:00Z = @2012-04-15T10:00:00`,
  /// expected empty) gave false, as HL7's Java engine does there. A date
  /// with an offset (R5, R6, which HL7's Java parser does not read)
  /// starts at midnight at its own offset.
  int get _ownOffsetOrZero =>
      isUtc || timeZoneOffset == null ? 0 : (timeZoneOffset! * 3600).round();

  /// The low edge with this value's wall clock read at [offsetSeconds].
  int _lowEdgeAt(int offsetSeconds) {
    final naive = DateTime.utc(
      year ?? 0,
      month ?? 1,
      day ?? 1,
      hour ?? 0,
      minute ?? 0,
      second ?? 0,
      millisecond ?? 0,
    );
    return naive.millisecondsSinceEpoch -
        offsetSeconds * Duration.millisecondsPerSecond;
  }

  /// The instant one precision-unit past this value, in UTC epoch
  /// milliseconds — the exclusive upper bound of the interval the partial
  /// value denotes. Port of the Java reference `BaseDateTimeType.getHighEdge`
  /// (a millisecond-precision value adds nothing).
  int get _highEdgeUtcMs => _highEdgeAt(_ownOffsetOrZero);

  /// The high edge with this value's wall clock read at [offsetSeconds]:
  /// a day, month or year is added on that offset's wall clock.
  int _highEdgeAt(int offsetSeconds) {
    final low = _lowEdgeAt(offsetSeconds);
    if (millisecond != null || microsecond != null) return low;
    if (second != null) return low + Duration.millisecondsPerSecond;
    if (minute != null) return low + Duration.millisecondsPerMinute;
    if (hour != null) return low + Duration.millisecondsPerHour;
    final offsetMs = offsetSeconds * Duration.millisecondsPerSecond;
    final wall = DateTime.fromMillisecondsSinceEpoch(
      low + offsetMs,
      isUtc: true,
    );
    // One day, month or year on: a month or year keeps the day, or ends on
    // the month's last day when it lacks the day.
    final months = day != null ? 0 : (month != null ? 1 : 12);
    final monthIndex = wall.year * 12 + wall.month - 1 + months;
    final y = (monthIndex / 12).floor();
    final m = monthIndex - y * 12 + 1;
    final lastDay = DateTime.utc(y, m + 1, 0).day;
    final d = (wall.day > lastDay ? lastDay : wall.day) + (day != null ? 1 : 0);
    return DateTime.utc(y, m, d).millisecondsSinceEpoch - offsetMs;
  }

  /// Whether the two (partial) values could denote the same instant: each is
  /// widened to its [_lowEdgeUtcMs, _highEdgeUtcMs] interval, a timezone-less
  /// operand is further widened by ±14 hours (the widest real offset), and
  /// the intervals are tested for overlap. Port of the Java reference
  /// `BaseDateTimeType.couldBeTheSameTime`.
  static bool _couldBeTheSameTime(SystemDateTime a, SystemDateTime b) {
    const fourteenHoursMs = 14 * Duration.millisecondsPerHour;
    var lowLeft = a._lowEdgeUtcMs;
    var highLeft = a._highEdgeUtcMs;
    if (!a.hasTimezone) {
      lowLeft -= fourteenHoursMs;
      highLeft += fourteenHoursMs;
    }
    var lowRight = b._lowEdgeUtcMs;
    var highRight = b._highEdgeUtcMs;
    if (!b.hasTimezone) {
      lowRight -= fourteenHoursMs;
      highRight += fourteenHoursMs;
    }
    if (highRight < lowLeft) {
      return false;
    }
    if (highLeft < lowRight) {
      return false;
    }
    return true;
  }

  /// [value] with a leap second (`:60`) written as the first second of
  /// the next minute ([_rollLeapSecond]); any other value unchanged. For
  /// the boundary functions and toDate(), so a value stays inside its own
  /// boundaries; HL7's Java engine rolls there too
  /// (`@2016-12-31T23:59:60Z.lowBoundary(8)` is 2017-01-01).
  ///
  /// Null when the next minute is in year 10000 (a leap second at the
  /// end of 9999), past the DateTime range (N1, read 2026-12-14,
  /// verbatim: "in the range @0001-01-01T00:00:00.000 to
  /// @9999-12-31T23:59:59.999"). Left as written there, the value comes
  /// out after its own high boundary, since comparisons roll it; the
  /// rolled string, cut by position, gives lowBoundary(4) 1000. HL7's
  /// Java engine gives 1000 at precision 4 and throws at 6, 8, 10, 14 and
  /// 17.
  static String? rollLeapSecondString(String? value) {
    final parsed = parse(value);
    if (parsed == null || parsed.second != 60) return value;
    final rolled = _rollLeapSecond(parsed)!;
    return (rolled.year ?? 0) > 9999 ? null : rolled.toDateTimeString();
  }

  /// A leap second (`:60`) read as the first second of the next minute,
  /// before anything else, so every comparison sees the same moment.
  /// FHIRPath N1 has no rule for it; HL7's Java engine reads it this way
  /// (`@2025-12-31T23:59:60Z = @2026-01-01T00:00:00Z` is true there). Left
  /// as written for a pair at one offset and rolled over when moved, the
  /// answer depended on the zone, and `=` stopped being transitive. So it
  /// is rolled even at the end of 9999, into year 10000: a value moved to
  /// the common offset is rolled anyway, and leaving the rest as written
  /// made answers depend on the zone.
  static SystemDateTime? _rollLeapSecond(SystemDateTime? v) =>
      v == null || v.second != 60 ? v : v._plusOnWall(TemporalDuration());

  /// Compares two date-time strings under FHIRPath semantics: normalises each
  /// to a common frame via its timezone offset, then compares with precision.
  /// Returns null when the result is indeterminate (differing precision, or
  /// an equality where only one operand has a timezone and the instants could
  /// coincide).
  static bool? compareStrings(
    String? lhsStr,
    String? rhsStr,
    TemporalComparator comparator,
  ) {
    final lhsParsed = _rollLeapSecond(parse(lhsStr));
    if (lhsParsed == null) {
      return null;
    }
    final rhsParsed = _rollLeapSecond(parse(rhsStr));
    if (rhsParsed == null) {
      return false;
    }
    // FHIRPath N1 (hl7.org/fhirpath/N1, read 2026-12-14) 6.1, verbatim:
    // "To support comparison of DateTime values, either both values have
    // no timezone offset specified, or both values are converted to a
    // common timezone offset." Two values with no offset are both at the
    // common offset, so they compare as written, as `+` adds them
    // ([plus]): in New York `(@2025-03-09T02:30:00 + 1 hour) =
    // @2025-03-09T02:30:00` is false. HL7's Java engine reads each through
    // the machine's zone on its own date, so there 02:00 on 2025-03-09 `=`
    // 03:00, and in Apia 2011-12-30 `=` 2011-12-31.
    if (!lhsParsed.hasTimezone && !rhsParsed.hasTimezone) {
      return _comparatorResult(
        comparator,
        lhsParsed._compareWithPrecision(rhsParsed),
      );
    }

    // Equality/equivalence of two datetimes where exactly one carries a
    // timezone is decided by instant-overlap (Java reference
    // BaseDateTimeType.equalsUsingFhirPathRules; HL7's testEquality23,
    // `@2012-04-15T15:00:00Z = @2012-04-15T10:00:00`, is empty):
    // definitely-different instants -> false, potentially-coincident ->
    // empty. The ordering operators do not apply this rule.
    if ((comparator == TemporalComparator.equal ||
            comparator == TemporalComparator.equivalent) &&
        lhsParsed.hasTimezone != rhsParsed.hasTimezone) {
      return _couldBeTheSameTime(lhsParsed, rhsParsed) ? null : false;
    }

    // Two values with a time at the same offset compare as written. Not a
    // date: a date is read at the common offset (below), and taking its
    // own offset as the frame made values order in a circle.
    final lhsOffset = lhsParsed.hasTimezone ? lhsParsed._ownOffsetOrZero : null;
    final rhsOffset = rhsParsed.hasTimezone ? rhsParsed._ownOffsetOrZero : null;
    if (lhsOffset == rhsOffset &&
        lhsParsed.hour != null &&
        rhsParsed.hour != null) {
      return _comparatorResult(
        comparator,
        lhsParsed._compareWithPrecision(rhsParsed),
      );
    }

    // Otherwise each value with a time is moved to the common offset,
    // where a value with no offset already is. A date is not moved, even
    // one that carries an offset (R5 and R6 allow `2025-03-07+05:30`):
    // taking a date's offset as the frame instead made three values order
    // in a circle (`2025-03-08+14:00` < 11:00Z < `2025-03-08-12:00`, and
    // the two dates equal). The offset in whole seconds: hours and `% 1`
    // took -03:30 back by 4:30, since Dart's % is never negative.
    final common = EvaluationClock.offsetSeconds();
    int shiftOf(SystemDateTime v) =>
        v.hour == null || !v.hasTimezone ? 0 : common - v._offsetSeconds;
    // A move the value's precision cannot hold (an hour moved by 5:30, a
    // minute by a historic offset's seconds) would drop the remainder:
    // `@2012-04-15T10Z < @2012-04-15T10:45Z` was true in Kolkata and empty
    // in UTC. Such a pair is compared as the spans of time the two values
    // cover: one wholly before the other is ordered, the same span is
    // equal (N1 6.2 compares the same precision and values as equal), and
    // spans that overlap otherwise are empty, as values of different
    // precision are. A date's span is its day at the common offset, as the
    // field comparison reads it; read at the date's own offset, values
    // ordered in a circle. Where no move loses precision, this gives the
    // same answers as the field comparison.
    bool loses(SystemDateTime v, int shift) =>
        v.hour != null &&
        ((v.minute == null && shift % Duration.secondsPerHour != 0) ||
            (v.second == null && shift % Duration.secondsPerMinute != 0));
    final lhsShift = shiftOf(lhsParsed);
    final rhsShift = shiftOf(rhsParsed);
    if (loses(lhsParsed, lhsShift) || loses(rhsParsed, rhsShift)) {
      (int, int) span(SystemDateTime v) {
        final at =
            v.hour != null && v.hasTimezone ? v._ownOffsetOrZero : common;
        final low = v._lowEdgeAt(at);
        final high = v._highEdgeAt(at);
        return (low, high > low ? high : low + 1);
      }

      final (lLow, lHigh) = span(lhsParsed);
      final (rLow, rHigh) = span(rhsParsed);
      final order = lLow == rLow && lHigh == rHigh
          ? 0
          : lHigh <= rLow
              ? -1
              : rHigh <= lLow
                  ? 1
                  : null;
      return _comparatorResult(comparator, order);
    }
    SystemDateTime toCommon(SystemDateTime v, int shift) =>
        shift == 0 ? v : v._plusOnWall(TemporalDuration(seconds: shift));
    final lhs = toCommon(lhsParsed, lhsShift);
    final rhs = toCommon(rhsParsed, rhsShift);

    return _comparatorResult(comparator, lhs._compareWithPrecision(rhs));
  }
}

/// A model-independent FHIRPath `System.Time` value. Times are compared
/// component by component, hours first, as date-times are
/// ([SystemDateTime._compareWithPrecision]): the first component that
/// differs decides; when every component both have is the same and one
/// has more, the result is empty. FHIRPath N1 (hl7.org/fhirpath/N1, read
/// 2026-12-14), 6.1, verbatim: "If the values are the same, comparison
/// proceeds to the next precision; if the values are different, the
/// comparison stops and the result is false. If one input has a value for
/// the precision and the other does not, the comparison stops and the
/// result is empty". A different number of components gave empty at once,
/// so `@T10:00 > @T09:00:00` was empty while `@2025-03-08T10:00 >
/// @2025-03-08T09:00:00` is true; HL7's Java engine gives true for both.
class SystemTime {
  /// One part of a time, `hh`, `mm` or `ss[.fff...]`, compared as a
  /// decimal: the whole number, then the fraction's digits padded to one
  /// length.
  static int _comparePart(String a, String b) {
    final ap = a.split('.');
    final bp = b.split('.');
    final whole = int.parse(ap[0]).compareTo(int.parse(bp[0]));
    if (whole != 0) return whole;
    final af = ap.length > 1 ? ap[1] : '';
    final bf = bp.length > 1 ? bp[1] : '';
    final length = af.length > bf.length ? af.length : bf.length;
    return af.padRight(length, '0').compareTo(bf.padRight(length, '0'));
  }

  static bool? compareStrings(
    String? lhsStr,
    String? rhsStr,
    TemporalComparator comparator,
  ) {
    if (lhsStr == null || rhsStr == null) {
      return null;
    }
    final lhsParts = lhsStr.split(':');
    final rhsParts = rhsStr.split(':');
    final common =
        lhsParts.length < rhsParts.length ? lhsParts.length : rhsParts.length;
    for (var i = 0; i < common; i++) {
      // Seconds and their fraction are one decimal (N1 6.1): compared as
      // digits, not as a double, which could not tell .1 from
      // .10000000000000001.
      final order = _comparePart(lhsParts[i], rhsParts[i]);
      if (order == 0) continue;
      switch (comparator) {
        case TemporalComparator.equal:
        case TemporalComparator.equivalent:
          return false;
        case TemporalComparator.greaterThan:
        case TemporalComparator.greaterThanEqual:
          return order > 0;
        case TemporalComparator.lessThan:
        case TemporalComparator.lessThanEqual:
          return order < 0;
      }
    }
    if (lhsParts.length != rhsParts.length) {
      return null;
    }
    return comparator == TemporalComparator.equal ||
        comparator == TemporalComparator.equivalent ||
        comparator == TemporalComparator.greaterThanEqual ||
        comparator == TemporalComparator.lessThanEqual;
  }
}
