// The date and date-time comparisons order consistently in every zone,
// and answers between values that all carry an offset do not depend on
// the machine's zone. Four reviews of the shared-offset change found
// orders in a circle (a date's own offset taken as the frame, an hour
// moved by 5:30 losing its minutes) that single examples did not catch.
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final digests = <String, String>{};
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
        final result = await Process.run(
          Platform.resolvedExecutable,
          ['run', 'test/order_probe.dart'],
          environment: {'TZ': zone},
        );
        expect(result.exitCode, 0, reason: '${result.stderr}');
        final lines = result.stdout.toString().trim().split('\n');
        expect(lines.first, '0 ', reason: zone);
        digests[zone] = lines.last;
        expect(lines.last, digests['UTC'], reason: 'answers differ from UTC');
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}
