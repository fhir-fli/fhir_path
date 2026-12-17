// ignore_for_file: public_member_api_docs, constant_identifier_names, non_constant_identifier_names, lines_longer_than_80_chars

import 'dart:collection';

import 'package:fhir_path/src/internal.dart';
import 'package:fhir_path/src/utils/path_string_extensions.dart';

class TypeDetails {
  TypeDetails(this.collectionStatus, [List<String>? names]) {
    if (names != null) {
      for (final n in names) {
        types.add(ProfiledType(n));
      }
    }
  }

  TypeDetails.profiledTypes(
    this.collectionStatus,
    List<ProfiledType> profiledTypes,
  ) {
    types.addAll(profiledTypes);
  }

  TypeDetails.empty() {
    collectionStatus = CollectionStatus.singleton;
  }

  static const String FHIR_NS = 'http://hl7.org/fhir/StructureDefinition/';
  static const String FP_NS = 'http://hl7.org/fhirpath/';
  static const String FP_String = 'http://hl7.org/fhirpath/System.String';
  static const String FP_Boolean = 'http://hl7.org/fhirpath/System.Boolean';
  static const String FP_Integer = 'http://hl7.org/fhirpath/System.Integer';
  static const String FP_Decimal = 'http://hl7.org/fhirpath/System.Decimal';
  static const String FP_Quantity = 'http://hl7.org/fhirpath/System.Quantity';
  static const String FP_DateTime = 'http://hl7.org/fhirpath/System.DateTime';
  static const String FP_Time = 'http://hl7.org/fhirpath/System.Time';
  static const String FP_SimpleTypeInfo =
      'http://hl7.org/fhirpath/System.SimpleTypeInfo';
  static const String FP_ClassInfo = 'http://hl7.org/fhirpath/System.ClassInfo';
  static final Set<String> FP_NUMBERS =
      HashSet<String>.from([FP_Integer, FP_Decimal]);

  List<ProfiledType> types = [];
  CollectionStatus? collectionStatus;
  Set<String>? targets;
  bool choice = false;

  String addType(String n) {
    final pt = ProfiledType(n);
    final res = pt.uri;
    addProfiledType(pt);
    return res;
  }

  String addTypeWithProfile(String n, String p) {
    final pt = ProfiledType(n)..addProfile(p);
    final res = pt.uri;
    addProfiledType(pt);
    return res;
  }

  void addProfiledType(ProfiledType pt) {
    for (final et in types) {
      if (et.uri == pt.uri) {
        et.profiles ??= [];
        pt.profiles?.forEach((p) {
          if (!et.profiles!.contains(p)) {
            et.profiles!.add(p);
          }
        });
        et.bindings ??= [];
        pt.bindings?.forEach((b) {
          if (!et.bindings!.contains(b)) {
            et.bindings!.add(b);
          }
        });
        return;
      }
    }
    types.add(pt);
  }

  void addTypes(List<String> names) {
    for (final n in names) {
      addProfiledType(ProfiledType(n));
    }
  }

  /// Java TypeDetails.hasType(String): the type itself, or the System type
  /// of a FHIR primitive name.
  bool hasType(String n) {
    if (typesContains(ProfiledType.ns(n))) return true;
    if (n.existsInList({
      'boolean',
      'string',
      'integer',
      'decimal',
      'Quantity',
      'date',
      'dateTime',
      'time',
      'ClassInfo',
      'SimpleTypeInfo',
    })) {
      return typesContains('${FP_NS}System.${n.capitalize()}');
    }
    return false;
  }

  /// Java TypeDetails.addType(CollectionStatus, ProfiledType): add the type,
  /// and widen the collection status to [status] (a list stays a list).
  void addTypeWithStatus(CollectionStatus status, ProfiledType pt) {
    addProfiledType(pt);
    if (collectionStatus == null) {
      collectionStatus = status;
    } else if (status == CollectionStatus.ordered) {
      if (collectionStatus == CollectionStatus.singleton) {
        collectionStatus = status;
      }
    } else if (status == CollectionStatus.unordered) {
      collectionStatus = status;
    }
  }

