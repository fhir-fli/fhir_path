import 'dart:collection';

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';

/// Checks codes against a ValueSet, and against the CodeSystems the worker
/// context can reach, reading every resource by element name.
class ValueSetChecker {
  /// A checker for [valueSet] (a ValueSet node, or null to check codes
  /// against their code systems only).
  ValueSetChecker({
    required this.context,
    required this.options,
    this.valueSet,
    this.localContext,
  }) {
    if (localContext != null) analyseValueSet();
  }

  /// The ValueSet node to check against.
  final FhirNode? valueSet;

  /// The worker context.
  final FhirWorkerContext context;

  /// The validation options.
  final ValidationOptions options;

  /// Resources the value set may refer to by contained reference.
  final ValidationContextCarrier? localContext;

  /// CodeSystems found contained in the local context.
  final List<FhirNode> localSystems = [];

  /// Checkers for value sets this one includes.
  final Map<String, ValueSetChecker> inner = HashMap();

  /// Finds the contained code systems the compose refers to.
  void analyseValueSet() {
    final compose = valueSet?.getChildByName('compose');
    if (compose == null) return;
    compose.getChildrenByName('include').forEach(analyseComponent);
    compose.getChildrenByName('exclude').forEach(analyseComponent);
  }

  /// Validates [code] (a CodeableConcept) against the code systems and,
  /// when there is one, the value set.
  Future<ValidationResult> validateCode(ConceptValue code) async {
    final errors = <String>[];
    final warnings = <String>[];

    // The display the code system gives this code, carried out with the
    // answer. The per-coding validation below already resolves it; dropping it
    // here is what made `Coding.memberOf` correct and left every other caller
    // of validateCodeWithCoding (the mapping engine among them) with codes
    // that had lost their display.
    String? display;

    if (!options.membershipOnly) {
      for (final coding in code.coding) {
        if (coding.system == null) {
          warnings.add('Coding has no system, cannot validate');
        }
        final cs = await resolveCodeSystem(coding.system);
        ValidationResult res;
        if (_content(cs) != 'complete') {
          res = await context.validateCodeWithCoding(
            options.withNoClient(),
            coding,
            null,
          );
        } else {
          if (cs == null) {
            return ValidationResult.error(message: 'Code system not found');
          }
          res = validateCodeAgainstCodeSystem(coding, cs);
        }
        if (!res.isOk) {
          errors.add(res.message ?? 'Unknown error');
        } else {
          display ??= res.display;
          if (res.message != null) warnings.add(res.message!);
        }
      }
    }

    var undecided = false;
    if (valueSet != null) {
      final result = await _validateCodeInValueSet(code, warnings);
      if (result.errors.isNotEmpty) errors.insertAll(0, result.errors);
      if (result.warnings.isNotEmpty) warnings.insertAll(0, result.warnings);
      undecided = result.undecided;
    }

    if (errors.isNotEmpty) {
      // HL7 Java's ValueSetValidator answers a code it can't check for want
      // of the code system with CODESYSTEM_UNSUPPORTED.
      return ValidationResult.error(
        message: errors.join(', '),
        errorClass: undecided
            ? TerminologyServiceErrorClass.codeSystemUnsupported
            : null,
      );
    } else if (warnings.isNotEmpty) {
      return ValidationResult(
        severity: ValidationSeverity.warning,
        message: warnings.join(', '),
      )..display = display;
    } else {
      return ValidationResult(severity: ValidationSeverity.information)
        ..display = display;
    }
  }

  static String? _content(FhirNode? cs) =>
      cs?.getChildByName('content')?.primitiveValue;

  /// The CodeSystem for [system]: a contained one first, then the context's.
  Future<FhirNode?> resolveCodeSystem(String? system) async {
    if (system == null) return null;
    for (final cs in localSystems) {
      if (cs.getChildByName('url')?.primitiveValue == system) return cs;
    }
    return context.fetchCodeSystem(system);
  }

  /// Notes a contained CodeSystem that an include's system extension names.
  void analyseComponent(FhirNode component) {
    final system = component.getChildByName('system');
    if (system == null) return;
    for (final ext in system.getChildrenByName('extension')) {
      if (ext.getChildByName('url')?.primitiveValue !=
          'http://hl7.org/fhir/StructureDefinition/valueSet-system') {
        continue;
      }
      final ref = ext.getChildByName('value')?.primitiveValue;
      if (ref == null) continue;
      if (!ref.startsWith('#')) {
        throw UnsupportedError(
          'External references are not supported yet: $ref',
        );
      }
      final id = ref.substring(1);
      for (final resource in localContext?.resources ?? const <FhirNode>[]) {
        for (final contained in resource.getChildrenByName('contained')) {
          if (contained.fhirType == 'CodeSystem' &&
              contained.getChildByName('id')?.primitiveValue == id) {
            localSystems.add(contained);
          }
        }
      }
    }
  }

