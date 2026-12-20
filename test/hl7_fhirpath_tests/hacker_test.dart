// HL7's <hacker> group (tests-fhir-r4b.xml): expressions written to break
// engines. HL7's file, verbatim: "An engine must stop on each, quickly, and
// stay up." and "Run it with an execution time limit (core uses one second
// here), on its own thread, with a hard timeout".
//
// Each test runs in its own process (hacker_one.dart, compiled once), with
// a hard limit of [_hardLimit] and a heap of [_heapMb] MB. A test passes
// only if that process gives HL7's expected outcome before the limit: one
// that is killed, or runs out of memory, did not stop by itself. Known
// failures are in known_failures.tsv under their ids, as for the main file.
@TestOn('linux || mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'suite.dart';

/// HL7's core stops each at one second; the process also starts the VM and
/// loads the input, which take most of a second on their own.
const _hardLimit = Duration(seconds: 10);
const _heapMb = 2048;

void main() {
  final known = <String, String>{
    for (final line in File('test/hl7_fhirpath_tests/known_failures.tsv')
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty))
      line.split('\t').first: line.split('\t').skip(1).join('\t'),
  };
  final tests = loadHacker();
  late Directory work;
  late String dill;

  setUpAll(() async {
    work = Directory.systemTemp.createTempSync('fhirpath-hacker-');
    dill = '${work.path}/hacker_one.dill';
    final r = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      'test/hl7_fhirpath_tests/hacker_one.dart',
      '-o',
      dill,
    ]);
    if (r.exitCode != 0) throw StateError('compile: ${r.stderr}');
  });
  tearDownAll(() => work.deleteSync(recursive: true));

  test('there are 50 hacker tests', () => expect(tests, hasLength(50)));

  for (final t in tests) {
    test(
      t.id,
      () async {
        final p = await Process.start(Platform.resolvedExecutable, [
          '--old_gen_heap_size=$_heapMb',
          dill,
          t.id,
        ]);
        final out = p.stdout.transform(utf8.decoder).join();
        final err = p.stderr.transform(utf8.decoder).join();
        final code = await p.exitCode.timeout(
          _hardLimit,
          onTimeout: () {
            p.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
        final String detail;
        final bool passed;
        if (code == -1) {
          passed = false;
          detail = 'did not stop within ${_hardLimit.inSeconds} s';
        } else if (code != 0) {
          passed = false;
          final e = (await err).trim().split('\n').first;
          detail = 'process failed (exit $code): '
              '${e.length > 120 ? e.substring(0, 120) : e}';
        } else {
          final r = jsonDecode((await out).trim().split('\n').last)
              as Map<String, dynamic>;
          passed = r['passed'] as bool;
          detail = r['detail'] as String;
        }
        if (known.containsKey(t.id)) {
          expect(
            passed,
            isFalse,
            reason: '${t.id} now passes: take it out of known_failures.tsv',
          );
          expect(detail, known[t.id], reason: '${t.id} fails differently');
        } else {
          expect(passed, isTrue, reason: detail);
        }
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
}