  bool hasTypes(List<String> tn) {
    for (final n in tn) {
      var t = ProfiledType.ns(n);
      if (typesContains(t)) {
        return true;
      }
      if (n.existsInList({
        'boolean',
        'string',
        'integer',
        'decimal',
        'Quantity',
        'dateTime',
        'time',
        'ClassInfo',
        'SimpleTypeInfo',
      })) {
        t = '${FP_NS}System.${n.capitalize()}';
        if (typesContains(t)) return true;
      }
    }
    return false;
  }

  bool typesContains(String t) {
    for (final pt in types) {
      if (pt.uri == t) return true;
    }
    return false;
  }

  Future<bool> hasTypeFromWorker(
    IWorkerContext context,
    List<String> tn,
  ) async {
    for (final n in tn) {
      var t = ProfiledType.ns(n);
      if (typesContains(t)) {
        return true;
      }
      if ([
        'boolean',
        'string',
        'integer',
        'decimal',
        'Quantity',
        'dateTime',
        'time',
        'ClassInfo',
        'SimpleTypeInfo',
      ].contains(n)) {
        t = '${FP_NS}System.${n.capitalize()}';
        if (typesContains(t)) {
          return true;
        }
      }
    }

    for (final n in tn) {
      String? tail;
      if (n.contains('#')) {
        tail = n.substring(n.indexOf('#') + 1);
        tail = tail.substring(tail.indexOf('.'));
      }
      final t = ProfiledType.ns(n);
      for (final (url, type) in await context.typeAncestry(t)) {
        if (tail == null && typesContains(url)) {
          return true;
        }
        if (tail == null &&
            getSystemType(url) != null &&
            typesContains(getSystemType(url)!)) {
          return true;
        }
        if (tail != null && typesContains('$url#$type$tail')) {
          return true;
        }
      }
    }

    return false;
  }

  bool hasTypeInSet(Set<String> tn) {
    for (final n in tn) {
      final t = ProfiledType.ns(n);
      if (types.any((pt) => pt.uri == t)) {
        return true;
      }
    }
    return false;
  }

  TypeDetails union(TypeDetails right) {
    final result = TypeDetails(
      right.collectionStatus == CollectionStatus.unordered ||
              collectionStatus == CollectionStatus.unordered
          ? CollectionStatus.unordered
          : CollectionStatus.ordered,
    );
    types.forEach(result.addProfiledType);
    right.types.forEach(result.addProfiledType);
    if (targets != null || right.targets != null) {
      result.targets = {...?targets, ...?right.targets};
    }
    return result;
  }

  TypeDetails intersect(TypeDetails right) {
    final result = TypeDetails(
      right.collectionStatus == CollectionStatus.unordered ||
              collectionStatus == CollectionStatus.unordered
          ? CollectionStatus.unordered
          : CollectionStatus.ordered,
    );
    for (final pt in types) {
      if (right.types.any((r) => r.uri == pt.uri)) {
        result.addProfiledType(pt);
      }
    }
    // As Java TypeDetails.intersect does: then every type of [right].
    right.types.forEach(result.addProfiledType);
    if (targets != null && right.targets != null) {
      result.targets = targets!.intersection(right.targets!);
    }
    return result;
  }

  bool hasNoTypes() {
    return types.isEmpty;
  }

  Set<String> getTypes() {
    return HashSet<String>.from(types.map((pt) => pt.uri));
  }

  TypeDetails toSingleton() {
    final result = TypeDetails(CollectionStatus.singleton);
    result.types.addAll(types);
    return result;
  }

  TypeDetails toOrdered() {
    final result = TypeDetails(CollectionStatus.ordered);
    result.types.addAll(types);
    return result;
  }

  TypeDetails toUnordered() {
    final result = TypeDetails(CollectionStatus.unordered);
    result.types.addAll(types);
    return result;
  }

