// ignore_for_file: public_member_api_docs

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/internal.dart';

/// Context object holding shared state and utilities for FHIRPath engine.
///
/// This class encapsulates all the state that is shared across operations,
/// functions, and utilities, making it easier to compose these components.
class FhirPathContext {
  /// Constructor
  FhirPathContext(this.worker, [this.hostServices])
      : terminologyServiceOptions = ValidationOptions.defaults(),
        factory = worker.valueFactory;

  /// Helper for creating test contexts.
  factory FhirPathContext.forTesting({IWorkerContext? worker}) {
    if (worker == null) {
      throw ArgumentError('IWorkerContext required');
    }
    return FhirPathContext(worker);
  }

  /// Core dependencies
  final IWorkerContext worker;
  final IEvaluationContext? hostServices;
  final ValidationOptions terminologyServiceOptions;

  /// Factory for the FHIR-typed values produced as evaluation results. The
  /// engine constructs every result through this rather than naming concrete
  /// FHIR value classes, so the value model can be swapped at the binding.
  final IFhirValueFactory factory;

  /// Type information (populated during initialization)
  final Set<String> primitiveTypes = {};
  final List<String> allTypeNames = [];

  /// Logging
  final StringBuffer fpLog = StringBuffer();

  /// Configuration flags
  bool legacyMode = false;
  bool allowPolymorphicNames = true;
  bool doImplicitStringConversion = false;
  bool liquidMode = false;
  bool doNotEnforceAsSingletonRule = false;
  bool doNotEnforceAsCaseSensitive = false;
  bool allowDoubleQuotes = false;

  /// The longest an evaluation can take, in milliseconds (0 or less: no
  /// limit). org.hl7.fhir.core 7.0.10 FHIRPathEngine.maxExecutionMillis,
  /// MAX_EXECUTION_MILLIS unless set.
  int maxExecutionMillis = ExecutionLimits.defaultMaxMillis;

  /// The biggest collection an evaluation can make (0 or less: no limit);
  /// Java's ExecutionLimits.DEFAULT_MAX_ITEMS.
  int maxItems = ExecutionLimits.defaultMaxItems;

  /// The longest string an evaluation can make (0 or less: no limit);
  /// Java's ExecutionLimits.DEFAULT_MAX_STRING_LENGTH.
  int maxStringLength = ExecutionLimits.defaultMaxStringLength;

  /// How long one regular expression may run, in milliseconds: Java's
  /// FHIRPathEngine.regexTimeoutMillis (500) and RegexTimeout's default.
  int regexTimeoutMillis = 500;

  /// A fresh budget for one evaluation (Java's makeExecutionLimits()).
  ExecutionLimits makeExecutionLimits() => ExecutionLimits(
        maxMillis: maxExecutionMillis,
        maxItems: maxItems,
        maxStringLength: maxStringLength,
      );

  /// Checks the evaluation's budget: the time, counting [work] units, and
  /// the size of [list], a collection being made (Java's
  /// FHIRPathEngine.checkLimits). Outside an evaluation there is no budget.
  ///
  /// [limits] is the evaluation's budget where the caller has it (from its
  /// execution context); otherwise it is read from the zone.
  void checkLimits(
    ExpressionNode? exp,
    List<Object?>? list, {
    int work = 1,
    ExecutionLimits? limits,
  }) {
    limits ??= ExecutionLimits.current;
    if (limits == null) return;
    if (limits.isOutOfTime(work)) {
      throw limitException(
        exp,
        'FHIRPATH_TIMEOUT',
        "it didn't finish within ${limits.maxSeconds()} seconds",
      );
    }
    if (list != null && limits.isTooManyItems(list.length)) {
      throw limitException(
        exp,
        'FHIRPATH_TOO_MANY_ITEMS',
        'it made a collection of more than ${limits.maxItems} items',
      );
    }
  }

  /// As [checkLimits], but reads the clock now: before a step that may
  /// itself take a while (Java's checkLimitsNow).
  void checkLimitsNow(ExpressionNode? exp, {ExecutionLimits? limits}) {
    limits ??= ExecutionLimits.current;
    if (limits == null) return;
    if (limits.isOutOfTimeNow()) {
      throw limitException(
        exp,
        'FHIRPATH_TIMEOUT',
        "it didn't finish within ${limits.maxSeconds()} seconds",
      );
    }
  }

