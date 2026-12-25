import 'dart:collection';

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/internal.dart';
import 'package:fhir_path/src/validation/terminology_service_error_class.dart';
import 'package:fhir_path/src/validation/validation_result.dart';

/// Functions for FHIR documents: section(), entry(), entryIn(), resources(),
/// resourcesIn(), sameSubject(), hasCoding(), isKnown() and hasData().
///
/// They are not part of FHIRPath, nor of the FHIR specification's additional
/// FHIRPath functions. They are an extension of the HL7 Java reference
/// implementation, written "for clinical profiles of IPS documents", and work
/// on any document. This is a port of
/// org.hl7.fhir.core master org.hl7.fhir.r5/src/main/java/org/hl7/fhir/r5/
/// fhirpath/DocumentFunctions.java (read 2026-12-25), and the definitions are
/// that file's class comment and the `notes` of the documentFunctions group
/// (mode="custom") of fhir-test-cases tests-fhir-r4b.xml, as fetched
/// 2026-12-19:
///
/// - section(system, code [, min, max]): on documents (Bundles) or
///   Compositions (a document's Composition is its first Composition entry),
///   the Composition's sections, nested ones too, whose code has a coding
///   that matches system and code. min and max default to 1 and 1.
/// - entry(system, code [, min, max]): on sections, their entries (resolved
///   in the document) whose code has a coding that matches system and code.
///   min and max default to 0 and *.
/// - entryIn(valueSet [, min, max]): as entry(), with a code in the value
///   set. Empty if valueSet is empty.
/// - resources(system, code [, type]): on documents, or anything in one,
///   every resource in the document whose code has a coding that matches
///   system and code (and of that type, unless type is empty or not given).
/// - resourcesIn(valueSet [, type]): as resources(), with a code in the
///   value set. Empty if valueSet is empty.
/// - sameSubject([other]), isKnown(), hasData(), hasCoding(): see each.
///
/// A coding matches a system and code as in hasCoding(): a string must match
/// precisely, and one that is empty is ignored. min and max are both given,
/// or neither; max may be '*'. An empty one takes the default. A parameter
/// (other than sameSubject's other) is a single value, or empty: one that is
/// more than one makes the result empty. When the number found for an input
/// item is outside min..max, that item adds nothing (not an error). A
/// resource's code is its code, vaccineCode or medication (a
/// CodeableConcept, or a CodeableReference's concept; a medication given by
/// reference isn't followed).
///
/// References in sections are resolved in the document the evaluation is on
/// (the root resource, or else the focus resource, when it's a Bundle), as
/// the HL7 validator resolves references in a Bundle
/// (BaseValidator.resolveInBundle): absolute by fullUrl, relative (Type/id)
/// against the base of the Composition's fullUrl when that is a RESTful URL
/// (and before R4, by type and id), and '#id' as a resource contained in the
/// Composition. A reference that doesn't resolve in the document is left
/// out. Only without a document (a Composition on its own) is a reference
/// passed to the host's resolveReference().
///
/// One instance serves one function call, so the indexes it builds (the
/// sections of a Composition, the entries of a Bundle) are built once per
/// call, as in Java.
class DocumentFunctions {
  /// The functions for one call of one of them, at [exp].
  DocumentFunctions(
    this.engine,
    this.fpContext,
    this.execContext,
    this.exp,
  );

  /// The engine running the expression.
  final FHIRPathEngine engine;

  /// The engine's context: worker, host, limits.
  final FhirPathContext fpContext;

  /// The evaluation the call is in: its root and focus resources.
  final ExecutionContext execContext;

  /// The call, for errors and limits.
  final ExpressionNode exp;

  static const List<String> _codeElements = [
    'code',
    'vaccineCode',
    'medication',
  ];

  static const String _listEmptyReason =
      'http://terminology.hl7.org/CodeSystem/list-empty-reason';

  FhirNode? get _root => execContext.rootResource;
  FhirNode? get _focusResource => execContext.focusResource;

  // The run's limits: [_check] in every loop, [_checkNow] before each call
  // to the host or the terminology services (Java's check and checkNow).
  void _check() => fpContext.checkLimits(exp, null, limits: execContext.limits);
  void _checkNow() => fpContext.checkLimitsNow(exp, limits: execContext.limits);

