/// CodeInValueSetResult
class CodeInValueSetResult {
  /// Create a new code in value set result
  CodeInValueSetResult({
    required this.errors,
    required this.warnings,
    this.undecided = false,
  });

  /// Whether no coding was found in the value set and, for at least one,
  /// the checker couldn't decide (a code system it needs isn't available).
  final bool undecided;

  /// The errors
  final List<String> errors;

  /// The warnings
  final List<String> warnings;
}

/// Extension for WorkerContext to handle ValueSet expansion
