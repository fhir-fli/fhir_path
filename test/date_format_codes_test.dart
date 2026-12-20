// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, read 2026-12-19): toDate(format),
// toDateTime(format), convertsToDate(format) and convertsToDateTime(format),
// read with the Date/DateTime String Format Codes table. The rules are quoted
// in lib/src/utils/date_format_codes.dart.

import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart' show WorkerContext;
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  late Resource patient;

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
    patient = Resource.fromJson(const {
      'resourceType': 'Patient',
      'id': 'p',
      'birthDate': '1980-06-15',
      'implicitRules': '2024-01-15',
      'meta': {'versionId': '15-01-2024', 'source': '15-01-2024'},
    });
  });

  /// The one result as `type:value`, or null for empty.
  Future<String?> one(String expression) async {
    final result = await engine.evaluate(patient, engine.parse(expression));
    if (result.isEmpty) return null;
    final x = result.single as FhirBase;
    return '${x.fhirType}:${x.primitiveValue}';
  }

  void gives(String expression, String? expected) =>
      test('$expression is ${expected ?? 'empty'}', () async {
        expect(await one(expression), expected);
      });

  void isError(String expression) => test('$expression is an error', () {
        expect(
          () => one(expression),
          throwsA(isA<PathEngineException>()),
        );
      });

  group("the spec's examples", () {
    gives("'150124'.toDate('ddMMyy')", 'date:2024-01-15');
    gives("'15-01-2024'.toDate('dd-MM-yyyy')", 'date:2024-01-15');
    gives("'12-27'.toDate('MM-yy')", 'date:2027-12');
  });

  group('the required codes', () {
    gives("'2024'.toDate('yyyy')", 'date:2024');
    gives("'06/2024'.toDate('MM/yyyy')", 'date:2024-06');
    gives("'2024.06.15'.toDate('yyyy.MM.dd')", 'date:2024-06-15');
    gives(
      "'2024-06-15 14:05'.toDateTime('yyyy-MM-dd HH:mm')",
      'dateTime:2024-06-15T14:05',
    );
    gives(
      "'15/06/2024 02:05:09 PM'.toDateTime('dd/MM/yyyy hh:mm:ss a')",
      'dateTime:2024-06-15T14:05:09',
    );
    gives(
      "'15/06/2024 12:00 AM'.toDateTime('dd/MM/yyyy hh:mm a')",
      'dateTime:2024-06-15T00:00',
    );
    gives(
      "'15/06/2024 12:00 PM'.toDateTime('dd/MM/yyyy hh:mm a')",
      'dateTime:2024-06-15T12:00',
    );
    gives(
      "'20240615140509.123'.toDateTime('yyyyMMddHHmmss.SSS')",
      'dateTime:2024-06-15T14:05:09.123',
    );
    gives(
      "'2024-06-15T14:05:09+0200'.toDateTime('yyyy-MM-ddTHH:mm:ssZ')",
      'dateTime:2024-06-15T14:05:09+02:00',
    );
    gives(
      "'2024-06-15T14:05:09Z'.toDateTime('yyyy-MM-ddTHH:mm:ssZ')",
      'dateTime:2024-06-15T14:05:09Z',
    );
    gives("'15-06-2024'.toDateTime('dd-MM-yyyy')", 'dateTime:2024-06-15');
  });

  group('the optional number codes', () {
    gives("'5/6/2024'.toDate('d/M/yyyy')", 'date:2024-06-05');
    gives("'15/06/2024'.toDate('d/M/yyyy')", 'date:2024-06-15');
    gives("'01-01-49'.toDate('dd-MM-yy')", 'date:2049-01-01');
    gives("'01-01-50'.toDate('dd-MM-yy')", 'date:1950-01-01');
    gives(
      "'2024-06-15 9:5:7'.toDateTime('yyyy-MM-dd H:m:s')",
      'dateTime:2024-06-15T09:05:07',
    );
    gives(
      "'2024-06-15 9:05 pm'.toDateTime('yyyy-MM-dd h:mm a')",
      'dateTime:2024-06-15T21:05',
    );
  });

  group('no match, no result', () {
    gives("'2024-06-15'.toDate('dd-MM-yyyy')", null);
    gives("'15-06-2024x'.toDate('dd-MM-yyyy')", null);
    gives("'31-02-2024'.toDate('dd-MM-yyyy')", null);
    gives("'29-02-2023'.toDate('dd-MM-yyyy')", null);
    gives("'29-02-2024'.toDate('dd-MM-yyyy')", 'date:2024-02-29');
    gives("'15-13-2024'.toDate('dd-MM-yyyy')", null);
    gives("'2024-06-15 24:00'.toDateTime('yyyy-MM-dd HH:mm')", null);
    gives("'2024-06-15 13:00 PM'.toDateTime('yyyy-MM-dd hh:mm a')", null);
    // A 12-hour clock needs its AM/PM.
    gives("'2024-06-15 02:00'.toDateTime('yyyy-MM-dd hh:mm')", null);
    // Month and zone names are optional and not read.
    gives("'15 Jun 2024'.toDate('dd MMM yyyy')", null);
    gives("'15 June 2024'.toDate('dd MMMM yyyy')", null);
    gives(
      "'2024-06-15 10:00 PST'.toDateTime('yyyy-MM-dd HH:mm z')",
      null,
    );
    // A day with no month is not a date.
    gives("'2024-15'.toDate('yyyy-dd')", null);
  });

  group('the edges', () {
    // "If the input is not a string, the format parameter it ignored."
    gives("@2024-01-15T10:00.toDate('dd-MM-yyyy')", 'date:2024-01-15');
    gives("Patient.birthDate.toDate('ddMMyy')", 'date:1980-06-15');
    // uri and id values are System.String: the template applies.
    gives("Patient.implicitRules.toDate('dd-MM-yyyy')", null);
    gives("Patient.meta.versionId.toDate('dd-MM-yyyy')", 'date:2024-01-15');
    gives("Patient.meta.source.toDate('dd-MM-yyyy')", 'date:2024-01-15');
    gives(
      "Patient.implicitRules.convertsToDate('dd-MM-yyyy')",
      'boolean:false',
    );
    gives(
      "Patient.meta.versionId.convertsToDateTime('dd-MM-yyyy')",
      'boolean:true',
    );
    gives("{}.toDate('dd-MM-yyyy')", null);
    gives("'15-06-2024'.toDate({})", null);
    isError("('15-06-2024' | '16-06-2024').toDate('dd-MM-yyyy')");
    isError("'15-06-2024'.toDate('dd-MM-yyyy' | 'yyyy')");
    isError("'15-06-2024'.toDate(1)");
  });

  group('convertsToDate(format) and convertsToDateTime(format)', () {
    gives("'150124'.convertsToDate('ddMMyy')", 'boolean:true');
    gives("'150124'.convertsToDate('yyyy')", 'boolean:false');
    gives(
      "'15/06/2024 14:05'.convertsToDateTime('dd/MM/yyyy HH:mm')",
      'boolean:true',
    );
    gives(
      "'15/06/2024 14:05'.convertsToDateTime('dd/MM/yyyy')",
      'boolean:false',
    );
    gives("@2024-01-15.convertsToDate('ddMMyy')", 'boolean:true');
    gives("{}.convertsToDate('ddMMyy')", null);
  });
}
