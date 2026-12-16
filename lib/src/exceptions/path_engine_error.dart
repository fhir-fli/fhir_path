import 'package:fhir_path/src/internal.dart';

/// An error that occurs during FHIRPath evaluation.
class PathEngineError implements Error {
  /// Constructs a new [PathEngineError].
  PathEngineError(
    String this.message, {
    this.location,
    this.expression,
    this.id,
    Error? this.cause,
    this.stackTrace,
  });

  /// The error message.
  final String? message;

  /// The cause of the error.
  final Object? cause;

  /// The stack trace at the time of the error.
  @override
  final StackTrace? stackTrace;

  /// The location in the FHIRPath where the error occurred.
  final SourceLocation? location;

  /// The FHIRPath expression being evaluated when the error occurred.
  final String? expression;

  /// Optional identifier for the error.
  final String? id;

  /// Returns a string representation of the location and expression.
  static String rep(SourceLocation? loc, String? expr) {
    if (loc != null) {
      if (loc.line == 1) {
        return ' (@char ${loc.column})';
      } else {
        return ' (@line ${loc.line} char ${loc.column})';
      }
    } else if (expr == null || expr.isEmpty) {
      // As org.hl7.fhir.core 7.0.10 PathEngineException.rep writes it:
      // the expression is added only when there is none to add
      // (Utilities.noString), so a message with an expression and no
      // place ends with neither.
      return ' (@~$expr)';
    } else {
      return '';
    }
  }

  @override
  String toString() {
    final buffer = StringBuffer('PathEngineError:\n');
    if (message != null) {
      buffer.writeln('Message: $message');
    }
    if (location != null) {
      buffer.writeln('Location: ${rep(location, expression)}');
    }
    if (id != null) {
      buffer.writeln('ID: $id');
    }
    if (cause != null) {
      buffer.writeln('Cause: $cause');
    }
    if (stackTrace != null) {
      buffer.writeln('StackTrace:\n$stackTrace');
    }
    return buffer.toString();
  }
}
