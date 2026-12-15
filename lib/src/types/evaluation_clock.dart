import 'dart:async';

/// The one instant an evaluation reads. FHIRPath N1 (hl7.org/fhirpath/N1,
/// read 2026-12-14), 5.10 Utility functions, verbatim: "now() should
/// always return the same DateTime in a given expression, timeOfDay()
/// should always return the same Time in a given expression, and today()
/// should always return the same Date in a given expression."
///
/// The same instant gives the common offset at which a date-time with no
/// offset is read (N1 6.1, verbatim: "both values are converted to a
/// common timezone offset. The timezone offset to use is an implementation
/// decision. In the simplest case, it's the timezone offset of the local
/// server."), so one evaluation reads every such value at one offset, the
/// one now() carries.
///
/// Kept in a [Zone] value, so it reaches comparisons made without an
/// execution context (equality inside distinct() and union).
abstract final class EvaluationClock {
  static const Symbol _key = #fhirPathEvaluationNow;

  /// The evaluation's instant; outside an evaluation, the machine clock.
  static DateTime now() => (Zone.current[_key] as DateTime?) ?? DateTime.now();

  /// The common offset, in seconds: the machine zone's offset at [now].
  static int offsetSeconds() => now().timeZoneOffset.inSeconds;

  /// Runs [body] with one instant. An evaluation started inside another
  /// (a nested evaluate() from a host callback) keeps the outer instant.
  static Future<T> run<T>(Future<T> Function() body) {
    if (Zone.current[_key] != null) return body();
    return runZoned(body, zoneValues: {_key: DateTime.now()});
  }
}
