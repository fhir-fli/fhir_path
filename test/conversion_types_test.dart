// Each to...() converts only the input types its section names, by the
// item's FHIRPath System type; convertsTo...() agrees with it.
//
// FHIRPath 3.0.0 (hl7.org/fhirpath/STU3/en, saved text, read 2026-12-24),
// Conversion: every to...() lists its input types and says "If the item is
// not one of the above types, the result is empty"; every convertsTo...()
// lists the same types, "the result is false". FHIR fhirpath.html (R4B,
// read 2026-12-24) maps uri, code, id, markdown ... to System.String,
// positiveInt and unsignedInt to System.Integer, instant to System.DateTime;
// an Age is a Quantity. Before 0.16.3 a date 2020 converted to the Integer
// 2020, a code '1' did not convert to Boolean, a positiveInt did not
// "convert" to Integer, a Coding's toString() was the Dart class name, and
// toTime() threw for a number.

import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

void main() {
  late FHIRPathEngine engine;
  // name -> (FHIR value key, value, System type)
  const values = <String, (String, Object, String?)>{
    'boolean': ('valueBoolean', true, 'Boolean'),
    'integer': ('valueInteger', 1, 'Integer'),
    'positiveInt': ('valuePositiveInt', 1, 'Integer'),
    'unsignedInt': ('valueUnsignedInt', 1, 'Integer'),
    'decimal': ('valueDecimal', 1.0, 'Decimal'),
    'decimal0': ('valueDecimal', 0, 'Decimal'),
    'string': ('valueString', '1', 'String'),
    'code': ('valueCode', '1', 'String'),
    'id': ('valueId', '1', 'String'),
    'uri': ('valueUri', '1', 'String'),
    'markdown': ('valueMarkdown', '1', 'String'),
    'date': ('valueDate', '2020-01-01', 'Date'),
    'year': ('valueDate', '2020', 'Date'),
    'dateTime': ('valueDateTime', '2020-01-01T10:00:00Z', 'DateTime'),
    'yearDateTime': ('valueDateTime', '2020', 'DateTime'),
    'instant': ('valueInstant', '2020-01-01T10:00:00Z', 'DateTime'),
    'time': ('valueTime', '10:00:00', 'Time'),
    'quantity': (
      'valueQuantity',
      {
        'value': 1,
        'unit': 'mg',
        'system': 'http://unitsofmeasure.org',
        'code': 'mg',
      },
      'Quantity'
    ),
    'age': (
      'valueAge',
      {
        'value': 1,
        'unit': 'a',
        'system': 'http://unitsofmeasure.org',
        'code': 'a',
      },
      'Quantity'
    ),
    'duration': (
      'valueDuration',
      {
        'value': 1,
        'unit': 'd',
        'system': 'http://unitsofmeasure.org',
        'code': 'd',
      },
      'Quantity'
    ),
    // No UCUM code. Read in hl7.org/fhir/R4B/fhirpath.html section 2.9.1.3
    // (2026-12-24), verbatim: "The Mapping from FHIR Quantity to FHIRPath
    // System.Quantity can only be applied if the FHIR Quantity has a UCUM
    // code".
    'quantityNoCode': ('valueQuantity', {'value': 4, 'unit': 'mg'}, null),
    'coding': ('valueCoding', {'code': '1'}, null),
    'dateString': ('valueString', '2020-01-01', 'String'),
    'timeString': ('valueString', '10:00:00', 'String'),
    'trueString': ('valueString', 'true', 'String'),
  };
  final parameters = Resource.fromJson({
    'resourceType': 'Parameters',
    'parameter': [
      for (final MapEntry(key: name, value: (key, value, _)) in values.entries)
        {'name': name, key: value},
    ],
  });

  // The input types each section names, verbatim.
  const from = <String, Set<String>>{
    'Boolean': {'Boolean', 'Integer', 'Decimal', 'String'},
    'Integer': {'Integer', 'Long', 'String', 'Boolean'},
    'Decimal': {'Integer', 'Long', 'Decimal', 'String', 'Boolean'},
    'Quantity': {'Integer', 'Long', 'Decimal', 'Quantity', 'String', 'Boolean'},
    'String': {
      'String',
      'Integer',
      'Long',
      'Decimal',
      'Date',
      'Time',
      'DateTime',
      'Quantity',
      'Boolean',
    },
    'Date': {'Date', 'DateTime', 'String'},
    'DateTime': {'DateTime', 'Date', 'String'},
    'Time': {'Time', 'String'},
  };

  // For an input type the section names, whether this value converts: the
  // String formats and the Boolean values of each section.
  bool converts(String to, String name, Object value, String type) {
    final text = '$value';
    switch (to) {
      case 'Boolean':
        if (type == 'Boolean') return true;
        if (type == 'String') {
          return const {'true', 't', 'yes', 'y', '1', '1.0'}
                  .contains(text.toLowerCase()) ||
              const {'false', 'f', 'no', 'n', '0', '0.0'}
                  .contains(text.toLowerCase());
        }
        return value == 1 || value == 0;
      case 'Integer':
        return type != 'String' || RegExp(r'^(\+|-)?\d+$').hasMatch(text);
      case 'Decimal':
        return type != 'String' ||
            RegExp(r'^(\+|-)?\d+(\.\d+)?$').hasMatch(text);
      case 'Quantity':
        return type != 'String' ||
            RegExp(r"^(\+|-)?\d+(\.\d+)?\s*('[^']+'|[a-zA-Z]+)?$")
                .hasMatch(text);
      case 'Date':
      case 'DateTime':
        return type != 'String' ||
            RegExp(r'^\d{4}(-\d\d){0,2}$').hasMatch(text);
      case 'Time':
        return type != 'String' ||
            RegExp(r'^\d\d(:\d\d(:\d\d(\.\d+)?)?)?$').hasMatch(text);
    }
    return true;
  }

  setUpAll(() async {
    engine = await FHIRPathEngine.create(WorkerContext());
  });

  Future<List<String>> run(String name, String function) async {
    final result = await engine.evaluate(
      parameters,
      engine.parse(
        "Parameters.parameter.where(name='$name').value.$function()",
      ),
    );
    return [for (final x in result) x.primitiveValue ?? x.fhirType];
  }

  for (final MapEntry(key: to, value: types) in from.entries) {
    group('to$to()', () {
      for (final MapEntry(key: name, value: (_, value, type))
          in values.entries) {
        final expected = type != null &&
            types.contains(type) &&
            converts(to, name, value, type);
        test('$name: ${expected ? 'converts' : 'empty'}', () async {
          final got = await run(name, 'to$to');
          expect(got.isNotEmpty, expected, reason: '$got');
          expect(await run(name, 'convertsTo$to'), ['$expected']);
        });
      }
    });
  }

  test('an Age compares and equals as the Quantity it is', () async {
    // FHIR: Age specialises Quantity, and FHIR.Quantity is System.Quantity
    // (fhirpath.html mapping). Comparison and equality read only the type
    // name Quantity before 0.16.3.
    Future<List<String>> eval(String e) async => [
          for (final x in await engine.evaluate(parameters, engine.parse(e)))
            x.primitiveValue ?? x.fhirType,
        ];
    const age = "Parameters.parameter.where(name='age').value";
    expect(await eval("$age < 2 'a'"), ['true']);
    expect(await eval("$age >= 1 'a'"), ['true']);
    expect(await eval("$age = 1 'a'"), ['true']);
    expect(await eval("$age ~ 1 'a'"), ['true']);
  });

  test('an empty string or a lone T is not a Time', () async {
    Future<List<String>> eval(String e) async => [
          for (final x in await engine.evaluate(parameters, engine.parse(e)))
            x.primitiveValue ?? x.fhirType,
        ];
    for (final text in ["''", "'T'"]) {
      expect(await eval('$text.toTime()'), isEmpty, reason: text);
      expect(await eval('$text.convertsToTime()'), ['false'], reason: text);
    }
    expect(await eval("'T12:22'.toTime()"), ['12:22']);
  });

  test('a wrong argument is an error whatever the input', () async {
    Future<List<Object?>> eval(String e) =>
        engine.evaluate(parameters, engine.parse(e));
    for (final e in [
      '@2020.toQuantity(1)',
      "'1'.toQuantity(1)",
      '1.toDate(5)',
      "'2020'.toDate(5)",
      'true.toDateTime(5)',
    ]) {
      await expectLater(
        eval(e),
        throwsA(isA<PathEngineException>()),
        reason: e,
      );
    }
  });

  test('a few converted values', () async {
    expect(await run('positiveInt', 'toInteger'), ['1']);
    expect(await run('code', 'toBoolean'), ['true']);
    expect(await run('instant', 'toDate'), ['2020-01-01']);
    expect(await run('boolean', 'toDecimal'), ['1.0']);
    expect(await run('uri', 'toQuantity'), ['Quantity']);
  });
}
