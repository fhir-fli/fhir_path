import 'package:fhir_r4/fhir_r4.dart';
import 'package:test/test.dart';

import 'support/walk.dart';

/// A function's parameters are evaluated on $this, not on the function's
/// input: HL7's FHIRPathEngine (hapifhir/org.hl7.fhir.core,
/// org.hl7.fhir.r5) evaluates them on baseToList(context.thisItem) in
/// every function but aggregate, iif and defineVariable. HL7's validator
/// test suite relies on it: v2/v2-segment-profile.json has the invariant
/// `path.substring(path.indexOf('.')+1).convertsToInteger()`, and HL7's
/// validator finds the profile valid.
void main() {
  final patient = Patient.fromJson({
    'resourceType': 'Patient',
    'name': [
      {
        'family': 'Smith-Jones',
        'given': ['Ann', 'Marie'],
      },
    ],
  });

  Future<List<String?>> values(String expression) async => [
        for (final v in await walkPath(
          context: patient,
          pathExpression: expression,
        ))
          v.primitiveValue,
      ];

  test("a parameter's path is the item's (\$this), inside select", () async {
    expect(
      await values("name.select(family.substring(family.indexOf('-') + 1))"),
      ['Jones'],
    );
  });

  test("a parameter's path is the item's (\$this), at the top", () async {
    expect(await values('name.given.intersect(name.given)'), [
      'Ann',
      'Marie',
    ]);
    expect(await values('name.given.take(name.given.count() - 1)'), ['Ann']);
  });

  test('an empty parameter gives what HL7 gives, not an error', () async {
    // funcSubstring: no start, no result; no length, the rest
    expect(await values("'abc'.substring({})"), isEmpty);
    expect(await values("'abc'.substring(1, {})"), ['bc']);
    // funcSkip, funcTake: no number, no result
    expect(await values('name.given.take({})'), isEmpty);
    expect(await values('name.given.skip({})'), isEmpty);
  });
}
