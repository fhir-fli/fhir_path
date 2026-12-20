// Runs one test of HL7's <hacker> group and prints its result as one JSON
// line. hacker_test.dart starts this in its own process, so an expression
// that runs for ever or exhausts memory takes down only this process.

import 'dart:convert';
import 'dart:io';

import 'suite.dart';

Future<void> main(List<String> args) async {
  final t = loadHacker().singleWhere((t) => t.id == args.single);
  final r = await runTest(t);
  stdout.writeln(jsonEncode({'passed': r.passed, 'detail': r.detail}));
  await stdout.flush();
  exit(0);
}
