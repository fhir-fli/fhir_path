// Run by order_test.dart with TZ set. Compares every pair and triple of a
// set of dates and date-times (no offset, Z, half-hour and 45-minute
// offsets, +14:00, -12:00; hour, minute and second precision; dates with
// and without an offset). Prints the number of inconsistencies, then a
// digest of the answers for pairs where both values have a time and an
// offset, which must not depend on the zone.
import 'dart:io';

import 'package:fhir_path/fhir_path.dart';

void main() {
  const zones = ['', 'Z', '+05:30', '+05:45', '-03:30', '+14:00', '-12:00'];
  final vals = <String>[];
  for (final d in ['2025-03-07', '2025-03-08']) {
    for (final z in zones) {
      vals.add('$d$z');
    }
    for (final t in [
      'T00',
      'T10',
      'T15',
      'T23',
      'T10:15',
      'T15:30',
      'T10:15:00',
    ]) {
      for (final z in zones) {
        vals.add('$d$t$z');
      }
    }
  }
  vals.addAll([
    '2025-03',
    '2025-03Z',
    '2025',
    // A leap second, the minute after it, and one at +05:30.
    '2016-12-31T23:59:60Z',
    '2017-01-01T00:00:00Z',
    '2017-01-01T01:00:00+01:00',
    '2017-01-01T05:29:60+05:30',
    '2016-12-31T23:59:60',
    // The same at the end of 9999, where the next minute is year 10000.
    '9999-12-31T23:59:60Z',
    '9999-12-31T19:00:00-05:00',
    '9999-12-31T23:59:59Z',
    '9999-12-31T23:59:60-05:00',
    '9999-12-31T19:00:00-10:00',
  ]);
  const lt = TemporalComparator.lessThan;
  const gt = TemporalComparator.greaterThan;
  const le = TemporalComparator.lessThanEqual;
  const ge = TemporalComparator.greaterThanEqual;
  const eq = TemporalComparator.equal;
  bool? c(String a, String b, TemporalComparator o) =>
      SystemDateTime.compareStrings(a, b, o);
  final n = vals.length;
  // The order a sort sees: -1, 0, 1, or 9 when there is none.
  final order = List.generate(n, (_) => List.filled(n, 9));
  final equal = List.generate(n, (_) => List<bool?>.filled(n, null));
  var wrong = 0;
  final firstWrong = <String>[];
  void bad(String m) {
    wrong++;
    if (firstWrong.length < 5) firstWrong.add(m);
  }

  final offsetPairs = StringBuffer();
  final offset = RegExp(r'T.*(Z|[+-]\d\d:\d\d)$');
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      final a = vals[i];
      final b = vals[j];
      final l = c(a, b, lt);
      final g = c(a, b, gt);
      final lte = c(a, b, le);
      final gte = c(a, b, ge);
      final e = c(a, b, eq);
      equal[i][j] = e;
      if (offset.hasMatch(a) && offset.hasMatch(b)) {
        offsetPairs.write('$a $b $l $g $lte $gte $e\n');
      }
      if (l != c(b, a, gt) || lte != c(b, a, ge) || e != c(b, a, eq)) {
        bad('$a/$b not symmetric');
      }
      if (l == true && (lte != true || gte == true || g == true || e == true)) {
        bad('$a < $b disagrees');
      }
      if (e == true && (lte != true || gte != true)) bad('$a = $b disagrees');
      if (e == false && l != true && g != true) bad('$a != $b unordered');
      if (i == j && lte != true) bad('$a <= itself');
      order[i][j] = l == true
          ? -1
          : g == true
              ? 1
              : (lte == true && gte == true)
                  ? 0
                  : 9;
    }
  }
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (order[i][j] > 0) continue;
      for (var k = 0; k < n; k++) {
        if (order[j][k] > 0) continue;
        final strict = order[i][j] < 0 || order[j][k] < 0;
        final r = order[i][k];
        if (r == 9 || r > 0 || (strict && r != -1)) {
          bad('${vals[i]} ${vals[j]} ${vals[k]} not transitive');
        }
        if (equal[i][j] == true && equal[j][k] == true && equal[i][k] != true) {
          bad('${vals[i]} = ${vals[j]} = ${vals[k]} not transitive');
        }
      }
    }
  }
  stdout
    ..writeln('$wrong ${firstWrong.join('; ')}')
    ..writeln(offsetPairs.toString().hashCode);
}