  // --- identity -----------------------------------------------------------

  /// Java keys these by object identity (IdentityHashMap). A JSON content
  /// tree makes a new wrapper on every step, around the same map, so for one
  /// of those the map is the identity.
  static Object _identity(FhirNode node) =>
      node is JsonNode ? (node.value ?? node) : node;

  static bool _same(FhirNode? a, FhirNode? b) =>
      a != null && b != null && identical(_identity(a), _identity(b));

  // --- parameters ---------------------------------------------------------

  /// Whether any parameter value has more than one item: the parameters
  /// (other than sameSubject's) are each a single value, or empty, and one
  /// that is more makes the function's result empty.
  static bool anyCollection(List<List<FhirNode>?> params) =>
      params.any((p) => p != null && p.length > 1);

  static bool _isOmitted(List<FhirNode>? param) =>
      param == null || param.isEmpty;

  /// A parameter's single value as text; null when it is empty or not
  /// given.
  static String? single(List<FhirNode>? param) =>
      param == null || param.length != 1 ? null : param.first.primitiveValue;

  /// min and max: one that is empty, or isn't given, takes the default.
  DocBounds bounds(
    String fn,
    List<FhirNode>? min,
    List<FhirNode>? max,
    DocBounds defaults,
  ) {
    final smin = _isOmitted(min) ? '${defaults.min}' : single(min);
    final smax = _isOmitted(max)
        ? (defaults.max < 0 ? '*' : '${defaults.max}')
        : single(max);
    final imin = _nonNegative(smin);
    final imax = smax == '*' ? -1 : _nonNegative(smax);
    if (imin == null || imax == null || (imax >= 0 && imax < imin)) {
      throw fpContext.makeException(
        exp,
        'FHIRPATH_DOC_BOUNDS',
        [fn, '$smin', '$smax'],
      );
    }
    return DocBounds(imin, imax);
  }

  /// The value set url; null when the parameter is empty (and then entryIn()
  /// and resourcesIn() are empty).
  String? valueSet(String fn, List<FhirNode>? param) {
    if (_isOmitted(param)) return null;
    final url = single(param);
    if (!isCanonical(url)) {
      throw fpContext.makeException(exp, 'FHIRPATH_DOC_VALUESET', [fn, '$url']);
    }
    return url;
  }

  /// The type; null (no constraint) when the parameter isn't given, or is
  /// empty.
  String? resourceType(String fn, List<FhirNode>? param) {
    if (_isOmitted(param)) return null;
    final type = single(param);
    if (!isTypeName(type)) {
      throw fpContext.makeException(exp, 'FHIRPATH_DOC_TYPE', [fn, '$type']);
    }
    return type;
  }

  static int? _nonNegative(String? s) {
    if (s == null || s.isEmpty || s.length > 9) return null;
    for (final ch in s.codeUnits) {
      if (ch < 0x30 || ch > 0x39) return null;
    }
    return int.parse(s);
  }

  static bool _isLetter(int ch) =>
      (ch >= 0x41 && ch <= 0x5A) || (ch >= 0x61 && ch <= 0x7A);

  static bool _isDigit(int ch) => ch >= 0x30 && ch <= 0x39;

  /// A canonical URL: scheme:rest, with |version or not, no whitespace.
  /// Letters, digits and whitespace as Java's Character.isLetter,
  /// isLetterOrDigit and isWhitespace read them (DocumentFunctions.
  /// isCanonical).
  static bool isCanonical(String? url) {
    if (url == null || url.length > 320) return false;
    final colon = url.indexOf(':');
    if (colon < 1 || !_javaLetter.hasMatch(url[0])) return false;
    for (var i = 0; i < colon; i++) {
      final ch = url[i];
      if (!(_javaLetterOrDigit.hasMatch(ch) || '+.-'.contains(ch))) {
        return false;
      }
    }
    final bar = url.indexOf('|');
    if (bar >= 0 && (bar == url.length - 1 || url.indexOf('|', bar + 1) >= 0)) {
      return false;
    }
    if (colon == (bar >= 0 ? bar : url.length) - 1) return false;
    return !url.codeUnits.any(_isJavaWhitespace);
  }

