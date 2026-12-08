// ignore_for_file: avoid_positional_boolean_parameters

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_path/src/terminology/concept_filter.dart';

/// Expands a ValueSet from its compose, using the CodeSystems the worker
/// context can reach. The expansion is built as JSON and handed back as a
/// node of the binding's model.
class ValueSetExpanderSimple implements ValueSetExpander {
  /// An expander.
  ValueSetExpanderSimple(this.context, [this.logger]);

  /// The worker context.
  final FhirWorkerContext context;

  /// Optional logger.
  final LoggingService? logger;

  final List<String> _allErrors = [];

  /// Every error the last expansion met.
  List<String> getAllErrors() => List.unmodifiable(_allErrors);

  @override
  Future<ValueSetExpansionOutcome> expand(
    FhirNode source,
    Map<String, dynamic>? parameters,
  ) async {
    _allErrors.clear();
    if (source.getChildByName('expansion') != null) {
      return ValueSetExpansionOutcome(source);
    }
    final compose = source.getChildByName('compose');
    if (compose == null ||
        (compose.getChildrenByName('include').isEmpty &&
            compose.getChildrenByName('exclude').isEmpty)) {
      const message = 'ValueSet has no compose element, or the compose element '
          'has no include or exclude element';
      _allErrors.add(message);
      return ValueSetExpansionOutcome.withError(
        null,
        message,
        TerminologyServiceErrorClass.valueSetUnsupported,
      );
    }
    try {
      final result = Map<String, dynamic>.from(context.binding.jsonOf(source));
      final excludeNested = getParameterBool(parameters, 'excludeNested', true);
      final includeDefinition =
          getParameterBool(parameters, 'includeDefinition', false);
      var expansion = <String, dynamic>{
        'identifier': DateTime.now().millisecondsSinceEpoch.toString(),
        'timestamp': DateTime.now().toIso8601String(),
      };
      for (final include in compose.getChildrenByName('include')) {
        expansion = await processIncludeExclude(
          include,
          expansion,
          true,
          excludeNested,
          includeDefinition,
        );
      }
      for (final exclude in compose.getChildrenByName('exclude')) {
        expansion = await processIncludeExclude(
          exclude,
          expansion,
          false,
          excludeNested,
          includeDefinition,
        );
      }
      result['expansion'] = expansion;
      return ValueSetExpansionOutcome(context.binding.fromJson(result));
    } on Exception catch (e) {
      _allErrors.add('Error expanding ValueSet: $e');
      return ValueSetExpansionOutcome.withError(
        null,
        'Error expanding ValueSet: $e',
        TerminologyServiceErrorClass.unknown,
      );
    }
  }

  /// Applies one include or exclude [component] to [expansion] (JSON): the
  /// codes it selects are added, or removed.
  Future<Map<String, dynamic>> processIncludeExclude(
    FhirNode component,
    Map<String, dynamic> expansion,
    bool include,
    bool excludeNested,
    bool includeDefinition,
  ) async {
    final members =
        await _componentMembers(component, includeDefinition, const {});
    if (members == null) return expansion;
    var newExpansion = expansion;
    for (final item in members) {
      final system = item['system'] as String? ?? '';
      final code = item['code'] as String? ?? '';
      newExpansion = include
          ? (isCodeInExpansion(system, code, newExpansion)
              ? newExpansion
              : _withContains(
                  newExpansion,
                  [..._containsOf(newExpansion), item],
                ))
          : removeCodeFromExpansion(system, code, newExpansion);
    }
    return newExpansion;
  }

