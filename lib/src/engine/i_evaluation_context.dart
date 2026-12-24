// ignore_for_file: public_member_api_docs, avoid_positional_boolean_parameters

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/internal.dart';

abstract class IEvaluationContext {
  /// A constant reference - e.g. a reference to a name that must be resolved in
  /// context. The % will be removed from the constant name before this is
  /// invoked. Variables created with defineVariable will not be processed by
  /// resolveConstant (or resolveConstantType)
  ///
  /// This will also be called if the host invokes the FluentPath engine with a
  /// context of null
  ///
  /// @param appContext    - content passed into the fluent path engine
  /// @param name          - name reference to resolve
  /// @param beforeContext - whether this is being called before the name is
  ///                      resolved locally, or not
  /// @return the value of the reference (or null, if it's not valid, though can
  ///         throw an exception if desired). For an explicit `%name` the
  ///         engine reports null as an unknown constant
  ///         (FHIRPATH_UNKNOWN_CONSTANT), as it does with no host.
  List<FhirNode>? resolveConstant(
    FHIRPathEngine? engine,
    Object? appContext,
    String? name,
    bool beforeContext,
    bool explicitConstant,
  );

  TypeDetails? resolveConstantType(
    FHIRPathEngine engine,
    Object appContext,
    String name,
    bool explicitConstant,
  );

  /// when the .log() function is called
  ///
  /// @param argument
  /// @param focus
  /// @return
  bool fpLog(String argument, List<FhirNode> focus);

  // extensibility for functions
  ///
  /// @param functionName
  /// @return null if the function is not known
  FunctionDetails? resolveFunction(FHIRPathEngine engine, String functionName);

  /// Check the function parameters, and throw an error if they are incorrect,
  /// or return the type for the function
  ///
  /// @param functionName
  /// @param parameters
  /// @return
  TypeDetails? checkFunction(
    FHIRPathEngine engine,
    Object appContext,
    String functionName,
    TypeDetails focus,
    List<TypeDetails> parameters,
  );

  /// @param appContext
  /// @param functionName
  /// @param parameters
  /// @return
  List<FhirNode>? executeFunction(
    FHIRPathEngine engine,
    Object? appContext,
    List<FhirNode> focus,
    String? functionName,
    List<List<FhirNode>> parameters,
  );

  /// Implementation of resolve() function. Passed a string, return matching
  /// resource, if one is known - else null
  ///
  /// @appContext - passed in by the host to the FHIRPathEngine
  /// @param url the reference (Reference.reference or the value of the
  /// canonical
  /// @return
  /// @throws FHIRException
  FhirNode? resolveReference(
    FHIRPathEngine engine,
    Object appContext,
    String url,
    FhirNode refContext,
  );

  /// Implementation of conformsTo(): whether [item] conforms to the profile
  /// at [url]. Returns null when the profile cannot be found (offline, or
  /// not in the host's resources) — never false, which would say the item
  /// was checked and failed. The engine turns null into what the bound FHIR
  /// version's conformsTo() says for a structure that cannot be resolved:
  /// an error before R5, empty from R5 (hl7.org/fhir/R4B/fhirpath.html and
  /// hl7.org/fhir/R5/fhirpath.html, conformsTo, read 2026-12-24).
  Future<bool?> conformsToProfile(
    FHIRPathEngine engine,
    Object? appContext,
    FhirNode item,
    String url,
  );

  /// return the value set referenced by the url, which has been used in
  /// memberOf() — or null if it is not known. The returned node must be a
  /// `ValueSet` resource of the bound FHIR model; the engine passes it
  /// opaquely to the worker's terminology methods. A Future, so a host can
  /// look it up the way the worker does (IWorkerContext.fetchValueSet).
  Future<FhirNode?> resolveValueSet(
    FHIRPathEngine engine,
    Object? appContext,
    String url,
  );
}