  // Java's char-based tests see UTF-16 code units, as these do.
  static final RegExp _javaLetter = RegExp(r'^\p{L}$', unicode: true);
  static final RegExp _javaLetterOrDigit =
      RegExp(r'^[\p{L}\p{Nd}]$', unicode: true);

  /// java.lang.Character.isWhitespace: a Unicode space, line or paragraph
  /// separator other than the no-break spaces (U+00A0, U+2007, U+202F), or
  /// one of U+0009-U+000D and U+001C-U+001F.
  static bool _isJavaWhitespace(int ch) {
    if ((ch >= 0x09 && ch <= 0x0D) || (ch >= 0x1C && ch <= 0x1F)) {
      return true;
    }
    if (ch == 0x00A0 || ch == 0x2007 || ch == 0x202F) return false;
    return ch == 0x20 ||
        ch == 0x1680 ||
        (ch >= 0x2000 && ch <= 0x200A) ||
        ch == 0x2028 ||
        ch == 0x2029 ||
        ch == 0x205F ||
        ch == 0x3000;
  }

  /// A type name: an upper-case letter, then letters, 2 to 64 long.
  static bool isTypeName(String? s) {
    if (s == null || s.length < 2 || s.length > 64) return false;
    final first = s.codeUnitAt(0);
    if (first < 0x41 || first > 0x5A) return false;
    return s.codeUnits.every(_isLetter);
  }

  // --- the functions ------------------------------------------------------

  /// section(system, code [, min, max]).
  List<FhirNode> section(
    List<FhirNode> focus,
    String? system,
    String? code,
    DocBounds bounds,
  ) {
    final result = <FhirNode>[];
    for (final item in focus) {
      _check();
      final comp = _composition(item);
      if (comp == null) continue;
      final found = <FhirNode>[];
      for (final s in _allSections(comp, [])) {
        _check();
        if (_conceptHasCoding(_single(s, 'code'), system, code)) {
          found.add(s);
        }
      }
      if (bounds.within(found.length)) result.addAll(found);
    }
    return result;
  }

  /// entry(system, code [, min, max]).
  Future<List<FhirNode>> entry(
    List<FhirNode> focus,
    String? system,
    String? code,
    DocBounds bounds,
  ) async {
    final result = <FhirNode>[];
    for (final item in focus) {
      _check();
      final entries = await _sectionEntries(item);
      if (entries == null) continue;
      final found = <FhirNode>[];
      for (final r in entries) {
        _check();
        if (_hasCode(r, system, code)) found.add(r);
      }
      if (bounds.within(found.length)) result.addAll(found);
    }
    return result;
  }

  /// entryIn(valueSet [, min, max]).
  Future<List<FhirNode>> entryIn(
    List<FhirNode> focus,
    String fn,
    String? url,
    DocBounds bounds,
  ) async {
    final result = <FhirNode>[];
    if (url == null) return result;
    FhirNode? vs;
    for (final item in focus) {
      _check();
      final entries = await _sectionEntries(item);
      if (entries == null) continue;
      if (vs == null && entries.isNotEmpty) {
        vs = await _findValueSet(fn, url);
      }
      final found = <FhirNode>[];
      for (final r in entries) {
        _check();
        if (await _inValueSet(fn, url, vs!, r)) found.add(r);
      }
      if (bounds.within(found.length)) result.addAll(found);
    }
    return result;
  }

  /// resources(system, code [, type]).
  List<FhirNode> resources(
    List<FhirNode> focus,
    String? system,
    String? code,
    String? type,
  ) {
    final result = <FhirNode>[];
    for (final r in _documentResources(focus, type)) {
      _check();
      if (_hasCode(r, system, code)) result.add(r);
    }
    return result;
  }

  /// resourcesIn(valueSet [, type]).
  Future<List<FhirNode>> resourcesIn(
    List<FhirNode> focus,
    String fn,
    String? url,
    String? type,
  ) async {
    final result = <FhirNode>[];
    if (url == null) return result;
    final candidates = _documentResources(focus, type);
    if (candidates.isNotEmpty) {
      final vs = await _findValueSet(fn, url);
      for (final r in candidates) {
        _check();
        if (await _inValueSet(fn, url, vs, r)) result.add(r);
      }
    }
    return result;
  }

