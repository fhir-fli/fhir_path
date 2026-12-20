import 'dart:async';

/// A budget for one evaluation of an expression that cannot be trusted: an
/// expression comes from content (an invariant, a questionnaire, a
/// ViewDefinition) and can be written so that it never ends, or so that it
/// makes collections or strings too big for memory.
///
/// A port of org.hl7.fhir.core 7.0.10 `org.hl7.fhir.utilities
/// .ExecutionLimits` (source read from GitHub hapifhir/org.hl7.fhir.core,
/// master, 2026-12-20; the class arrived in commit b48f33a2 of
/// 2026-11-21), with the defaults that class and
/// `FHIRPathEngine.MAX_EXECUTION_MILLIS` give: 60 seconds, 10,000,000 items,
/// 10,000,000 characters. Each limit that is 0 or less is not a limit.
///
/// One budget covers a whole evaluation. It is kept in a [Zone] value, so an
/// evaluation started inside another (a host callback that evaluates)
/// spends the outer budget, as Java's LimitedExecutionContext does, and the
/// checks reach code that has no execution context (equality inside
/// distinct()).
class ExecutionLimits {
  /// A budget; see the class comment for the defaults.
  ExecutionLimits({
    this.maxMillis = defaultMaxMillis,
    this.maxItems = defaultMaxItems,
    this.maxStringLength = defaultMaxStringLength,
  });

  /// Java's `FHIRPathEngine.MAX_EXECUTION_MILLIS`.
  static const int defaultMaxMillis = 60000;

  /// Java's `ExecutionLimits.DEFAULT_MAX_ITEMS`.
  static const int defaultMaxItems = 10000000;

  /// Java's `ExecutionLimits.DEFAULT_MAX_STRING_LENGTH`.
  static const int defaultMaxStringLength = 10000000;

  /// Java's `FHIRPathEngine.MAX_REPEAT_ROUNDS`: each round of repeat() adds
  /// what the expression finds for the items the last round added.
  static const int maxRepeatRounds = 1000;

  /// Java's `ExecutionLimits.WORK_UNITS_PER_CLOCK_READ`: the clock is read
  /// once per this many units of work, so a run is found out of time at
  /// most this many units late.
  static const int workUnitsPerClockRead = 50;

  /// The longest an evaluation can take, in milliseconds.
  final int maxMillis;

  /// The biggest collection an evaluation can make.
  final int maxItems;

  /// The longest string an evaluation can make, in characters.
  final int maxStringLength;

  final Stopwatch _clock = Stopwatch();
  bool _outOfTime = false;
  int _workSinceClockRead = 0;

  static const Symbol _key = #fhirPathExecutionLimits;

  /// The budget of the evaluation running now, or null outside one.
  static ExecutionLimits? get current => Zone.current[_key] as ExecutionLimits?;

  /// Runs [body] with [limits]. An evaluation started inside another keeps
  /// the outer budget.
  static Future<T> run<T>(ExecutionLimits limits, Future<T> Function() body) {
    if (current != null) return body();
    return runZoned(body, zoneValues: {_key: limits});
  }

  /// Whether the evaluation is out of time, counting this call as [work]
  /// units of work (Java's isOutOfTime(long)): one pass of the outer loop
  /// of a pair-wise comparison is as many units as the inner loop compares.
  /// The clock starts the first time this is asked. Once out of time, always
  /// out of time.
  bool isOutOfTime([int work = 1]) {
    if (maxMillis <= 0) return false;
    if (_outOfTime) return true;
    if (!_clock.isRunning) {
      _clock.start();
      return false;
    }
    _workSinceClockRead += work < 1 ? 1 : work;
    if (_workSinceClockRead < workUnitsPerClockRead) return false;
    return _readClock();
  }

  /// As [isOutOfTime], but always reads the clock: before a step that may
  /// itself take a while (Java's isOutOfTimeNow()).
  bool isOutOfTimeNow() {
    if (maxMillis <= 0) return false;
    if (_outOfTime) return true;
    if (!_clock.isRunning) {
      _clock.start();
      return false;
    }
    return _readClock();
  }

  bool _readClock() {
    _workSinceClockRead = 0;
    return _outOfTime = _clock.elapsedMilliseconds > maxMillis;
  }

  /// The time left before the evaluation is out of time, or null when there
  /// is no time limit.
  Duration? get remaining {
    if (maxMillis <= 0) return null;
    final left = maxMillis - _clock.elapsedMilliseconds;
    return Duration(milliseconds: left < 0 ? 0 : left);
  }

  /// Whether a collection of [count] items is too big.
  bool isTooManyItems(int count) => maxItems > 0 && count > maxItems;

  /// Whether a string of [length] characters is too long.
  bool isTooLong(int length) => maxStringLength > 0 && length > maxStringLength;

  /// The time limit in seconds, as the messages say it (Java's
  /// maxSeconds()).
  String maxSeconds() =>
      maxMillis % 1000 == 0 ? '${maxMillis ~/ 1000}' : '${maxMillis / 1000.0}';
}
