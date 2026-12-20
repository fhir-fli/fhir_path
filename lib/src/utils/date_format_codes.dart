/// Reads a date or date-time string by a format template: FHIRPath 3.0.0
/// (hl7.org/fhirpath/STU3/en, read 2026-12-19), Date/DateTime String Format
/// Codes, used by toDate(format), toDateTime(format) and their convertsTo
/// forms.
///
/// The section's rules, verbatim: "Format codes are case-sensitive.", "Any
/// character in the format string parameter not represented by a format
/// code is treated as a literal and must match exactly in the input
/// string." and "Only a subset of the codes are required, implementations
/// may vary."
///
/// Every code the table marks required is read: yyyy, MM, dd, hh, HH, mm,
/// ss, S (one digit per S), a and Z. Of the optional codes, the numeric
/// ones are read: yy, M, d, h, H, m and s. The localized names (MMM, MMMM)
/// and time-zone names (z) are not: a template with one reads nothing, so
/// the result is empty. `a` is read in English only (A, AM, P, PM, any
/// case); the table's examples are "en-US: A, AM, P, etc." and Japanese.
library;

/// One piece of a template: a format code, or literal text.
class _Piece {
  const _Piece.code(this.letter, this.count) : literal = null;
  const _Piece.literal(this.literal)
      : letter = null,
        count = 0;

  final String? letter;
  final int count;
  final String? literal;
}

const _codeLetters = 'yMdhHmsSaZz';

List<_Piece>? _pieces(String format) {
  final pieces = <_Piece>[];
  var i = 0;
  while (i < format.length) {
    final c = format[i];
    if (_codeLetters.contains(c)) {
      var j = i;
      while (j < format.length && format[j] == c) {
        j++;
      }
      pieces.add(_Piece.code(c, j - i));
      i = j;
    } else {
      pieces.add(_Piece.literal(c));
      i++;
    }
  }
  return pieces;
}

/// The values a template read.
class _Read {
  int? year;
  int? month;
  int? day;
  int? hour;
  int? hour12;
  bool? pm;
  int? minute;
  int? second;
  String? fraction;
  String? offset; // 'Z' or '+hh:mm'
}

final _digit = RegExp('[0-9]');

/// [input] read by [format], or null when it does not match or the
/// template has a code not read here.
_Read? _read(String input, String format) {
  final pieces = _pieces(format);
  if (pieces == null) return null;
  final r = _Read();
  var at = 0;

  /// Exactly [n] digits, or 1 to 2 when [n] is 0.
  int? digits(int n) {
    final min = n == 0 ? 1 : n;
    final max = n == 0 ? 2 : n;
    var end = at;
    while (
        end < input.length && end - at < max && _digit.hasMatch(input[end])) {
      end++;
    }
    if (end - at < min) return null;
    final v = int.parse(input.substring(at, end));
    at = end;
    return v;
  }

  for (final p in pieces) {
    if (p.literal != null) {
      if (at >= input.length || input[at] != p.literal) return null;
      at++;
      continue;
    }
    final n = p.count;
    switch (p.letter) {
      case 'y':
        if (n == 4) {
          r.year = digits(4);
        } else if (n == 2) {
          // "A common approach is to interpret values 00-49 as 2000-2049
          // and 50-99 as 1950-1999." The spec's example agrees:
          // '12-27'.toDate('MM-yy') // returns @2027-12.
          final v = digits(2);
          r.year = v == null ? null : (v < 50 ? 2000 + v : 1900 + v);
        } else {
          return null;
        }
        if (r.year == null) return null;
      case 'M':
        if (n > 2) return null; // MMM, MMMM: month names, not read
        r.month = digits(n == 2 ? 2 : 0);
        if (r.month == null) return null;
      case 'd':
        if (n > 2) return null;
        r.day = digits(n == 2 ? 2 : 0);
        if (r.day == null) return null;
      case 'H':
        if (n > 2) return null;
        r.hour = digits(n == 2 ? 2 : 0);
        if (r.hour == null) return null;
      case 'h':
        if (n > 2) return null;
        r.hour12 = digits(n == 2 ? 2 : 0);
        if (r.hour12 == null) return null;
      case 'm':
        if (n > 2) return null;
        r.minute = digits(n == 2 ? 2 : 0);
        if (r.minute == null) return null;
      case 's':
        if (n > 2) return null;
        r.second = digits(n == 2 ? 2 : 0);
        if (r.second == null) return null;
      case 'S':
        // "1-digit fraction of second ... consecutive fractional seconds
        // are grouped together, e.g. SSS for milliseconds."
        if (at + n > input.length) return null;
        final f = input.substring(at, at + n);
        if (!RegExp(r'^[0-9]+$').hasMatch(f)) return null;
        r.fraction = f;
        at += n;
      case 'a':
        if (n != 1) return null;
        final rest = input.substring(at).toUpperCase();
        if (rest.startsWith('AM') || rest.startsWith('PM')) {
          r.pm = rest.startsWith('PM');
          at += 2;
        } else if (rest.startsWith('A') || rest.startsWith('P')) {
          r.pm = rest.startsWith('P');
          at += 1;
        } else {
          return null;
        }
      case 'Z':
        if (n != 1) return null;
        // "Time zone offset from UTC (e.g., +0200, -0500) or Z literal for
        // UTC".
        if (at < input.length && input[at] == 'Z') {
          r.offset = 'Z';
          at++;
        } else {
          final m = RegExp('^([+-])([0-9]{2})([0-9]{2})')
              .firstMatch(input.substring(at));
          if (m == null) return null;
          final hh = int.parse(m[2]!);
          final mm = int.parse(m[3]!);
          if (hh > 14 || mm > 59) return null;
          r.offset = '${m[1]}${m[2]}:${m[3]}';
          at += m[0]!.length;
        }
      default:
        return null; // z: time-zone names, not read
    }
  }
  if (at != input.length) return null;

  // A 12-hour clock needs its AM/PM, and AM/PM needs a 12-hour clock.
  if (r.hour12 != null) {
    if (r.pm == null || r.hour != null) return null;
    if (r.hour12! < 1 || r.hour12! > 12) return null;
    r.hour = r.hour12! % 12 + (r.pm! ? 12 : 0);
  } else if (r.pm != null) {
    return null;
  }
  return r;
}

