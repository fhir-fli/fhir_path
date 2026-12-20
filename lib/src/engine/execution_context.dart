// ignore_for_file: public_member_api_docs

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/src/internal.dart';

class ExecutionContext {
  ExecutionContext({
    this.appInfo,
    this.focusResource,
    this.rootResource,
    this.context,
    this.thisItem,
    ResourceHolders? holders,
  }) : holders = holders ?? ResourceHolders(rootResource, focusResource);

  ExecutionContext copyWith({
    Object? appInfo,
    FhirNode? focusResource,
    FhirNode? rootResource,
    FhirNode? context,
    FhirNode? thisItem,
    List<FhirNode>? total,
    int? index,
    Map<String, dynamic>? definedVariables,
  }) {
    return ExecutionContext(
      appInfo: appInfo ?? this.appInfo,
      focusResource: focusResource ?? this.focusResource,
      rootResource: rootResource ?? this.rootResource,
      context: context ?? this.context,
      thisItem: thisItem ?? this.thisItem,
      holders: holders,
    )
      ..total = total ?? this.total
      ..index = index ?? this.index
      ..definedVariables = definedVariables ?? this.definedVariables;
  }

  final Object? appInfo;
  final FhirNode? focusResource;
  final FhirNode? rootResource;
  final FhirNode? context;
  final FhirNode? thisItem;

  /// What holds each node this evaluation handed out; one per evaluation,
  /// shared by every context made from it.
  final ResourceHolders holders;
  List<FhirNode>? total;
  int index = 0;
  Map<String, dynamic>? definedVariables;

  /// The evaluation's budget: see [ResourceHolders.limits].
  ExecutionLimits? get limits => holders.limits;

  void next() {
    index++;
  }

  bool hasDefinedVariable(String name) {
    return definedVariables != null && definedVariables!.containsKey(name);
  }

  List<FhirNode> getDefinedVariable(String name) {
    if (definedVariables == null) {
      return <FhirNode>[];
    }
    final variable = definedVariables![name];
    // A Future here means someone bound the result of an un-awaited call.
    // Nothing legitimately binds one, and the fallback below would answer with
    // an empty collection — which is exactly what made the missing `await` in
    // funcDefineVariable invisible: every two-parameter defineVariable quietly
    // returned nothing. Say so instead of answering emptily.
    if (variable is Future) {
      throw PathEngineException(
        'Variable %$name was bound to a Future rather than a value. This is a '
        'missing await where the variable was defined.',
      );
    }
    if (variable is List<FhirNode>) {
      return variable;
    } else if (variable is Function) {
      // ignore: avoid_dynamic_calls
      final result = variable();
      if (result is List<FhirNode>) {
        return result;
      }
    }
    return <FhirNode>[];
  }

  void setDefinedVariable(
    String name,
    dynamic value,
    IWorkerContext worker,
  ) {
    if (isSystemVariable(name)) {
      throw PathEngineException(
        worker.formatMessage('FHIRPATH_REDEFINE_VARIABLE', [name]),
      );
    }

    definedVariables ??= {};
    if (definedVariables!.containsKey(name)) {
      throw PathEngineException(
        worker.formatMessage('FHIRPATH_REDEFINE_VARIABLE', [
          name,
        ]),
      );
    }

    definedVariables![name] = value;
  }

  ExecutionContext changeThis(FhirNode newThis, IWorkerContext worker) {
    final newContext = ExecutionContext(
      appInfo: appInfo,
      focusResource: focusResource,
      rootResource: rootResource,
      context: context,
      thisItem: newThis,
      holders: holders,
    );
    // append all of the defined variables from the context into the new context
    if (definedVariables != null) {
      for (final s in definedVariables?.keys ?? <String>[]) {
        newContext.setDefinedVariable(
          s,
          definedVariables![s] as List<FhirNode>? ?? <FhirNode>[],
          worker,
        );
      }
    }
    return newContext;
  }

  @override
  String toString() {
    return 'ExecutionContext{appInfo: $appInfo, focusResource: $focusResource, '
        'rootResource: $rootResource, context: $context, thisItem: $thisItem, '
        'total: $total, index: $index, definedVariables: $definedVariables}';
  }
}