  void update(TypeDetails source) {
    source.types.forEach(addProfiledType);
    // Java TypeDetails.update.
    if (collectionStatus == null ||
        collectionStatus == CollectionStatus.singleton) {
      collectionStatus = source.collectionStatus;
    } else if (source.collectionStatus == CollectionStatus.unordered) {
      collectionStatus = source.collectionStatus;
    } else {
      collectionStatus = CollectionStatus.ordered;
    }
    if (source.targets != null) {
      targets ??= <String>{};
      targets!.addAll(source.targets!);
    }
    if (source.choice) {
      choice = true;
    }
  }

  TypeDetails copy() {
    final copy = TypeDetails(collectionStatus)
      ..types = List<ProfiledType>.from(types)
      ..targets = targets != null ? Set<String>.from(targets!) : null
      ..choice = choice;
    return copy;
  }

  bool matches(TypeDetails other) {
    return collectionStatus == other.collectionStatus &&
        types.length == other.types.length &&
        types.every(
          (type) => other.types.any(
            (otherType) => otherType.uri == type.uri,
          ),
        );
  }

  void addTarget(String url) {
    targets ??= <String>{};
    targets!.add(url);
  }

  Set<String>? getTargets() {
    return targets;
  }

  void addTargets(Set<String>? src) {
    if (src == null) return;
    targets ??= <String>{};
    targets!.addAll(src);
  }

  /// Java TypeDetails.describe: the type URLs, sorted.
  String describe() {
    return '[${(getTypes().toList()..sort()).join(', ')}]';
  }

  String getType() {
    return types.isNotEmpty ? types.first.uri : '';
  }

  bool hasBinding() {
    return types.any((pt) => pt.hasBindings());
  }

  dynamic getBinding() {
    for (final pt in types) {
      if (pt.hasBindings()) {
        return pt.bindings?.first;
      }
    }
    return null;
  }

  @override
  String toString() {
    return '${collectionStatus ?? CollectionStatus.singleton}: ${getTypes()}';
  }

  bool isList() {
    return collectionStatus != null &&
        collectionStatus != CollectionStatus.singleton;
  }

  // ignore: avoid_positional_boolean_parameters, use_setters_to_change_properties
  void setChoice(bool b) {
    choice = b;
  }

  bool isChoice() {
    return choice;
  }

  bool isEmpty() {
    return types.isEmpty;
  }

  List<String> getProfiles(String t) {
    final u = ProfiledType.ns(t);
    for (final pt in types) {
      if (u == pt.uri) {
        return pt.profiles ?? [];
      }
    }
    return [];
  }

  /// Java TypeDetails.contains.
  bool contains(TypeDetails other) {
    if (other.collectionStatus != collectionStatus) {
      return false;
    }
    for (final pt in other.types) {
      if (!hasType(pt.uri)) {
        return false;
      }
    }
    return true;
  }

  /// Java TypeDetails.addTypes(TypeDetails): [other]'s types, and its
  /// collection status when that is a list.
  void addTypesFrom(TypeDetails other) {
    if (other.collectionStatus != CollectionStatus.singleton) {
      if (other.collectionStatus == CollectionStatus.unordered ||
          collectionStatus == CollectionStatus.unordered) {
        collectionStatus = CollectionStatus.unordered;
      } else {
        collectionStatus = CollectionStatus.ordered;
      }
    }
    other.types.forEach(addProfiledType);
    if (other.targets != null) {
      targets = {...?targets, ...other.targets!};
    }
  }

  /// Java TypeDetails.typesHaveTargets: a Reference, CodeableReference or
  /// canonical, which can name the types they point to.
  bool typesHaveTargets() => types.any(
        (pt) => [
          'Reference',
          'CodeableReference',
          'canonical',
          'http://hl7.org/fhir/StructureDefinition/Reference',
          'http://hl7.org/fhir/StructureDefinition/CodeableReference',
          'http://hl7.org/fhir/StructureDefinition/canonical',
        ].contains(pt.uri),
      );

  String? getSystemType(String url) {
    if (url.startsWith('http://hl7.org/fhir/StructureDefinition/')) {
      final code = url.substring(40);
      if ([
        'string',
        'boolean',
        'integer',
        'decimal',
        'dateTime',
        'time',
        'Quantity',
      ].contains(code)) {
        return '${TypeDetails.FP_NS}System.${code.capitalize()}';
      }
    }
    return null;
  }
}
