import 'package:fhir_node/fhir_node.dart';

/// The concepts of one CodeSystem, by code, with their hierarchy: nested
/// concepts, and the `parent` and `child` properties (R4B
/// codesystem-concept-properties: "parent", "child"). A code system may
/// name its parent property otherwise and mark it by its uri, as the HL7
/// v3 code systems do (`subsumedBy`, uri
/// `http://hl7.org/fhir/concept-properties#parent`); HL7's
/// CodeSystemUtilities.crossLinkCodeSystem finds the parent property by
/// that uri (hapifhir/org.hl7.fhir.core 89a4df6d), and so does this.
class ConceptIndex {
  /// The index of [codeSystem], a CodeSystem node.
  factory ConceptIndex(FhirNode codeSystem) {
    final index = ConceptIndex._(
      codeSystem.getChildByName('caseSensitive')?.primitiveValue == 'true',
    );
    const parentUri = 'http://hl7.org/fhir/concept-properties#parent';
    const childUri = 'http://hl7.org/fhir/concept-properties#child';
    final parentNames = {'parent'};
    final childNames = {'child'};
    for (final property in codeSystem.getChildrenByName('property')) {
      final code = property.getChildByName('code')?.primitiveValue;
      if (code == null) continue;
      switch (property.getChildByName('uri')?.primitiveValue) {
        case parentUri:
          parentNames.add(code);
        case childUri:
          childNames.add(code);
      }
    }
    void walk(List<FhirNode> concepts, String? parent) {
      for (final concept in concepts) {
        final code = concept.getChildByName('code')?.primitiveValue;
        if (code == null) continue;
        index._concepts[code] = concept;
        index._order.add(code);
        if (parent != null) index._link(parent, code);
        for (final property in concept.getChildrenByName('property')) {
          final name = property.getChildByName('code')?.primitiveValue;
          final value = _valueOf(property.getChildByName('value'));
          if (value == null) continue;
          if (parentNames.contains(name)) index._link(value, code);
          if (childNames.contains(name)) index._link(code, value);
        }
        walk(concept.getChildrenByName('concept'), code);
      }
    }

    walk(codeSystem.getChildrenByName('concept'), null);
    return index;
  }

  ConceptIndex._(this.caseSensitive);

  /// Whether the code system's codes are case sensitive (R4B
  /// CodeSystem.caseSensitive; HL7 reads a missing value as false).
  final bool caseSensitive;

  final Map<String, FhirNode> _concepts = {};
  final List<String> _order = [];
  final Map<String, Set<String>> _children = {};
  final Map<String, Set<String>> _parents = {};

  void _link(String parent, String child) {
    _children.putIfAbsent(parent, () => {}).add(child);
    _parents.putIfAbsent(child, () => {}).add(parent);
  }

  /// Every code, in the order the code system lists them.
  List<String> get codes => List.unmodifiable(_order);

  /// [code] as the code system writes it, or null when it has no such code.
  String? find(String code) {
    if (_concepts.containsKey(code)) return code;
    if (caseSensitive) return null;
    final lower = code.toLowerCase();
    for (final c in _order) {
      if (c.toLowerCase() == lower) return c;
    }
    return null;
  }

  /// The concept with [code], or null.
  FhirNode? concept(String code) {
    final found = find(code);
    return found == null ? null : _concepts[found];
  }

  /// Whether [code] is [ancestor] itself or one of its descendants.
  bool isA(String code, String ancestor) {
    final a = find(ancestor);
    final c = find(code);
    if (a == null || c == null) return false;
    if (a == c) return true;
    final seen = <String>{};
    final queue = [...?_parents[c]];
    while (queue.isNotEmpty) {
      final p = queue.removeLast();
      if (p == a) return true;
      if (seen.add(p)) queue.addAll(_parents[p] ?? const {});
    }
    return false;
  }

  /// Whether [code] is a direct child of [parent].
  bool isChildOf(String code, String parent) {
    final p = find(parent);
    final c = find(code);
    return p != null && c != null && (_children[p]?.contains(c) ?? false);
  }

  /// The value of property [name] of [code], as text: a primitive's value,
  /// a Coding's code. Null when the concept has none.
  String? property(String code, String name) {
    for (final property
        in concept(code)?.getChildrenByName('property') ?? const <FhirNode>[]) {
      if (property.getChildByName('code')?.primitiveValue == name) {
        return _valueOf(property.getChildByName('value'));
      }
    }
    return null;
  }

  static String? _valueOf(FhirNode? value) {
    if (value == null) return null;
    if (value.isPrimitive) return value.primitiveValue;
    return value.getChildByName('code')?.primitiveValue;
  }
}

/// Whether [code], a code of [index]'s code system, meets [filter] (a
/// ValueSet.compose.include.filter node); null when the filter cannot be
/// evaluated here (an operator or property this does not know, or no
/// value).
///
/// After HL7's ValueSetValidator.codeInFilter, codeInConceptFilter and
/// codeInPropertyFilter (hapifhir/org.hl7.fhir.core 89a4df6d, read
/// 2026-12-08), with the operators as R4B CodeSystem-filter-operator
/// defines them: is-a "include descendant codes and self", descendent-of
/// "include descendant codes only", is-not-a "does not have an is-a
/// relationship with the provided value", generalizes "include ancestor
/// codes and self".
bool? codeInFilter(ConceptIndex index, FhirNode filter, String code) {
  final property = filter.getChildByName('property')?.primitiveValue;
  final op = filter.getChildByName('op')?.primitiveValue;
  final value = filter.getChildByName('value')?.primitiveValue;
  if (property == null || op == null || value == null) return null;
  final own = index.find(code);
  if (own == null) return false;
  List<String> listed() => [for (final v in value.split(',')) v.trim()];
  bool inList() => listed().any((v) => index.find(v) == own);

  if (property == 'concept') {
    return switch (op) {
      'is-a' => index.isA(own, value),
      'descendent-of' => index.isA(own, value) && index.find(value) != own,
      'is-not-a' => !index.isA(own, value),
      'generalizes' => index.isA(value, own),
      'child-of' => index.isChildOf(own, value),
      'in' => inList(),
      'not-in' => !inList(),
      '=' => own == index.find(value),
      _ => null,
    };
  }
  if (property == 'code') {
    return switch (op) {
      '=' => own == index.find(value),
      'regex' => RegExp('^(?:$value)\$').hasMatch(own),
      'in' => inList(),
      'not-in' => !inList(),
      _ => null,
    };
  }
  final actual = index.property(own, property) ?? _defaultOf(property);
  return switch (op) {
    '=' => actual == value,
    'exists' => (actual != null) == (value.toLowerCase() == 'true'),
    'regex' => actual != null && RegExp('^(?:$value)\$').hasMatch(actual),
    'in' => actual != null && listed().contains(actual.trim()),
    'not-in' => actual == null || !listed().contains(actual.trim()),
    _ => null,
  };
}

/// The value a known property has when a concept does not state it: HL7's
/// KnownProperties.getValue answers inactive and deprecated with "true" or
/// "false" always, and notSelectable and status only when stated
/// (hapifhir/org.hl7.fhir.core 89a4df6d, read 2026-12-08).
String? _defaultOf(String property) => switch (property) {
      'inactive' || 'deprecated' => 'false',
      _ => null,
    };