  /// The codes one include or exclude [component] selects, as expansion
  /// `contains` items, after HL7's ValueSetValidator.inComponent
  /// (hapifhir/org.hl7.fhir.core 89a4df6d, read 2026-12-08): from the
  /// component's system, the listed concepts or every concept that meets
  /// all the filters, and only those in every value set the component
  /// imports. R4B ValueSet.compose.include (StructureDefinition-ValueSet
  /// .json): "If one or more filters are listed, all of the filters must
  /// apply. If one or more value sets are listed, the codes must be in all
  /// the value sets." Null, with the reason recorded, when it cannot be
  /// worked out.
  Future<List<Map<String, dynamic>>?> _componentMembers(
    FhirNode component,
    bool includeDefinition,
    Set<String> importing,
  ) async {
    final imports = <List<Map<String, dynamic>>>[];
    for (final ref in component.getChildrenByName('valueSet')) {
      final url = ref.primitiveValue;
      final members = url == null
          ? null
          : await _valueSetMembers(url, includeDefinition, importing);
      if (members == null) return null;
      imports.add(members);
    }
    bool inEveryImport(Map<String, dynamic> item) => imports.every(
          (members) => members.any(
            (m) => m['system'] == item['system'] && m['code'] == item['code'],
          ),
        );

    final system = component.getChildByName('system')?.primitiveValue;
    if (system == null) {
      if (imports.isEmpty) {
        _allErrors.add('ValueSet compose component has no system or value set');
        return null;
      }
      return [
        for (final item in imports.first)
          if (inEveryImport(item)) item,
      ];
    }

    final concepts = component.getChildrenByName('concept');
    final filters = component.getChildrenByName('filter');
    final selected = <Map<String, dynamic>>[];
    if (concepts.isNotEmpty) {
      for (final concept in concepts) {
        final designation = concept.getChildrenByName('designation');
        selected.add({
          'system': system,
          'code': concept.getChildByName('code')?.primitiveValue ?? '',
          if (concept.getChildByName('display')?.primitiveValue
              case final String display)
            'display': display,
          if (includeDefinition && designation.isNotEmpty)
            'designation': [
              for (final d in designation) context.binding.jsonOf(d),
            ],
        });
      }
    } else {
      final cs = await context.fetchCodeSystem(system);
      if (cs == null) {
        _allErrors.add('Code system $system not found');
        return null;
      }
      final content = cs.getChildByName('content')?.primitiveValue;
      if (content != 'complete') {
        _allErrors.add('Cannot expand code system $system with content mode '
            '$content');
        return null;
      }
      final index = ConceptIndex(cs);
      for (final code in index.codes) {
        var meets = true;
        for (final filter in filters) {
          final result = codeInFilter(index, filter, code);
          if (result == null) {
            _allErrors.add('Cannot evaluate the filter '
                '${filter.getChildByName('property')?.primitiveValue} '
                '${filter.getChildByName('op')?.primitiveValue} '
                '${filter.getChildByName('value')?.primitiveValue} '
                'on code system $system');
            return null;
          }
          if (!result) {
            meets = false;
            break;
          }
        }
        if (!meets) continue;
        selected.add({
          'system': system,
          'code': code,
          if (index.concept(code)?.getChildByName('display')?.primitiveValue
              case final String display)
            'display': display,
        });
      }
    }
    return [
      for (final item in selected)
        if (inEveryImport(item)) item,
    ];
  }

  /// The codes of the value set at [url]: its expansion, or its compose
  /// worked out here. Null, with the reason recorded, when it is not
  /// available or imports itself.
  Future<List<Map<String, dynamic>>?> _valueSetMembers(
    String url,
    bool includeDefinition,
    Set<String> importing,
  ) async {
    if (importing.contains(url)) {
      _allErrors.add('ValueSet $url imports itself');
      return null;
    }
    final vs = await context.fetchResource(uri: url, type: 'ValueSet');
    if (vs == null) {
      _allErrors.add('Referenced ValueSet $url not found');
      return null;
    }
    final expansion = vs.getChildByName('expansion');
    if (expansion != null) {
      final items = <Map<String, dynamic>>[];
      void flatten(List<FhirNode> contains) {
        for (final item in contains) {
          final json = Map<String, dynamic>.from(context.binding.jsonOf(item))
            ..remove('contains');
          if (json['code'] != null) items.add(json);
          flatten(item.getChildrenByName('contains'));
        }
      }

      flatten(expansion.getChildrenByName('contains'));
      return items;
    }
    final compose = vs.getChildByName('compose');
    if (compose == null) return const [];
    final inner = {...importing, url};
    final members = <Map<String, dynamic>>[];
    for (final include in compose.getChildrenByName('include')) {
      final found = await _componentMembers(include, includeDefinition, inner);
      if (found == null) return null;
      for (final item in found) {
        if (!members.any(
          (m) => m['system'] == item['system'] && m['code'] == item['code'],
        )) {
          members.add(item);
        }
      }
    }
    for (final exclude in compose.getChildrenByName('exclude')) {
      final found = await _componentMembers(exclude, includeDefinition, inner);
      if (found == null) return null;
      members.removeWhere(
        (m) => found.any(
          (f) => f['system'] == m['system'] && f['code'] == m['code'],
        ),
      );
    }
    return members;
  }

  static List<Map<String, dynamic>> _containsOf(
    Map<String, dynamic> expansion,
  ) =>
      [
        for (final c in (expansion['contains'] as List<dynamic>?) ?? const [])
          c as Map<String, dynamic>,
      ];

