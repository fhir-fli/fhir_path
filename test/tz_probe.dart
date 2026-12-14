// Run by date_arithmetic_test.dart with TZ=America/New_York. Prints `ok`,
// or what went wrong.
import 'dart:io';

import 'package:fhir_path/fhir_path.dart';

void main() {
  bool? cmp(String a, String b, TemporalComparator c) =>
      SystemDateTime.compareStrings(a, b, c);
  final wrong = <String>[
    // No offset is New York time here (FHIRPath N1 6.1: the local
    // server's offset): 10:00 is 15:00Z, after 13:00Z. Taken as UTC, it was
    // 10:00Z, before.
    if (cmp(
          '2025-01-01T10:00:00',
          '2025-01-01T12:00:00-01:00',
          TemporalComparator.greaterThan,
        ) !=
        true)
      'a time with no offset is local',
    // 02:30 on 2025-03-09 does not exist in New York; Java's lenient
    // calendar and Dart read it as 03:30 EDT, 07:30Z.
    if (cmp(
          '2025-03-09T02:30:00',
          '2025-03-09T07:29:00Z',
          TemporalComparator.greaterThan,
        ) !=
        true)
      'a skipped hour is read an hour later',
  ];
  stdout.writeln(wrong.isEmpty ? 'ok' : wrong.join('; '));
}