int _daysIn(int year, int month) {
  const days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  final leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
  return month == 2 && leap ? 29 : days[month - 1];
}

String _two(int v) => v.toString().padLeft(2, '0');

/// The date part as YYYY[-MM[-DD]], or null when it is missing or not a
/// real date.
String? _datePart(_Read r) {
  final y = r.year;
  if (y == null || y < 1 || y > 9999) return null;
  final buffer = StringBuffer(y.toString().padLeft(4, '0'));
  if (r.month == null) return r.day == null ? buffer.toString() : null;
  if (r.month! < 1 || r.month! > 12) return null;
  buffer.write('-${_two(r.month!)}');
  if (r.day == null) return buffer.toString();
  if (r.day! < 1 || r.day! > _daysIn(y, r.month!)) return null;
  buffer.write('-${_two(r.day!)}');
  return buffer.toString();
}

/// [input] read as a date by [format]: a FHIRPath date string
/// (YYYY[-MM[-DD]]), or null. Time codes in the template are read and
/// must match, but only the date is kept.
String? dateByFormat(String input, String format) {
  final r = _read(input, format);
  if (r == null || !_validTime(r)) return null;
  return _datePart(r);
}

/// [input] read as a date-time by [format]: a FHIRPath dateTime string, or
/// null. The result is as precise as the template: a time needs the whole
/// date, minutes need the hour, seconds the minutes, a fraction the
/// seconds.
String? dateTimeByFormat(String input, String format) {
  final r = _read(input, format);
  if (r == null || !_validTime(r)) return null;
  final date = _datePart(r);
  if (date == null) return null;
  if (r.hour == null) {
    if (r.minute != null || r.second != null || r.fraction != null) {
      return null;
    }
    return r.offset == null ? date : null;
  }
  if (r.month == null || r.day == null) return null;
  final buffer = StringBuffer('${date}T${_two(r.hour!)}');
  if (r.minute != null) {
    buffer.write(':${_two(r.minute!)}');
    if (r.second != null) {
      buffer.write(':${_two(r.second!)}');
      if (r.fraction != null) buffer.write('.${r.fraction}');
    } else if (r.fraction != null) {
      return null;
    }
  } else if (r.second != null || r.fraction != null) {
    return null;
  }
  if (r.offset != null) buffer.write(r.offset);
  return buffer.toString();
}

bool _validTime(_Read r) =>
    (r.hour == null || (r.hour! >= 0 && r.hour! <= 23)) &&
    (r.minute == null || (r.minute! >= 0 && r.minute! <= 59)) &&
    (r.second == null || (r.second! >= 0 && r.second! <= 59));
