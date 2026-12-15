// Run by order_test.dart with TZ=UTC. Prints one answer per line for a
// leap second at the end of 9999 against its own date and boundaries.
// Comparing a date-time with a date depends on the machine's zone, so the
// test fixes the zone rather than reading it.
import 'dart:io';

import 'package:fhir_r4_path/fhir_r4_path.dart';

Future<void> main() async {
  final engine = await FHIRPathEngine.create(WorkerContext());
  const last = '@9999-12-31T23:59:60Z';
  for (final expr in [
    '$last > $last.toDate()',
    '$last > $last.highBoundary(8)',
    '$last <= $last.highBoundary(8)',
  ]) {
    final out = await engine.evaluate(null, engine.parse(expr));
    stdout.writeln('$expr => ${[for (final n in out) n.primitiveValue]}');
  }
}