  /// Validates [coding] against the complete CodeSystem [cs].
  ValidationResult validateCodeAgainstCodeSystem(
    CodingValue coding,
    FhirNode cs,
  ) {
    if (_content(cs) != 'complete') {
      return ValidationResult(
        severity: ValidationSeverity.warning,
        message: 'Code system is incomplete: '
            '${cs.getChildByName('url')?.primitiveValue}',
      );
    }
    final concept = findCodeInConceptList(
      cs.getChildrenByName('concept'),
      coding.code ?? '',
    );
    if (concept == null) {
      return ValidationResult.error(
        message: 'Code not found in code system: ${coding.code}',
      );
    }
    final definition = ConceptDefinition.fromNode(concept);
    return ValidationResult.success(
      system: coding.system,
      definition: definition,
    )..display = coding.display ?? definition.display;
  }

  /// The concept with [code] in [concepts] or any nested concept, or null.
  FhirNode? findCodeInConceptList(List<FhirNode> concepts, String code) {
    for (final concept in concepts) {
      if (concept.getChildByName('code')?.primitiveValue == code) {
        return concept;
      }
      final sub =
          findCodeInConceptList(concept.getChildrenByName('concept'), code);
      if (sub != null) return sub;
    }
    return null;
  }

  /// Whether [code] is in the value set: it is when any of its codings is
  /// (FHIR's memberOf, hl7.org/fhir/R4B/fhirpath.html, read 2026-12-25:
  /// "returns true if any code in the concept is a member of the given
  /// valueset", as HL7 Java's ValueSetValidator checks a CodeableConcept
  /// coding by coding; a concept with no codings, text only, is not).
  /// Until 0.16.6 a coding that wasn't in the value set made the whole
  /// concept fail even when another coding was in it. When no coding is in
  /// it and the checker couldn't decide for one (a code system it needs
  /// isn't available), the answer is undecided, not no.
  Future<CodeInValueSetResult> _validateCodeInValueSet(
    ConceptValue code,
    List<String> warnings,
  ) async {
    if (code.coding.isEmpty) {
      return CodeInValueSetResult(
        errors: const ['No coding to check in the value set'],
        warnings: warnings,
      );
    }
    final errors = <String>[];
    var undecided = false;
    for (final coding in code.coding) {
      final matched =
          await codeInValueSet(coding.system, coding.code, warnings);
      if (matched ?? false) {
        return CodeInValueSetResult(errors: const [], warnings: warnings);
      }
      if (matched == null) {
        undecided = true;
        errors.add('Unable to validate ${coding.code} in value set');
      } else {
        errors.add('Code ${coding.code} not in value set');
      }
    }
    return CodeInValueSetResult(
      errors: errors,
      warnings: warnings,
      undecided: undecided,
    );
  }

  /// Whether [system]#[code] is in the value set: true, false, or null when
  /// the value set cannot say (a code system it needs is not available).
  Future<bool?> codeInValueSet(
    String? system,
    String? code,
    List<String>? warnings,
  ) async {
    final vs = valueSet;
    if (vs == null) return false;
    final expansion = vs.getChildByName('expansion');
    if (expansion != null) {
      return _inContains(expansion.getChildrenByName('contains'), system, code);
    }
    final compose = vs.getChildByName('compose');
    if (compose != null) {
      // An exclude removes a code the includes brought in: ValueSet.compose
      // .exclude, "Exclude one or more codes from the value set based on
      // code system filters and/or other value sets" (quoted from
      // hl7.org/fhir/R4B/valueset-definitions.html, fetched 2026-10-03). The
      // typed port returned true on the first include match before reading
      // any exclude, so an excluded code was a member.
      bool? included = false;
      for (final include in compose.getChildrenByName('include')) {
        final match = await _inComponent(include, system, code);
        if (match ?? false) {
          included = true;
          break;
        }
        if (match == null) included = null;
      }
      if (included == false) return false;
      for (final exclude in compose.getChildrenByName('exclude')) {
        final match = await _inComponent(exclude, system, code);
        if (match ?? false) return false;
        // An exclude that can't be decided leaves a yes or a "can't tell"
        // as it is, as HL7 Java ValueSetValidator.codeInValueSet does
        // (master 2026-12-25: "if (nok == null && result != null && result
        // == false) result = null"). Java also turns a no into null there;
        // this engine doesn't: a code no include admits can't become a
        // member through an exclude, so no is already the answer (and has
        // returned above).
      }
      return included;
    }
    return false;
  }