  /// sameSubject([other]): whether the focus resource is about the same
  /// subject as other, or, without other ([other] null), as the Composition
  /// of the document the evaluation is on. other given as empty is not the
  /// same as no other: the result is empty. The subject of a resource is its
  /// subject or its patient. Empty if the focus or other isn't a single
  /// resource, if either has no subject (or more than one), or, without
  /// other, if the evaluation isn't on a document (a Bundle of type document
  /// with a Composition). Otherwise true when the references are identical
  /// strings, when both have one; else when both have an identifier, when
  /// the identifiers' system and value are identical; otherwise false.
  ///
  /// On a section of a Composition it is the section's focus that is
  /// checked: true when the section has no focus; otherwise whether the
  /// focus is the same as the subject of other, or, without other, of the
  /// section's Composition, compared as above (empty when that has no
  /// subject, or more than one).
  bool? sameSubject(List<FhirNode> focus, List<FhirNode>? other) {
    if (focus.length != 1) return null;
    final item = focus.first;
    final comp = _sectionComposition(item);
    if (comp != null) {
      final sectionFocus = _single(item, 'focus');
      if (sectionFocus == null) return true;
      FhirNode? target;
      if (other != null) {
        if (other.length != 1) return null;
        target = _subjectOf(other.first);
      } else {
        target = _subjectOf(comp);
      }
      return target == null ? null : _sameReference(sectionFocus, target);
    }
    FhirNode? o;
    if (other != null) {
      if (other.length != 1) return null;
      o = other.first;
    } else {
      final doc = _document();
      o = doc != null && _primitive(doc, 'type') == 'document'
          ? _composition(doc)
          : null;
    }
    final a = _subjectOf(item);
    final b = o == null ? null : _subjectOf(o);
    if (a == null || b == null) return null;
    return _sameReference(a, b);
  }

  bool _sameReference(FhirNode a, FhirNode b) {
    final refA = _primitive(a, 'reference');
    final refB = _primitive(b, 'reference');
    if (!_isEmpty(refA) && !_isEmpty(refB)) return refA == refB;
    final idA = _single(a, 'identifier');
    final idB = _single(b, 'identifier');
    if (idA != null && idB != null) {
      final valueA = _primitive(idA, 'value');
      return !_isEmpty(valueA) &&
          valueA == _primitive(idB, 'value') &&
          _primitive(idA, 'system') == _primitive(idB, 'system');
    }
    return false;
  }

  /// isKnown(): the input is sections. A section is known when its
  /// emptyReason is missing, or is nil known (list-empty-reason#nilknown).
  /// Any other emptyReason (not asked, withheld, unavailable, closed, one
  /// with only text) is not known, and an item that isn't a section of a
  /// Composition is not known. Empty when the input is empty; otherwise true
  /// when every item is known.
  bool? isKnown(List<FhirNode> focus) {
    if (focus.isEmpty) return null;
    for (final item in focus) {
      _check();
      if (_sectionComposition(item) == null) return false;
      final reason = _single(item, 'emptyReason');
      if (reason != null &&
          !_conceptHasCoding(reason, _listEmptyReason, 'nilknown')) {
        return false;
      }
    }
    return true;
  }

  /// hasData(): the input is sections. A section has its data when it has
  /// an emptyReason (it says why it is empty), or else when it has entries;
  /// an item that isn't a section of a Composition doesn't. Empty when the
  /// input is empty; otherwise true when every item has its data.
  bool? hasData(List<FhirNode> focus) {
    if (focus.isEmpty) return null;
    for (final item in focus) {
      _check();
      if (_sectionComposition(item) == null) return false;
      if (_single(item, 'emptyReason') == null &&
          _children(item, 'entry').isEmpty) {
        return false;
      }
    }
    return true;
  }

