import 'package:fhir_node/fhir_node.dart';

/// One ElementDefinition found by path, with the concrete type a typed
/// choice name (`valueString`) fixed, if it did.
class ElementDefinitionMatch {
  /// A match.
  ElementDefinitionMatch(this.definition, this.fixedType);

  /// The ElementDefinition node.
  FhirNode? definition;

  /// The type the path's choice suffix fixed, or null.
  String? fixedType;

  /// The element that pointed here by contentReference, if one did (Java
  /// ElementDefinitionMatch.sourceDefinition): its cardinality, not the
  /// target's, says whether the name repeats.
  FhirNode? sourceDefinition;
}
