// Runs HL7's FHIRPath test suite and writes one line per test, as it goes,
// to the TSV named on the command line: id, PASS/FAIL, detail. Run from the
// package root: dart run tool/hl7_fhirpath_tests_report.dart <out.tsv>
import 'dart:io';

import '../test/hl7_fhirpath_tests/suite.dart';

Future<void> main(List<String> args) async {
  final out = File(args.isEmpty ? 'hl7_fhirpath_tests_results.tsv' : args[0])
      .openSync(mode: FileMode.write)
    ..writeStringSync('id\tresult\tdetail\n');
  final tests = loadSuite();
  var passed = 0;
  for (final t in tests) {
    final r = await runTest(t);
    if (r.passed) passed++;
    out
      ..writeStringSync('${t.id}\t${r.passed ? 'PASS' : 'FAIL'}\t'
          '${r.detail.replaceAll('\t', ' ')}\n')
      ..flushSync();
  }
  out.closeSync();
  stdout.writeln('$passed of ${tests.length} passed');
}