  /// hasCoding(system, code [, version]): whether any Coding in the focus
  /// (Codings, and the codings of CodeableConcepts; anything else is passed
  /// over) matches. A parameter that is a string must match the Coding's
  /// system, code or version precisely (so a Coding with no version doesn't
  /// match a version that is given); a parameter that is empty, or the
  /// version when it isn't given, is ignored (null here). Empty when the
  /// focus is empty; otherwise true or false.
  bool? hasCoding(
    List<FhirNode> focus,
    String? system,
    String? code,
    String? version,
  ) {
    if (focus.isEmpty) return null;
    for (final item in focus) {
      _check();
      if (item.fhirType == 'Coding') {
        if (_codingMatches(item, system, code, version)) return true;
      } else if (item.fhirType == 'CodeableConcept') {
        for (final c in _children(item, 'coding')) {
          _check();
          if (_codingMatches(c, system, code, version)) return true;
        }
      }
    }
    return false;
  }

  bool _codingMatches(
    FhirNode coding,
    String? system,
    String? code,
    String? version,
  ) =>
      (system == null || system == _primitive(coding, 'system')) &&
      (code == null || code == _primitive(coding, 'code')) &&
      (version == null || version == _primitive(coding, 'version'));

  /// A resource's subject or patient; null if it has neither, or more than
  /// one (R5+ Composition.subject repeats).
  FhirNode? _subjectOf(FhirNode resource) {
    if (resource.isPrimitive) return null;
    var list = _children(resource, 'subject');
    if (list.isEmpty) list = _children(resource, 'patient');
    return list.length == 1 ? list.first : null;
  }

  static bool _isEmpty(String? s) => s == null || s.isEmpty;

  // --- documents ----------------------------------------------------------

  /// The Composition for an input item: the item itself, or a document's
  /// first Composition entry.
  FhirNode? _composition(FhirNode item) {
    if (item.fhirType == 'Composition') return item;
    if (item.fhirType == 'Bundle') {
      for (final e in _children(item, 'entry')) {
        _check();
        final r = _single(e, 'resource');
        if (r != null && r.fhirType == 'Composition') return r;
      }
    }
    return null;
  }

  /// All the sections, nested ones after their parent.
  List<FhirNode> _allSections(FhirNode parent, List<FhirNode> list) {
    for (final s in _children(parent, 'section')) {
      _check();
      list.add(s);
      _allSections(s, list);
    }
    return list;
  }

  /// The Composition an item is a section of (at any depth): one in the
  /// document the evaluation is on, or the Composition it is on; null when
  /// the item isn't a section of one.
  FhirNode? _sectionComposition(FhirNode item) {
    if (item.isResource || item.isPrimitive) return null;
    final bundle = _document();
    if (bundle != null) {
      for (final e in _children(bundle, 'entry')) {
        _check();
        final r = _single(e, 'resource');
        if (r != null &&
            r.fhirType == 'Composition' &&
            _containsSection(r, item)) {
          return r;
        }
      }
    }
    final root = _root;
    final r =
        root != null && root.fhirType == 'Composition' ? root : _focusResource;
    return r != null && r.fhirType == 'Composition' && _containsSection(r, item)
        ? r
        : null;
  }

  /// The fullUrl of the document entry that has the resource; null if none.
  String? _fullUrl(FhirNode bundle, FhirNode resource) {
    for (final e in _children(bundle, 'entry')) {
      _check();
      if (_same(_single(e, 'resource'), resource)) {
        return _primitive(e, 'fullUrl');
      }
    }
    return null;
  }

  /// The document the evaluation is on.
  FhirNode? _document() {
    final root = _root;
    if (root != null && root.fhirType == 'Bundle') return root;
    final focusResource = _focusResource;
    if (focusResource != null && focusResource.fhirType == 'Bundle') {
      return focusResource;
    }
    return null;
  }

  /// The resources of the documents the inputs are, or are in; each
  /// document once.
  List<FhirNode> _documentResources(List<FhirNode> focus, String? type) {
    final result = <FhirNode>[];
    final seen = HashSet<Object>.identity();
    for (final item in focus) {
      _check();
      final bundle = item.fhirType == 'Bundle' ? item : _document();
      if (bundle != null && seen.add(_identity(bundle))) {
        for (final e in _children(bundle, 'entry')) {
          _check();
          final r = _single(e, 'resource');
          if (r != null && (type == null || type == r.fhirType)) {
            result.add(r);
          }
        }
      }
    }
    return result;
  }