  static Map<String, dynamic> _withContains(
    Map<String, dynamic> expansion,
    List<Map<String, dynamic>> contains,
  ) =>
      {...expansion, 'contains': contains};

  /// Adds [system]#[code] to the expansion, once.
  Map<String, dynamic> addCodeToExpansion(
    String system,
    String code,
    String? display,
    Map<String, dynamic> expansion,
    bool includeDefinition, {
    List<FhirNode> designation = const [],
  }) {
    if (isCodeInExpansion(system, code, expansion)) return expansion;
    final item = <String, dynamic>{
      'system': system,
      'code': code,
      if (display != null) 'display': display,
      if (includeDefinition && designation.isNotEmpty)
        'designation': [for (final d in designation) context.binding.jsonOf(d)],
    };
    return _withContains(expansion, [..._containsOf(expansion), item]);
  }

  /// Whether [system]#[code] is already in the expansion.
  bool isCodeInExpansion(
    String system,
    String code,
    Map<String, dynamic> expansion,
  ) =>
      _findInContains(_containsOf(expansion), system, code) != null;

  Map<String, dynamic>? _findInContains(
    List<Map<String, dynamic>> items,
    String system,
    String code,
  ) {
    for (final item in items) {
      if (item['system'] == system && item['code'] == code) return item;
      final nested = item['contains'];
      if (nested is List) {
        final found = _findInContains(
          [for (final n in nested) n as Map<String, dynamic>],
          system,
          code,
        );
        if (found != null) return found;
      }
    }
    return null;
  }

  /// Removes [system]#[code] from the expansion, at any depth.
  Map<String, dynamic> removeCodeFromExpansion(
    String system,
    String code,
    Map<String, dynamic> expansion,
  ) {
    if (expansion['contains'] == null) return expansion;
    return _withContains(
      expansion,
      _removeFromContains(_containsOf(expansion), system, code),
    );
  }

  List<Map<String, dynamic>> _removeFromContains(
    List<Map<String, dynamic>> items,
    String system,
    String code,
  ) =>
      [
        for (final item in items)
          if (!(item['system'] == system && item['code'] == code))
            if (item['contains'] is List)
              {
                ...item,
                'contains': _removeFromContains(
                  [
                    for (final n in item['contains'] as List)
                      n as Map<String, dynamic>,
                  ],
                  system,
                  code,
                ),
              }
            else
              item,
      ];

  /// Adds [parent]'s nested concepts, recursively.
  Map<String, dynamic> addChildConcepts(
    FhirNode parent,
    String system,
    Map<String, dynamic> expansion,
    bool includeDefinition,
  ) {
    var newExpansion = expansion;
    for (final child in parent.getChildrenByName('concept')) {
      newExpansion = addCodeToExpansion(
        system,
        child.getChildByName('code')?.primitiveValue ?? '',
        child.getChildByName('display')?.primitiveValue,
        newExpansion,
        includeDefinition,
      );
      newExpansion =
          addChildConcepts(child, system, newExpansion, includeDefinition);
    }
    return newExpansion;
  }

  /// Removes [parent]'s nested concepts, recursively.
  Map<String, dynamic> removeChildConcepts(
    FhirNode parent,
    String system,
    Map<String, dynamic> expansion,
  ) {
    var newExpansion = expansion;
    for (final child in parent.getChildrenByName('concept')) {
      newExpansion = removeCodeFromExpansion(
        system,
        child.getChildByName('code')?.primitiveValue ?? '',
        newExpansion,
      );
      newExpansion = removeChildConcepts(child, system, newExpansion);
    }
    return newExpansion;
  }

  /// Whether [system] needs a server: not held, or not complete.
  Future<bool> isServerSide(String? system) async {
    if (system == null) return false;
    final cs = await context.fetchCodeSystem(system);
    if (cs == null) return true;
    return cs.getChildByName('content')?.primitiveValue != 'complete';
  }

  /// The boolean parameter [name] of a Parameters resource (JSON).
  bool getParameterBool(
    Map<String, dynamic>? parameters,
    String name,
    bool defaultValue,
  ) {
    if (parameters == null) return defaultValue;
    for (final param
        in (parameters['parameter'] as List<dynamic>?) ?? const []) {
      final p = param as Map<String, dynamic>;
      if (p['name'] == name && p['valueBoolean'] is bool) {
        return p['valueBoolean'] as bool;
      }
    }
    return defaultValue;
  }
}
