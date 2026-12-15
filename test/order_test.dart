// The date and date-time comparisons order consistently in every zone,
// and answers between values that all carry an offset do not depend on
// the machine's zone. Four reviews of the shared-offset change found
// orders in a circle (a date's own offset taken as the frame, an hour
// moved by 5:30 losing its minutes) that single examples did not catch.
import 'dart:io';

import 'package:test/test.dart';

Future<List<String>> probe(String zone) async {
  final result = await Process.run(
    Platform.resolvedExecutable,
    ['run', 'test/order_probe.dart'],
    environment: {'TZ': zone},
  );
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return result.stdout.toString().trim().split('\n');
}

void main() {
  test(
    'a leap second at the end of 9999 stays inside its own date (UTC)',
    () async {
      // Rolled into year 10000 in comparisons while the boundary functions
      // left it as written, it came out after its own toDate() and
      // highBoundary(8).
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'test/leap_year_end_probe.dart'],
        environment: {'TZ': 'UTC'},
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout.toString().trim().split('\n'), [
        '@9999-12-31T23:59:60Z > @9999-12-31T23:59:60Z.toDate() => []',
        '@9999-12-31T23:59:60Z > @9999-12-31T23:59:60Z.highBoundary(8) => []',
        '@9999-12-31T23:59:60Z <= @9999-12-31T23:59:60Z.highBoundary(8) => []',
      ]);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  late String utcDigest;
  setUpAll(() async {
    final utc = await probe('UTC');
    expect(utc.first, '0 ', reason: 'UTC');
    utcDigest = utc.last;
  });
  for (final zone in [
    'UTC',
    'America/New_York',
    'Asia/Kolkata',
    'Asia/Kathmandu',
    'America/St_Johns',
    'Pacific/Kiritimati',
    'Etc/GMT+12',
  ]) {
    test(
      'orders are consistent in $zone',
      () async {
        final lines = await probe(zone);
        expect(lines.first, '0 ', reason: zone);
        expect(lines.last, utcDigest, reason: 'answers differ from UTC');
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}