  /// A section's entries, resolved; null if the item can't be a section (a
  /// resource or a primitive). References that can't be resolved are left
  /// out. In a document, references are resolved in the document only, as
  /// the validator does for a document, and are never passed to the host.
  /// Without a document (a Composition on its own) the host's
  /// resolveReference() is used.
  Future<List<FhirNode>?> _sectionEntries(FhirNode section) async {
    if (section.isResource || section.isPrimitive) return null;
    final bundle = _document();
    final comp = _sectionComposition(section);
    final compFullUrl =
        bundle != null && comp != null ? _fullUrl(bundle, comp) : null;
    final result = <FhirNode>[];
    for (final ref in _children(section, 'entry')) {
      _check();
      final reference = _primitive(ref, 'reference');
      if (reference == null || reference.isEmpty) continue;
      FhirNode? res;
      if (reference.startsWith('#')) {
        if (comp != null) {
          final id = reference.substring(1);
          for (final c in _children(comp, 'contained')) {
            _check();
            if (id == _primitive(c, 'id')) {
              res = c;
              break;
            }
          }
        }
      } else if (bundle != null) {
        res = await _inBundle(bundle, reference, comp, compFullUrl);
      } else if (fpContext.hostServices != null) {
        try {
          _checkNow();
          res = fpContext.hostServices!.resolveReference(
            engine,
            execContext.appInfo ?? '',
            reference,
            ref,
          );
        } on Exception catch (_) {
          res = null;
        }
      }
      if (res != null) result.add(res);
    }
    return result;
  }

  // A Composition's sections, nested ones too, by identity.
  final Map<Object, Set<Object>> _sectionsOf = HashMap.identity();
  // A document's entries, indexed for resolving references.
  final Map<Object, _BundleIndex> _bundleIndexes = HashMap.identity();

  bool _containsSection(FhirNode comp, FhirNode section) {
    final sections = _sectionsOf.putIfAbsent(
      _identity(comp),
      () => HashSet<Object>.identity()
        ..addAll(_allSections(comp, []).map(_identity)),
    );
    return sections.contains(_identity(section));
  }

  _BundleIndex _indexOf(FhirNode bundle) =>
      _bundleIndexes.putIfAbsent(_identity(bundle), () {
        final index = _BundleIndex();
        for (final e in _children(bundle, 'entry')) {
          _check();
          final fu = _primitive(e, 'fullUrl');
          index.add(index.byFullUrl, fu, e);
          final r = _single(e, 'resource');
          if (r != null) {
            final id = _primitive(r, 'id');
            if (id != null) {
              index.add(index.byTypeAndId, '${r.fhirType}/$id', e);
            }
            final meta = _single(r, 'meta');
            final versionId =
                meta == null ? null : _primitive(meta, 'versionId');
            if (fu != null && versionId != null) {
              index.add(index.byFullUrl, '$fu/_history/$versionId', e);
            }
          }
        }
        return index;
      });

  /// A reference resolved in a document, as BaseValidator.resolveInBundle
  /// resolves it (less its error reporting), or null:
  /// - a fragment (#...) on the end is set aside;
  /// - an absolute reference is resolved by fullUrl, and by nothing else;
  /// - a relative reference (Type/id) is resolved against the base of the
  ///   referring Composition's fullUrl, when that is a RESTful URL, and
  ///   before R4, by type and id;
  /// - more than one match is no match.
  Future<FhirNode?> _inBundle(
    FhirNode bundle,
    String reference,
    FhirNode? comp,
    String? compFullUrl,
  ) async {
    final index = _indexOf(bundle);
    final hash = reference.indexOf('#');
    final ref = hash >= 0 ? reference.substring(0, hash) : reference;
    if (isAbsoluteUrl(ref)) return _resourceOf(index.byFullUrl[ref]);
    final base = comp == null
        ? null
        : restfulBase(compFullUrl, comp.fhirType, _primitive(comp, 'id'));
    if (base != null) {
      final el = index.byFullUrl['$base$ref'];
      if (el != null && el.isNotEmpty) return _resourceOf(el);
    }
    // BaseValidator: from R4 on, a relative reference doesn't resolve by
    // type and id alone - it needs a RESTful base.
    final slash = ref.indexOf('/');
    if (slash > 0 &&
        !VersionUtilities.isR4Plus(fpContext.worker.getVersion())) {
      final type = ref.substring(0, slash);
      final rest = ref.substring(slash + 1);
      final id =
          rest.contains('/') ? rest.substring(0, rest.indexOf('/')) : rest;
      if (id.isNotEmpty && await _isResourceName(type)) {
        return _resourceOf(index.byTypeAndId['$type/$id']);
      }
    }
    return null;
  }

