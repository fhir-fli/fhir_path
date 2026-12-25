// toDate() and convertsToDate() as FHIRPath N1 (hl7.org/fhirpath/N1, read
// 2026-12-13), 5.5.4, and the Java reference's asFHIRPathDate
// (hapifhir/org.hl7.fhir.core master, read 2026-12-13): a date as it is, a
// dateTime's or instant's date part, a string only in the form
// YYYY[-MM[-DD]] and only for a real date. Verbatim from N1: "If the item
// is not one of the above types, the result is empty."
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

Future<void> main() async {
  final engine = await FHIRPathEngine.create(WorkerContext());

  Future<List<String>> eval(FhirBase? context, String expr) async {
    final result = await engine.evaluate(context, engine.parse(expr));
    return [for (final n in result) '${n.fhirType}:${n.primitiveValue}'];
  }

  final patient = Patient(
    meta: FhirMeta(lastUpdated: FhirInstant.fromString('2025-03-07T10:30:00Z')),
    deceasedX: FhirDateTime.fromString('2025-03-07T23:30:00-05:00'),
  );

  test('a string in the date format is a date', () async {
    expect(await eval(null, "'2025-03-07'.toDate()"), ['date:2025-03-07']);
    expect(await eval(null, "'2025-03'.toDate()"), ['date:2025-03']);
  });

  test('a string that is not a real date, or not only a date, is empty',
      () async {
    for (final s in [
      '2025-13-45',
      '2025-02-30',
      '2025-03-07T10:30:00Z',
      'x2025y',
    ]) {
      expect(await eval(null, "'$s'.toDate()"), isEmpty, reason: s);
      expect(
        await eval(null, "'$s'.convertsToDate()"),
        ['boolean:false'],
        reason: s,
      );
    }
  });

  test("a dateTime's or instant's date part, its offset not applied", () async {
    expect(
      await eval(patient, 'Patient.deceased.toDate()'),
      ['date:2025-03-07'],
    );
    expect(
      await eval(patient, 'Patient.meta.lastUpdated.toDate()'),
      ['date:2025-03-07'],
    );
    expect(
      await eval(patient, 'Patient.meta.lastUpdated.convertsToDate()'),
      ['boolean:true'],
    );
  });

  test('another type is empty, not an error', () async {
    expect(await eval(null, '5.toDate()'), isEmpty);
  });

  test('convertsToDateTime reads the whole string', () async {
    expect(
      await eval(null, "'x2025-03-07y'.convertsToDateTime()"),
      ['boolean:false'],
    );
    expect(
      await eval(null, "'2025-03-07T10:30:00Z'.convertsToDateTime()"),
      ['boolean:true'],
    );
  });

  test('toDateTime and convertsToDateTime agree on a string', () async {
    for (final s in ['2015T', '2015-02-04T', 'x2015']) {
      expect(await eval(null, "'$s'.toDateTime()"), isEmpty, reason: s);
      expect(
        await eval(null, "'$s'.convertsToDateTime()"),
        ['boolean:false'],
        reason: s,
      );
    }
    expect(
      await eval(null, "'2015-02-04T14'.toDateTime()"),
      ['dateTime:2015-02-04T14'],
    );
    expect(await eval(null, '5.toDateTime()'), isEmpty);
  });

  test('a date that does not exist does not convert to a DateTime', () async {
    // N1 5.5.5 convertsToDateTime(): false if the string "is not
    // convertible to a DateTime". With fhir_r4 0.15.3 it was true and
    // toDateTime() gave the impossible 2025-02-30; with 0.16.0 toDateTime()
    // gives empty. HL7's Java engine says true: it tests only the regex.
    for (final s in ['2025-02-30', '2025-02-29T10:00:00Z']) {
      expect(await eval(null, "'$s'.toDateTime()"), isEmpty, reason: s);
      expect(
        await eval(null, "'$s'.convertsToDateTime()"),
        ['boolean:false'],
        reason: s,
      );
    }
  });

  test('toDateTime converts every FHIR type that is a System String', () async {
    // FHIRPath 3.0.0 toDateTime(): "the item is a String and is
    // convertible to a DateTime"; FHIR fhirpath.html maps uri, id, code
    // ... to System.String. HL7 Java converts only `instanceof StringType`
    // (string, code, markdown); fhirpath.js, fhirpathpy and Firely convert
    // a uri (run 2026-12-24).
    final withUri = Patient(implicitRules: FhirUri('2015-02-04'));
    expect(
      await eval(withUri, 'Patient.implicitRules.toDateTime()'),
      ['dateTime:2015-02-04'],
    );
    expect(
      await eval(withUri, 'Patient.implicitRules.convertsToDateTime()'),
      ['boolean:true'],
    );
  });
}
