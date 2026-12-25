/// Why a terminology operation could not answer. Was a FHIR code type in the
/// per-version bindings (TerminologyServiceErrorClass extends FhirCodeEnum,
/// with a generated copyWith); it is never serialised as FHIR, so a Dart
/// enum says the same thing.
enum TerminologyServiceErrorClass {
  /// Unknown error type.
  unknown,

  /// No terminology service is available.
  noservice,

  /// The server failed.
  serverError,

  /// The value set is unsupported.
  valueSetUnsupported,

  /// The code system is unsupported.
  codeSystemUnsupported,

  /// The operation is blocked by the validation options.
  blockedByOptions,

  // The rest of HL7 Java's TerminologyServiceErrorClass (org.hl7.fhir.r5
  // terminologies/utilities, read 2026-12-25).

  /// The code system version is unsupported.
  codeSystemUnsupportedVersion,

  /// The terminology service failed internally.
  internalError,

  /// A business rule refused the operation.
  businessRule,

  /// The operation would cost too much.
  tooCostly,

  /// The operation is still processing.
  processing,

  /// The value set is not known.
  valueSetUnknown;

  /// Whether the error is the infrastructure's, not the code's.
  bool isInfrastructure() =>
      this == noservice || this == serverError || this == valueSetUnsupported;
}
