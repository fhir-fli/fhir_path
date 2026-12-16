// ignore_for_file: public_member_api_docs, lines_longer_than_80_chars

import 'package:fhir_path/src/internal.dart';

class ProfiledType {
  ProfiledType(String n) : uri = ns(n);

  final String uri;
  List<String>? profiles;
  List<dynamic>? bindings;

  static String ns(String n) => n.startsWith('http://')
      ? n
      : 'http://hl7.org/fhir/StructureDefinition/$n';

  void addProfile(String profile) {
    profiles ??= [];
    profiles!.add(profile);
  }

  void addBinding(dynamic binding) {
    bindings ??= [];
    bindings!.add(binding);
  }

  bool hasBindings() => bindings != null && bindings!.isNotEmpty;

  String describeMin() {
    if (uri.startsWith(TypeDetails.FP_NS)) {
      return uri.substring(TypeDetails.FP_NS.length);
    }
    if (uri.startsWith('http://hl7.org/fhir/StructureDefinition/')) {
      return 'FHIR.${uri.substring('http://hl7.org/fhir/StructureDefinition/'.length)}';
    }
    return uri;
  }

  void addProfiles(List<String> list) {
    profiles ??= <String>[];
    profiles!.addAll(list);
  }

  bool isSystemType() {
    return uri.startsWith(TypeDetails.FP_NS);
  }
}
