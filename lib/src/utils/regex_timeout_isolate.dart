/// Runs regular expressions under a deadline, on platforms with isolates.
///
/// org.hl7.fhir.core 7.0.10 `org.hl7.fhir.utilities.regex.RegexTimeout`
/// stops a regular expression that runs past its time (500 ms by default)
/// and FHIRPathEngine then fails with "Timeout evaluating regex". Java can
/// stop the match because its regex engine reads the input through a
/// CharSequence it wraps. Dart's RegExp runs to the end once started, so
/// here the match runs in a worker isolate, and a match still running at
/// the deadline is stopped by killing that isolate. A fresh worker is
/// started for the next match.
///
/// Measured 2026-12-20 on the development laptop (Dart VM): a match sent
/// to the worker took 6 to 9 microseconds, against 0.3 to 0.5 run directly;
/// starting a worker took 0.6 to 0.9 ms; an idle worker does not keep the
/// program from ending.
///
/// Matches run one at a time, so the deadline measures only the match.
library;

import 'dart:async';
import 'dart:isolate';

/// Whether a match in [input] for [re] exists, or null when it ran past
/// [timeoutMillis].
Future<bool?> regexHasMatch(RegExp re, String input, int timeoutMillis) async {
  final reply = await _run(timeoutMillis, [
    _hasMatch,
    ..._pattern(re),
    input,
  ]);
  return reply as bool?;
}

/// `input.replaceAll(re, replacement)`, or [tooLong] when the result would
/// be longer than [maxLength] characters (0 or less: no limit), or null
/// when it ran past [timeoutMillis].
Future<Object?> regexReplaceAll(
  RegExp re,
  String input,
  String replacement,
  int maxLength,
  int timeoutMillis,
) =>
    _run(timeoutMillis, [
      _replaceAll,
      ..._pattern(re),
      input,
      replacement,
      maxLength,
    ]);

/// What [regexReplaceAll] gives for a result that would be too long.
const Object tooLong = _TooLong();

class _TooLong {
  const _TooLong();
}

const int _hasMatch = 0;
const int _replaceAll = 1;

// What the worker answers: a list whose first item says which. Every
// answer is a list, so a result can never be mistaken for a signal, and a
// null is the worker having stopped (its exit message).
const int _answer = 0;
const int _tooLongAnswer = 1;
const int _formatError = 2;

List<Object> _pattern(RegExp re) => [
      re.pattern,
      re.isMultiLine,
      re.isCaseSensitive,
      re.isUnicode,
      re.isDotAll,
    ];

_Worker? _worker;
Future<void> _queue = Future<void>.value();

/// Sends [message] to the worker and waits for the answer, one match at a
/// time. Null when the deadline passed; the worker is then killed.
Future<Object?> _run(int timeoutMillis, List<Object> message) {
  final previous = _queue;
  final done = Completer<void>();
  _queue = done.future;
  return previous.then((_) async {
    final worker = _worker ??= await _Worker.start();
    final port = ReceivePort();
    try {
      // A worker that stops while it runs the match (an error that is not
      // a FormatException) sends null here, so no match waits for ever.
      worker.isolate.addOnExitListener(port.sendPort);
      worker.send.send([port.sendPort, ...message]);
      final answer = timeoutMillis > 0
          ? await port.first.timeout(
              Duration(milliseconds: timeoutMillis),
              onTimeout: () => _timedOut,
            )
          : await port.first;
      if (identical(answer, _timedOut)) {
        worker.isolate.kill(priority: Isolate.immediate);
        if (identical(_worker, worker)) _worker = null;
        return null;
      }
      if (answer is! List) {
        if (identical(_worker, worker)) _worker = null;
        throw StateError('The regular expression worker stopped.');
      }
      switch (answer.first) {
        case _tooLongAnswer:
          return tooLong;
        case _formatError:
          // The worker could not run the match: as if run here.
          throw FormatException(answer[1]! as String);
        default:
          return answer[1];
      }
    } finally {
      port.close();
    }
  }).whenComplete(done.complete);
}

const Object _timedOut = Object();

class _Worker {
  _Worker(this.isolate, this.send);

  final Isolate isolate;
  final SendPort send;

  static Future<_Worker> start() async {
    final ready = ReceivePort();
    final isolate = await Isolate.spawn(
      _serve,
      ready.sendPort,
      debugName: 'fhir_path regex',
    );
    final send = await ready.first as SendPort;
    return _Worker(isolate, send);
  }
}

/// The worker: answers each message with the result of its match.
void _serve(SendPort ready) {
  final requests = ReceivePort();
  ready.send(requests.sendPort);
  final cache = <String, RegExp>{};
  requests.listen((m) {
    final l = m! as List<Object?>;
    final reply = l[0]! as SendPort;
    try {
      final key = '${l[3]}${l[4]}${l[5]}${l[6]}:${l[2]}';
      final re = cache[key] ??= RegExp(
        l[2]! as String,
        multiLine: l[3]! as bool,
        caseSensitive: l[4]! as bool,
        unicode: l[5]! as bool,
        dotAll: l[6]! as bool,
      );
      if (cache.length > 1000) cache.clear();
      final input = l[7]! as String;
      if (l[1] == _hasMatch) {
        reply.send([_answer, re.hasMatch(input)]);
      } else {
        final replacement = l[8]! as String;
        final maxLength = l[9]! as int;
        if (maxLength > 0) {
          // The length of the result made so far, as Java's
          // replaceAllWithLimit counts it: past the limit, it stops.
          var made = 0;
          var position = 0;
          for (final match in re.allMatches(input)) {
            made += match.start - position + replacement.length;
            position = match.end;
            if (made > maxLength) {
              reply.send([_tooLongAnswer]);
              return;
            }
          }
          if (made + input.length - position > maxLength) {
            reply.send([_tooLongAnswer]);
            return;
          }
        }
        reply.send([_answer, input.replaceAll(re, replacement)]);
      }
    } on FormatException catch (e) {
      reply.send([_formatError, e.message]);
    }
  });
}
