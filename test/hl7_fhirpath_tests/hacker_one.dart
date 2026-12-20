// Runs one test of HL7's <hacker> group and prints its result as one JSON
// line. hacker_test.dart starts this in its own process, so an expression
// that runs for ever or exhausts memory takes down only this process.

import 'dart:convert';
import 'dart:io';

import 'suite.dart';

/// HL7's file, verbatim: "Run it with an execution time limit (core uses
/// one second here)". The engine's own limit, as HL7 core sets it.
const engineLimitMillis = 1000;

Future<void> main(List<String> args) async {
  final t = loadHacker().singleWhere((t) => t.id == args.single);
  // Start the engine and load the input first, so only the test is timed.
  await runTest(
    Hl7FpTest(
      group: 'warm-up',
      name: 'warm-up',
      index: 1,
      expression: 'true',
      invalid: null,
      outputs: [Hl7FpOutput('boolean', 'true')],
      inputFile: t.inputFile,
    ),
  );
  final clock = Stopwatch()..start();
  final r = await runTest(t, maxExecutionMillis: engineLimitMillis);
  stdout.writeln(
    jsonEncode({
      'passed': r.passed,
      'detail': r.detail,
      'ms': clock.elapsedMilliseconds,
    }),
  );
  await stdout.flush();
  exit(0);
}