/// For each node one evaluation hands out as a child: the resource holding
/// it, as HL7's element tree knows its parent. resolve() looks a `#id` up
/// in that resource: HL7's funcResolve asks
/// hostServices.findContainingResource, which the validator answers by
/// climbing to the first resource not held in `contained`
/// (org.hl7.fhir.core 7.0.2, InstanceValidator.ValidatorHostServices;
/// Element.SpecialElement.fromProperty makes only an element named
/// `contained` CONTAINED). Kept per evaluation, so what one expression
/// reached does not change the answer of the next.
class ResourceHolders {
  /// Records for one evaluation whose `%rootResource` is [root] and
  /// `%resource` [resource].
  ResourceHolders(this.root, [this.resource]);

  /// The evaluation's `%resource`: what holds a node with no record when
  /// there is no [root].
  final FhirNode? resource;

  /// What holds a node with no record: the container of `%resource`
  /// (R4B fhirpath.html 2.9.1.4, "%rootResource // the container resource
  /// for the resource identified by %resource"). A node not reached in
  /// this evaluation (the base, `%resource`, a contained resource handed
  /// in as the base) is taken to be in it, as main read every `#id`; most
  /// nodes reached are held by it too, so they are not noted one by one.
  final FhirNode? root;

  final Expando<FhirNode> _heldBy = Expando('heldBy');

  /// The evaluation's budget ([ExecutionLimits]), kept here because, like
  /// these records, there is one per evaluation, shared by every context
  /// made from it. Reading it here is cheaper than from the zone: measured
  /// 2026-12-20, a million-item select ran in 1,205 to 1,238 ms with the
  /// budget read without a zone lookup and 1,329 ms with one per check.
  ExecutionLimits? limits;

  /// Whether children are noted as they are handed out: only an
  /// expression that calls resolve() reads the notes, and noting costs
  /// ordinary navigation 2 to 4 times its time (2,000-entry Bundle,
  /// `descendants().count()`).
  bool noting = true;

  /// The resource holding [node]: the one noted when it was handed out,
  /// else [root]; with no [root], [node] itself if it is a resource (a
  /// root has no parent: HL7's climb stops at it), else [resource].
  FhirNode? of(FhirNode node) =>
      _heldBy[node] ?? root ?? (node.isResource ? node : resource);

  /// Notes that [node] holds itself and what is read from it.
  void holdsItself(FhirNode node) => _heldBy[node] = node;

  /// Notes what holds [node], a resource the host's resolve() returned:
  /// left as noted if this evaluation reached it, [root] if it is one of
  /// root's contained resources, else itself (the root of its own tree, as
  /// HL7 reads a resource with no parent; a copy of a contained resource
  /// is such a root too).
  void fromHost(FhirNode node) {
    // Not a resource: what holds it is not known here; HL7 climbs its
    // parents, and an element with none falls back to %rootResource.
    if (!node.isResource || _heldBy[node] != null) return;
    final root = this.root;
    if (root != null &&
        root.getChildrenByName('contained').any((c) => _same(c, node))) {
      _heldBy[node] = root;
      return;
    }
    holdsItself(node);
  }

  /// The same node: a JSON node is made afresh on each read, the JSON map
  /// it reads is not.
  static bool _same(FhirNode a, FhirNode b) =>
      identical(a, b) ||
      (a is JsonNode &&
          b is JsonNode &&
          a.value is Map &&
          identical(a.value, b.value));

  /// Notes that [child] was handed out from [parent]'s element [name].
  void handOut(FhirNode parent, String name, FhirNode child) {
    if (!noting) return;
    if (child.isResource && name != 'contained') {
      holdsItself(child);
      return;
    }
    final holder = of(parent);
    if (holder != null && (child.isResource || !identical(holder, root))) {
      _heldBy[child] = holder;
    } else if (_heldBy[child] != null) {
      // Reached again, now where the root holds it: the last way it was
      // reached counts.
      _heldBy[child] = null;
    }
  }
}