  Future<bool> _isResourceName(String type) async =>
      isTypeName(type) &&
      await fpContext.worker.isKnownType(type) &&
      await fpContext.worker.isSubtypeOf(type, 'Resource');

  /// The resource of the one entry found; null if none, or more than one.
  FhirNode? _resourceOf(List<FhirNode>? entries) =>
      entries == null || entries.length != 1
          ? null
          : _single(entries.first, 'resource');

  /// org.hl7.fhir.utilities Utilities.isAbsoluteUrl.
  static bool isAbsoluteUrl(String? ref) {
    if (ref == null || !ref.contains(':')) return false;
    final colon = ref.indexOf(':');
    final scheme = ref.substring(0, colon);
    final details = ref.substring(colon + 1);
    final schemeOk = ['http', 'https', 'urn', 'file:'].contains(scheme) ||
        (_isToken(scheme) && scheme == scheme.toLowerCase()) ||
        [
          'urn:iso:',
          'urn:iso-iec:',
          'urn:iso-cie:',
          'urn:iso-astm:',
          'urn:iso-ieee:',
          'urn:iec:',
        ].any(ref.startsWith);
    return schemeOk && details.isNotEmpty && !details.contains(' ');
  }

  /// org.hl7.fhir.utilities Utilities.isToken.
  static bool _isToken(String s) {
    if (s.isEmpty || !_isLetter(s.codeUnitAt(0))) return false;
    for (final ch in s.codeUnits.skip(1)) {
      if (!(_isLetter(ch) || _isDigit(ch) || '_[]'.codeUnits.contains(ch))) {
        return false;
      }
    }
    return true;
  }

  /// The base a relative reference is resolved against: the referring
  /// resource's fullUrl less its own Type/id, when the fullUrl is a RESTful
  /// one ([http(s)://...]Type/id, as BaseValidator's urlRegex). Null if not.
  static String? restfulBase(String? fullUrl, String? type, String? id) {
    if (fullUrl == null || type == null || id == null || !_isRestfulId(id)) {
      return null;
    }
    final own = '$type/$id';
    if (!fullUrl.endsWith(own)) return null;
    final base = fullUrl.substring(0, fullUrl.length - own.length);
    if (base.isEmpty) return base;
    String rest;
    if (base.startsWith('http://')) {
      rest = base.substring(7);
    } else if (base.startsWith('https://')) {
      rest = base.substring(8);
    } else {
      return null;
    }
    if (rest.isNotEmpty && !rest.endsWith('/')) return null;
    for (final ch in rest.codeUnits) {
      if (!(_isLetter(ch) ||
          _isDigit(ch) ||
          r'\.:%$-_/'.codeUnits.contains(ch))) {
        return null;
      }
    }
    return base;
  }

  static bool _isRestfulId(String id) {
    if (id.isEmpty || id.length > 64) return false;
    for (final ch in id.codeUnits) {
      if (!(_isLetter(ch) || _isDigit(ch) || ch == 0x2D || ch == 0x2E)) {
        return false;
      }
    }
    return true;
  }

  // --- codes --------------------------------------------------------------

  /// The code of a resource: its code, vaccineCode or medication (a
  /// CodeableConcept, or a CodeableReference's concept).
  List<FhirNode> _codes(FhirNode resource) {
    final result = <FhirNode>[];
    for (final name in _codeElements) {
      for (final v in _children(resource, name)) {
        _check();
        if (v.fhirType == 'CodeableConcept') {
          result.add(v);
        } else if (v.fhirType == 'CodeableReference') {
          final c = _single(v, 'concept');
          if (c != null) result.add(c);
        }
      }
    }
    return result;
  }

  bool _hasCode(FhirNode resource, String? system, String? code) {
    for (final cc in _codes(resource)) {
      _check();
      if (_conceptHasCoding(cc, system, code)) return true;
    }
    return false;
  }

