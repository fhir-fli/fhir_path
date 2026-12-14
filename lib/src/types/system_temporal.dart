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

  /// Adds [o] as HL7's Java engine does (FHIRPathEngine.dateAdd:
  /// BaseDateTimeType.add, a GregorianCalendar), except for a value with an
  /// offset, which adds on its own clock ([_plusOnWall]): N1 6.7 adds a day
  /// "to the day component", and the value says which clock it is on.
  /// Java adds in the machine's zone even then, so in New York
  /// `@2025-03-08T20:00:00Z + 1 day` is 2025-03-09T19:00:00Z there (a
  /// 23-hour day for a UTC value; measured with validator_cli, core 7.0.2);
  /// here it is 20:00:00Z. A value with no offset adds in
  /// the machine's zone, read as Java reads it ([_localOffsetSeconds]):
  /// years and months keep the day or clamp it (N1 6.7), weeks and days keep
  /// the time of day, hours and smaller move the moment; a result with a
  /// time then carries the machine's offset, as Java writes it. In New York
  /// `@2025-03-09T01:30:00 + 1 hour` is 2025-03-09T03:30:00-04:00 (this
  /// gave 02:30, a time the clocks skip), and in Apia `@2011-12-29 + 1 day`
  /// is 2011-12-31 (that day was skipped). Checked against HL7's Java
  /// engine (validator_cli, core 7.0.2) in New York, Apia and Lord Howe.
  SystemDateTime plus(TemporalDuration o) {
    if (isUtc || timeZoneOffset != null || year == null) return _plusOnWall(o);
    final extra = microsecond;
    final micros =
        extra == null ? 0 : int.parse(extra.padRight(3, '0').substring(0, 3));
    final belowMicro =
        extra != null && extra.length > 3 ? extra.substring(3) : '';
    final start = DateTime.fromMicrosecondsSinceEpoch(
      _lowEdgeUtcMs * Duration.microsecondsPerMillisecond + micros,
    );
    final dt = _calendarAdd(
      start,
      o.years * 12 + o.months,
      o.weeks * 7 + o.days,
      isUtc: false,
    ).add(
      Duration(
        hours: o.hours,
        minutes: o.minutes,
        seconds: o.seconds,
        milliseconds: o.milliseconds,
        microseconds: o.microseconds,
      ),
    );
    final offsetHours = dt.timeZoneOffset.inMinutes / Duration.minutesPerHour;
    final stamp = hour != null;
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
      timeZoneOffset: stamp ? offsetHours : null,
      isUtc: stamp && offsetHours == 0,
    );
  }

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

  /// The seconds to take off this value's clock to reach UTC. A time with
  /// no offset is read as the machine's local time. FHIRPath N1
  /// (hl7.org/fhirpath/N1, read 2026-12-13), 6.1 Equality, verbatim: "For
  /// DateTime values that do not have a timezone offsets, whether or not to
  /// provide a default timezone offset is a policy decision. In the
  /// simplest case, no default timezone offset is provided, but some
  /// implementations may use the client's or the evaluating system's
  /// timezone offset." The Java reference uses the evaluating system's: it
  /// compares the `Date` it parsed in the default zone
  /// (FHIRPathEngine.compareDateTimeElements, couldBeTheSameTime), as
  /// fhir_r4's FhirDateTime does. This took it as UTC, so the two
  /// disagreed. The local instant comes from DateTime(...).toUtc(): a time
  /// in the hour skipped when clocks go forward reads as Dart (and Java's
  /// lenient calendar) reads it, an hour later. In seconds, since a
  /// historic zone's offset can have them (Amsterdam 1920: +1:19:32). A
  /// date alone is not moved.
  int get _offsetSeconds {
    if (hour == null || isUtc) return 0;
    if (timeZoneOffset != null) return (timeZoneOffset! * 3600).round();
    return _localOffsetSeconds(hour!);
  }

  /// The machine zone's offset, in seconds, at this value's wall clock
  /// with [atHour]. Read as HL7's Java parser reads a value with no offset
  /// (BaseDateTimeType.parse: the fields set on a GregorianCalendar in the
  /// default zone): a time the clocks skip is read later by the gap, as
  /// Dart reads it (02:30 on 2025-03-09 in New York is 07:30Z in both); a
  /// time the clocks repeat is read as its second occurrence, with the
  /// offset after the change (01:30 on 2025-11-02 is 06:30Z in Java;
  /// Dart's DateTime takes the first, 05:30Z).
  int _localOffsetSeconds(int atHour) {
    final y = year ?? 0;
    final mo = month ?? 1;
    final d = day ?? 1;
    final mi = minute ?? 0;
    final sec = second ?? 0;
    final first = DateTime(y, mo, d, atHour, mi, sec);
    final wall = DateTime.utc(y, mo, d, atHour, mi, sec);
    var chosen = first;
    // A repeat lasts from minutes to a day (Pacific/Kwajalein repeated 23
    // hours on 1969-09-30): the offset after it is looked for 3 and 26
    // hours either side.
    for (final hours in const [3, 26, -3, -26]) {
      final near = first.add(Duration(hours: hours));
      final candidate = DateTime.fromMillisecondsSinceEpoch(
        wall.subtract(near.timeZoneOffset).millisecondsSinceEpoch,
      );
      // The same wall clock as Dart's reading (a leap second already
      // rolled into the next minute), at a later moment.
      final sameClock = candidate.year == first.year &&
          candidate.month == first.month &&
          candidate.day == first.day &&
          candidate.hour == first.hour &&
          candidate.minute == first.minute &&
          candidate.second == first.second;
      if (sameClock && candidate.isAfter(chosen)) chosen = candidate;
    }
    return wall.difference(chosen.toUtc()).inSeconds;
  }

  /// The fraction of a second as its digits, trailing zeros dropped: the
  /// millisecond's three, then any after them.
  String get _fractionDigits =>
      '${(millisecond ?? 0).toString().padLeft(3, '0')}${microsecond ?? ''}'
          .replaceFirst(RegExp(r'0+$'), '');

  /// Whether this value carries an explicit timezone (a numeric offset or
  /// `Z`).
  bool get hasTimezone => isUtc || timeZoneOffset != null;

  /// A value with no offset as HL7's Java engine compares it: parsed into
  /// a moment in the machine's zone, then its fields read back. A wall
  /// clock the clocks skip reads back later by the gap (02:00 on
  /// 2025-03-09 in New York is 03:00), and a date whose midnight is
  /// skipped reads back as the next day (Pacific/Apia 2011-12-30 is the
  /// 31st). A value with an offset is unchanged.
  SystemDateTime get _asReadBack {
    if (hasTimezone) return this;
    final local = DateTime.fromMillisecondsSinceEpoch(_lowEdgeUtcMs);
    return SystemDateTime(
      year: local.year,
      month: month == null ? null : local.month,
      day: day == null ? null : local.day,
      hour: hour == null ? null : local.hour,
      minute: minute == null ? null : local.minute,
      second: second == null ? null : local.second,
      millisecond: millisecond,
      microsecond: microsecond,
      isUtc: false,
    );
  }

  /// The instant of this value's low edge in UTC epoch milliseconds (the
  /// missing finer components default to their minimums, and the timezone
  /// offset is applied). Millisecond resolution, like the Java reference's
  /// `getValue().getTime()`.
  int get _lowEdgeUtcMs {
    final naive = DateTime.utc(
      year ?? 0,
      month ?? 1,
      day ?? 1,
      hour ?? 0,
      minute ?? 0,
      second ?? 0,
      millisecond ?? 0,
    );
    // A value with no offset is its local moment, as Java's
    // getValue().getTime() is (a date at local midnight); the ±14 hours
    // are added around that. A date with an offset (R5, R6, which HL7's
    // Java parser does not read) starts at midnight at its own offset.
    final int seconds;
    if (isUtc) {
      seconds = 0;
    } else if (timeZoneOffset != null) {
      seconds = (timeZoneOffset! * 3600).round();
    } else {
      seconds = _localOffsetSeconds(hour ?? 0);
    }
    final offsetMs = seconds * Duration.millisecondsPerSecond;
    return naive.millisecondsSinceEpoch - offsetMs;
  }

  /// The instant one precision-unit past this value, in UTC epoch
  /// milliseconds — the exclusive upper bound of the interval the partial
  /// value denotes. Port of the Java reference `BaseDateTimeType.getHighEdge`
  /// (a millisecond-precision value adds nothing).
  int get _highEdgeUtcMs {
    // Java's Calendar.add moves the moment for a second or minute (an hour
    // here too), so 00:59 + 1 minute on 2025-11-02 in New York is 05:00Z,
    // not 01:00 daylight time again.
    final low = _lowEdgeUtcMs;
    if (millisecond != null || microsecond != null) return low;
    if (second != null) return low + Duration.millisecondsPerSecond;
    if (minute != null) return low + Duration.millisecondsPerMinute;
    if (hour != null) return low + Duration.millisecondsPerHour;
    if (isUtc || timeZoneOffset != null) {
      // A fixed offset: a day, month or year on the wall clock.
      final offsetMs =
          ((isUtc ? 0 : timeZoneOffset!) * Duration.millisecondsPerHour)
              .round();
      final wall = DateTime.fromMillisecondsSinceEpoch(
        low + offsetMs,
        isUtc: true,
      );
      return _addToDate(wall, isUtc: true).millisecondsSinceEpoch - offsetMs;
    }
    return _addToDate(DateTime.fromMillisecondsSinceEpoch(low), isUtc: false)
        .millisecondsSinceEpoch;
  }

  /// One day, month or year (this value's precision) after [from], as
  /// Java's GregorianCalendar.add does it in the machine's zone. A day
  /// keeps [from]'s time of day and offset, and takes the offset of the
  /// new moment only when that keeps the new date. A month or year keeps
  /// the time of day, ends on the month's last day when it lacks the day,
  /// and reads the wall clock as a value with no offset is read
  /// ([_localOffsetSeconds]). Reading the next midnight afresh missed a
  /// change at midnight (Havana 2025-11-01, Sao Paulo 2018-11-04).
  DateTime _addToDate(DateTime from, {required bool isUtc}) => _calendarAdd(
        from,
        day != null ? 0 : (month != null ? 1 : 12),
        day != null ? 1 : 0,
        isUtc: isUtc,
      );

  /// [from] moved by [months], then by [days], as [_addToDate] describes.
  static DateTime _calendarAdd(
    DateTime from,
    int months,
    int days, {
    required bool isUtc,
  }) {
    var t = from;
    if (months != 0) {
      final monthIndex = t.year * 12 + t.month - 1 + months;
      final y = (monthIndex / 12).floor();
      final m = monthIndex - y * 12 + 1;
      final lastDay = DateTime.utc(y, m + 1, 0).day;
      final d = t.day > lastDay ? lastDay : t.day;
      final clock = DateTime.utc(
        y,
        m,
        d,
        t.hour,
        t.minute,
        t.second,
        t.millisecond,
        t.microsecond,
      );
      if (isUtc) {
        t = clock;
      } else {
        final wall = SystemDateTime(
          year: y,
          month: m,
          day: d,
          hour: t.hour,
          minute: t.minute,
          second: t.second,
          isUtc: false,
        );
        t = DateTime.fromMicrosecondsSinceEpoch(
          clock
              .subtract(Duration(seconds: wall._localOffsetSeconds(t.hour)))
              .microsecondsSinceEpoch,
        );
      }
    }
    if (days != 0) {
      final timeOfDay = Duration(
        hours: t.hour,
        minutes: t.minute,
        seconds: t.second,
        milliseconds: t.millisecond,
        microseconds: t.microsecond,
      );
      final newDate = DateTime.utc(t.year, t.month, t.day + days);
      if (isUtc) return newDate.add(timeOfDay);
      final oldOffset = t.timeZoneOffset;
      final moment = DateTime.fromMicrosecondsSinceEpoch(
        newDate.add(timeOfDay).subtract(oldOffset).microsecondsSinceEpoch,
      );
      final change = oldOffset - moment.timeZoneOffset;
      if (change != Duration.zero) {
        final moved = moment.add(change);
        if (moved.year == newDate.year &&
            moved.month == newDate.month &&
            moved.day == newDate.day) {
          return moved;
        }
      }
      return moment;
    }
    return t;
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
    final lhsParsed = parse(lhsStr);
    if (lhsParsed == null) {
      return null;
    }
    final rhsParsed = parse(rhsStr);
    if (rhsParsed == null) {
      return false;
    }
    // Values with no offset are read back as Java reads them: see
    // [_asReadBack].
    final lhsRead = lhsParsed._asReadBack;
    final rhsRead = rhsParsed._asReadBack;

    // Equality/equivalence of two datetimes where exactly one carries a
    // timezone is decided by instant-overlap (Java reference
    // BaseDateTimeType.equalsUsingFhirPathRules): definitely-different
    // instants -> false, potentially-coincident -> empty. The ordering
    // operators do not apply this rule (FHIRPathEngine.compareDateTimeElements
    // just timezone-normalises and compares by precision).
    if ((comparator == TemporalComparator.equal ||
            comparator == TemporalComparator.equivalent) &&
        lhsParsed.hasTimezone != rhsParsed.hasTimezone) {
      return _couldBeTheSameTime(lhsParsed, rhsParsed) ? null : false;
    }

    // The offset in whole seconds: hours and `% 1` took -03:30 back by
    // 4:30, since Dart's % is never negative. For = and ~, values that
    // both lack an offset are compared as read back, and only a value with a
    // time and an offset is moved (BaseDateTimeType.equalsUsingFhirPathRules;
    // N1 6.1: "either both values have no timezone offset specified, or
    // both values are converted to a common timezone offset"). The
    // ordering operators move a value with no offset from local time
    // (FHIRPathEngine.compareDateTimeElements).
    final equality = comparator == TemporalComparator.equal ||
        comparator == TemporalComparator.equivalent;
    int shift(SystemDateTime v) =>
        equality && !v.hasTimezone ? 0 : v._offsetSeconds;
    final lhs = lhsRead._plusOnWall(
      TemporalDuration(seconds: -shift(lhsRead)),
    );
    final rhs = rhsRead._plusOnWall(
      TemporalDuration(seconds: -shift(rhsRead)),
    );

    return _comparatorResult(comparator, lhs._compareWithPrecision(rhs));
  }
}