  /// Checks the length of a string about to be made (Java's checkLength:
  /// `+`, `&`, replace(), join() can each double a string).
  void checkLength(ExpressionNode? exp, int length) {
    final limits = ExecutionLimits.current;
    if (limits == null || !limits.isTooLong(length)) return;
    throw stringTooLong(exp, limits.maxStringLength);
  }

  /// The strings a function made must not be too long (Java's
  /// checkLengths).
  List<FhirNode> checkLengths(ExpressionNode? exp, List<FhirNode> result) {
    for (final b in result) {
      final v = b.primitiveValue;
      if (v != null) checkLength(exp, v.length);
    }
    return result;
  }

  /// Java's FHIRPATH_STRING_TOO_LONG.
  PathEngineException stringTooLong(ExpressionNode? exp, int max) =>
      limitException(
        exp,
        'FHIRPATH_STRING_TOO_LONG',
        'it made a string of more than $max characters',
      );

  /// An error for a limit, worded as org.hl7.fhir.core 7.0.10
  /// Messages.properties words [key].
  PathEngineException limitException(
    ExpressionNode? exp,
    String key,
    String what,
  ) =>
      PathEngineException(
        'Error evaluating FHIRPath expression: $what',
        location: exp?.start,
        expression: exp?.toString(),
        id: key,
      );

  /// Runtime state
  String? location; // For error messages

  /// Constants
  // ignore: non_constant_identifier_names
  final NS_SYSTEM_TYPE = 'http://hl7.org/fhirpath/System.';
  // ignore: non_constant_identifier_names
  final FHIR_TYPES_STRING = [
    'string',
    'uri',
    'code',
    'oid',
    'id',
    'uuid',
    'sid',
    'markdown',
    'base64Binary',
    'canonical',
    'url',
    // Java's FHIR_TYPES_STRING has xhtml too (FHIRPathEngine line 3277),
    // and the core xhtml definition types its value
    // http://hl7.org/fhirpath/System.String (StructureDefinition-xhtml,
    // hl7.fhir.r4b.core 4.3.0 and hl7.fhir.r5.core 5.0.0).
    'xhtml',
  ];

  /// Initialize type information from the worker's neutral type queries.
  ///
  /// This must be called after construction and before use.
  Future<void> initialize() async {
    allTypeNames.addAll(await worker.specializedTypeNames());
    primitiveTypes.addAll(await worker.primitiveTypeNames());
    // Java 7.0.10 FHIRPathEngine.initFlags relaxes only the singleton rule
    // before R5; type names stay case-sensitive in every version (its
    // fhirPathTypesCaseInsensitive is off unless a caller sets it).
    if (!VersionUtilities.isR5VerOrLater(worker.getVersion())) {
      doNotEnforceAsSingletonRule = true;
    }
  }

  /// Create an exception with formatted message.
  ///
  /// Uses [worker] to format the message and includes [location] if set.
  PathEngineException makeException(
    ExpressionNode? holder,
    String constName,
    List<Object> args,
  ) {
    var fmt = worker.formatMessage(constName, args);
    if (location != null) {
      fmt = '$fmt ${worker.formatMessage('FHIRPATH_LOCATION', [location])}';
    }
    if (holder != null) {
      return PathEngineException(
        fmt,
        location: holder.start,
        expression: holder.toString(),
      );
    } else {
      return PathEngineException(fmt);
    }
  }

  /// Create an exception with pluralized formatted message.
  PathEngineException makeExceptionPlural(
    int num,
    ExpressionNode? holder,
    String constName,
    List<Object> args,
  ) {
    var fmt = worker.formatMessagePlural(num, constName, args);
    if (location != null) {
      fmt = '$fmt ${worker.formatMessage('FHIRPATH_LOCATION', [location])}';
    }
    if (holder != null) {
      return PathEngineException(
        fmt,
        location: holder.start,
        expression: holder.toString(),
      );
    } else {
      return PathEngineException(fmt);
    }
  }
}