  /// Whether the concept has a coding that matches system and code, each
  /// null (empty) to match anything.
  bool _conceptHasCoding(FhirNode? concept, String? system, String? code) {
    if (concept == null) return false;
    for (final c in _children(concept, 'coding')) {
      _check();
      if (_codingMatches(c, system, code, null)) return true;
    }
    return false;
  }

  Future<FhirNode> _findValueSet(String fn, String url) async {
    _checkNow();
    final vs = fpContext.hostServices != null
        ? await fpContext.hostServices!
            .resolveValueSet(engine, execContext.appInfo, url)
        : await fpContext.worker.fetchValueSet(url);
    if (vs == null) {
      throw fpContext
          .makeException(exp, 'FHIRPATH_DOC_VALUESET_UNKNOWN', [fn, url]);
    }
    return vs;
  }

  /// Whether any coding of the resource's code is in the value set. The
  /// question is membership, asked as memberOf() asks it (see
  /// FhirPathFunctions.funcMemberOf). A membership the terminology services
  /// can't decide is an error: the documentFunctions notes and Java's class
  /// comment both say "A value set that can't be found, or a membership the
  /// terminology services can't decide, is an error". Java's cantTell counts
  /// an infrastructure error, VALUESET_UNKNOWN, TOO_COSTLY and
  /// INTERNAL_ERROR; this engine's own checker answers a code it can't check
  /// for want of the code system with codeSystemUnsupported (as Java's
  /// ValueSetValidator does), which is undecided too, so it counts here.
  Future<bool> _inValueSet(
    String fn,
    String url,
    FhirNode vs,
    FhirNode resource,
  ) async {
    final options = fpContext.terminologyServiceOptions.withCheckValueSetOnly();
    for (final cc in _codes(resource)) {
      _check();
      if (_children(cc, 'coding').isEmpty) continue;
      _checkNow();
      final vr = await fpContext.worker
          .validateCodeForCodeableConceptValue(options, cc, vs);
      if (vr.isOk) return true;
      if (vr is ValidationResult && _cantTell(vr.errorClass)) {
        throw fpContext.makeException(
          exp,
          'FHIRPATH_DOC_VALUESET_NO_ANSWER',
          [fn, url, vr.message ?? ''],
        );
      }
    }
    return false;
  }

  static bool _cantTell(TerminologyServiceErrorClass? ec) =>
      ec != null &&
      (ec.isInfrastructure() ||
          ec == TerminologyServiceErrorClass.valueSetUnknown ||
          ec == TerminologyServiceErrorClass.tooCostly ||
          ec == TerminologyServiceErrorClass.internalError ||
          ec == TerminologyServiceErrorClass.codeSystemUnsupported);

  // --- access -------------------------------------------------------------

  List<FhirNode> _children(FhirNode item, String name) {
    final result = <FhirNode>[];
    for (final v in item.getChildrenByName(name)) {
      _check();
      result.add(v);
    }
    return result;
  }

  FhirNode? _single(FhirNode item, String name) {
    final list = _children(item, name);
    return list.isEmpty ? null : list.first;
  }

  String? _primitive(FhirNode item, String name) =>
      _single(item, name)?.primitiveValue;
}

/// min and max: min a non-negative integer, max an integer no less than
/// min, or -1 for '*'.
class DocBounds {
  /// [min]..[max]; [max] -1 is no maximum.
  const DocBounds(this.min, this.max);

  /// The fewest.
  final int min;

  /// The most, or -1 for no maximum.
  final int max;

  /// Whether [count] is within the bounds.
  bool within(int count) => count >= min && (max < 0 || count <= max);

  /// 0..*, the default of entry() and entryIn().
  static const DocBounds any = DocBounds(0, -1);

  /// 1..1, the default of section().
  static const DocBounds one = DocBounds(1, 1);
}

class _BundleIndex {
  final Map<String, List<FhirNode>> byFullUrl = {};
  final Map<String, List<FhirNode>> byTypeAndId = {};

  void add(Map<String, List<FhirNode>> map, String? key, FhirNode entry) {
    if (key != null) (map[key] ??= []).add(entry);
  }
}