  /// Whether [system]#[code] meets one include or exclude [component],
  /// after HL7's ValueSetValidator.inComponent (hapifhir/org.hl7.fhir.core
  /// 89a4df6d, read 2026-12-08): the code must be in every value set the
  /// component imports, from the component's system, meet every filter,
  /// and be one of the listed concepts when there are any. R4B
  /// ValueSet.compose.include (StructureDefinition-ValueSet.json): "If one
  /// or more filters are listed, all of the filters must apply. If one or
  /// more value sets are listed, the codes must be in all the value sets."
  /// Null when it cannot say: a code system or value set it needs is not
  /// available, or a filter it cannot evaluate.
  Future<bool?> _inComponent(
    FhirNode component,
    String? system,
    String? code,
  ) async {
    for (final import in component.getChildrenByName('valueSet')) {
      final url = import.primitiveValue;
      if (url == null) return null;
      final inImport = await _inImport(url, system, code);
      if (inImport != true) return inImport;
    }
    final componentSystem = component.getChildByName('system')?.primitiveValue;
    if (componentSystem == null) {
      // Only value sets: the code is in every one of them (vsd-1 makes a
      // component with neither invalid, and it admits nothing).
      return component.getChildrenByName('valueSet').isNotEmpty;
    }
    if (system == null || system != componentSystem) return false;
    if (code == null) return null;
    final concepts = component.getChildrenByName('concept');
    bool listed(String c) => concepts.any(
          (concept) => concept.getChildByName('code')?.primitiveValue == c,
        );
    // A listed concept matches regardless of case when the code system
    // isn't case sensitive (HL7 Java ValueSetValidator.inComponent,
    // master 2026-12-25: "(!cs.getCaseSensitive() &&
    // cc.getCode().equalsIgnoreCase(code))"; CodeSystem.caseSensitive,
    // which HL7 reads as false when missing).
    bool listedIgnoringCase(String c) {
      final lower = c.toLowerCase();
      return concepts.any(
        (concept) =>
            concept.getChildByName('code')?.primitiveValue?.toLowerCase() ==
            lower,
      );
    }

    final codeSystem = await resolveCodeSystem(componentSystem);
    final content = _content(codeSystem);
    if (codeSystem == null ||
        (content != 'complete' && content != 'fragment')) {
      // The listed codes are taken at face value: an include that lists its
      // concepts and has no filter admits those and nothing else, so a code
      // it doesn't list is not in it. R4B ValueSet.compose.include.concept
      // (StructureDefinition-ValueSet.json, hl7.fhir.r4b.core#4.3.0):
      // "Specifies a concept to be included or excluded."; and
      // ValueSet.compose.include.system, comment: "If there are no codes or
      // filters, the entire code system is included." A whole system or a
      // filter needs the code system: unknown without it. (HL7 Java's
      // ValueSetValidator, with no server, answers CODESYSTEM_UNSUPPORTED for
      // both listed and unlisted codes.) A code system that is here but
      // holds no content still says whether its codes are case sensitive,
      // and listed codes match as they do against a complete one (below).
      final caseSensitive = codeSystem == null ||
          codeSystem.getChildByName('caseSensitive')?.primitiveValue == 'true';
      if (listed(code) || (!caseSensitive && listedIgnoringCase(code))) {
        return true;
      }
      final enumerated =
          concepts.isNotEmpty && component.getChildrenByName('filter').isEmpty;
      return enumerated ? false : null;
    }
    final index = ConceptIndex(codeSystem);
    final own = index.find(code);
    for (final filter in component.getChildrenByName('filter')) {
      final meets = codeInFilter(index, filter, code);
      if (meets != true) return meets;
    }
    if (own == null) return false;
    return concepts.isEmpty ||
        listed(own) ||
        listed(code) ||
        (!index.caseSensitive && listedIgnoringCase(code));
  }

  /// Whether [system]#[code] is in the value set at [url], imported by a
  /// component; null when it is not available or imports itself.
  Future<bool?> _inImport(String url, String? system, String? code) async {
    if (_importing.contains(url)) return null;
    final vs = await context.fetchResource(uri: url, type: 'ValueSet');
    if (vs == null) return null;
    final checker = ValueSetChecker(
      context: context,
      options: options,
      valueSet: vs,
    ).._importing.addAll({..._importing, url});
    return checker.codeInValueSet(system, code, null);
  }

  /// The value sets being imported on the way to this one.
  final Set<String> _importing = {};

  bool _inContains(List<FhirNode> items, String? system, String? code) {
    for (final item in items) {
      if (item.getChildByName('system')?.primitiveValue == system &&
          item.getChildByName('code')?.primitiveValue == code) {
        return true;
      }
      if (_inContains(item.getChildrenByName('contains'), system, code)) {
        return true;
      }
    }
    return false;
  }
}