/// A model-independent FHIRPath `System.Time` value. Time comparison is a
/// component-wise comparison of the `:`-separated parts, yielding null when the
/// two operands have a differing number of components.
class SystemTime {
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
    if (lhsParts.length != rhsParts.length) {
      return null;
    }
    for (var i = 0; i < lhsParts.length; i++) {
      final lhsVal = double.parse(lhsParts[i]);
      final rhsVal = double.parse(rhsParts[i]);
      switch (comparator) {
        case TemporalComparator.equal:
        case TemporalComparator.equivalent:
          if (lhsVal != rhsVal) {
            return false;
          }
        case TemporalComparator.greaterThan:
        case TemporalComparator.greaterThanEqual:
          if (lhsVal < rhsVal) {
            return false;
          }
          if (lhsVal > rhsVal) {
            return true;
          }
        case TemporalComparator.lessThan:
        case TemporalComparator.lessThanEqual:
          if (lhsVal > rhsVal) {
            return false;
          }
          if (lhsVal < rhsVal) {
            return true;
          }
      }
    }
    return comparator == TemporalComparator.equal ||
        comparator == TemporalComparator.equivalent ||
        comparator == TemporalComparator.greaterThanEqual ||
        comparator == TemporalComparator.lessThanEqual;
  }
}
