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

import 'package:fhir_node/fhir_node.dart';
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
    // The Age is 1 'a', which FHIR reads as 1 year (hl7.org/fhir/R4B/fhirpath.html 2.9.1.3 and R5 2.1.9.1.3, read 2026-12-24, "Use of FHIR
    // Quantity"). FHIRPath 3.0.0 (hl7.org/fhirpath/STU3, saved text, read 2026-12-25), verbatim: "1 year = 1 'a' // empty ({ }) ;
    // calendar/UCUM year is not comparable", and "1 year ~ 1 'a'" is
    // true there. Grey's decision 2026-12-25: follow FHIR in every
    // comparison.
    const age = "Parameters.parameter.where(name='age').value";
    expect(await eval('$age < 2 years'), ['true']);
    expect(await eval('$age >= 1 year'), ['true']);
    expect(await eval('$age = 1 year'), ['true']);
    expect(await eval("$age < 2 'a'"), isEmpty);
    expect(await eval("$age = 1 'a'"), isEmpty);
    expect(await eval("$age ~ 1 'a'"), ['true']);
    expect(await eval('$age.toString()'), ['1 year']);
  });

  test('a FHIR Quantity with a UCUM time code is the calendar duration',
      () async {
    // hl7.org/fhir/R4B/fhirpath.html 2.9.1.3 (and R5 2.1.9.1.3), read
    // 2026-12-24, verbatim: "time-valued UCUM units are mapped to the
    // calendar duration units defined in FHIRPath, according to the
    // following map: a year mo month d day h hour min minute s second". The
    // map has no 'wk', and a literal is not FHIR data, so neither maps.
    final p = Resource.fromJson({
      'resourceType': 'Parameters',
      'parameter': [
        for (final (code, value) in const [
          ('a', 2),
          ('mo', 3),
          ('d', 4),
          ('h', 5),
          ('min', 6),
          ('s', 7),
          ('wk', 8),
        ])
          {
            'name': code,
            'valueDuration': {
              'value': value,
              'unit': 'free text',
              'system': 'http://unitsofmeasure.org',
              'code': code,
            },
          },
      ],
    });
    Future<List<String>> eval(String e) async => [
          for (final x in await engine.evaluate(p, engine.parse(e)))
            x.primitiveValue ?? x.fhirType,
        ];
    String v(String code) => "Parameters.parameter.where(name='$code').value";
    expect(await eval("${v('a')}.toString()"), ['2 year']);
    expect(await eval("${v('mo')}.toString()"), ['3 month']);
    expect(await eval("${v('d')}.toString()"), ['4 day']);
    expect(await eval("${v('h')}.toString()"), ['5 hour']);
    expect(await eval("${v('min')}.toString()"), ['6 minute']);
    expect(await eval("${v('s')}.toString()"), ['7 second']);
    expect(await eval("${v('wk')}.toString()"), ["8 'wk'"]);
    expect(await eval("${v('a')} = 2 years"), ['true']);
    expect(await eval("${v('mo')} = 3 months"), ['true']);
    expect(await eval("${v('d')} = 4 days"), ['true']);
    expect(await eval("${v('min')} < 1 hour"), ['true']);
    expect(await eval("${v('wk')} = 8 'wk'"), ['true']);
    expect(await eval("@2020-01-31 + ${v('mo')}"), ['2020-04-30']);
    expect(await eval("@2020-02-29 + ${v('a')}"), ['2022-02-28']);
    // The FHIR data itself is unchanged.
    expect(await eval("${v('a')}.code"), ['a']);
    expect(await eval("${v('a')}.unit"), ['free text']);
    expect(await eval("${v('a')} is Duration"), ['true']);
    // A literal stays the UCUM year.
    expect(await eval("(1 'a').toString()"), ["1 'a'"]);
    expect(await eval("1 year = 1 'a'"), isEmpty);
    // Every function that hands the Quantity on gives the calendar form.
    expect(await eval("${v('a')}.round().toString()"), ['2 year']);
    expect(await eval("${v('a')}.abs().toString()"), ['2 year']);
    expect(await eval("${v('a')}.toQuantity().toString()"), ['2 year']);
    expect(await eval("${v('a')}.sum().toString()"), ['2 year']);
    // comparable() agrees with = and <: FHIRPath 3.0.0 (hl7.org/fhirpath/
    // STU3, saved text, read 2026-12-25), verbatim: "1 year.comparable(1
    // 'a') // false".
    expect(await eval("${v('a')}.comparable(1 'a')"), ['false']);
    expect(await eval("${v('a')}.comparable(1 year)"), ['true']);
    expect(await eval("${v('d')}.comparable(1 'd')"), ['true']);
    expect(await eval("${v('wk')}.comparable(1 'wk')"), ['true']);
  });

  test('* and / with a calendar unit are empty', () async {
    // FHIRPath 3.0.0 (hl7.org/fhirpath/STU3, saved text, read 2026-12-25),
    // verbatim: "Multiplication involving calendar units (apart from the
    // UCUM default unit '1') will return empty", "12 day * 45 'm' // empty
    // ( { } ) ; multiplication with calendar units is not supported", and
    // "Division involving calendar units (apart from the UCUM default unit
    // '1') will return empty". Before 0.16.4 `1 year * 1 year` threw.
    final p = Resource.fromJson({
      'resourceType': 'Parameters',
      'parameter': [
        for (final code in const ['a', 'd'])
          {
            'name': code,
            'valueAge': {
              'value': 3,
              'system': 'http://unitsofmeasure.org',
              'code': code,
            },
          },
      ],
    });
    Future<List<String>> eval(String e) async => [
          for (final x in await engine.evaluate(p, engine.parse(e)))
            x.primitiveValue ?? x.fhirType,
        ];
    String v(String code) => "Parameters.parameter.where(name='$code').value";
    for (final e in [
      '1 year * 1 year',
      '1 year / 1 year',
      "12 day * 45 'm'",
      "2 days / 1 'h'",
      '${v('a')} * ${v('a')}',
      '${v('a')} / ${v('a')}',
      "${v('a')} * 2 'a'",
      "${v('d')} * 2 'd'",
      "${v('d')} / 1 'h'",
    ]) {
      expect(await eval(e), isEmpty, reason: e);
    }
    // FHIR data is judged by its code, never its free-text unit: a UCUM
    // week whose unit text is 'weeks' is not a calendar unit, nor is 'mg'
    // written as 'hours'.
    final q = Resource.fromJson({
      'resourceType': 'Parameters',
      'parameter': [
        {
          'name': 'wk',
          'valueQuantity': {
            'value': 2,
            'unit': 'weeks',
            'system': 'http://unitsofmeasure.org',
            'code': 'wk',
          },
        },
        {
          'name': 'mg',
          'valueQuantity': {
            'value': 5,
            'unit': 'hours',
            'system': 'http://unitsofmeasure.org',
            'code': 'mg',
          },
        },
      ],
    });
    Future<List<String>> evalQ(String e) async => [
          for (final x in await engine.evaluate(q, engine.parse(e)))
            x.getChildByName('value')?.primitiveValue ?? '',
        ];
    String w(String n) => "Parameters.parameter.where(name='$n').value";
    expect(await evalQ("${w('wk')} / 1 'd'"), ['14.0']);
    expect(await evalQ("${w('mg')} / 1 'mg'"), ['5.0']);
    expect(await evalQ("${w('wk')} * 1 'd'"), hasLength(1));
    // A number is the UCUM default unit '1', so the calendar unit stays.
    expect(await eval("(${v('d')} * 2).toString()"), ['6 days']);
    expect(await eval("${v('a')} / 3 = 1 year"), ['true']);
  });

  test('an age range from weeks to years has no order', () async {
    // 2 'wk' is UCUM and 1 'a' reads as 1 year; FHIRPath 3.0.0 compares a
    // calendar year only with calendar units ("1 year = 1 'a' // empty"),
    // so low <= high is empty. A Range invariant that needs true (R4B
    // rng-2) then fails on such a Range; '2 wk' and '1 a' together appear
    // in none of the 140 cached FHIR packages (search 2026-12-25).
    final p = Resource.fromJson({
      'resourceType': 'Parameters',
      'parameter': [
        {
          'name': 'r',
          'valueRange': {
            'low': {
              'value': 2,
              'system': 'http://unitsofmeasure.org',
              'code': 'wk',
            },
            'high': {
              'value': 1,
              'system': 'http://unitsofmeasure.org',
              'code': 'a',
            },
          },
        },
      ],
    });
    final r = await engine.evaluate(
      p,
      engine.parse('Parameters.parameter.value.low <= '
          'Parameters.parameter.value.high'),
    );
    expect(r, isEmpty);
  });

  test('FHIR data as a JSON content tree maps too', () async {
    final obs = JsonNode.resource({
      'resourceType': 'Condition',
      'onsetAge': {
        'value': 18,
        'unit': 'years',
        'system': 'http://unitsofmeasure.org',
        'code': 'a',
      },
    });
    Future<List<String>> eval(String e) async => [
          for (final x in await engine.evaluate(obs, engine.parse(e)))
            x.primitiveValue ?? x.fhirType,
        ];
    expect(await eval('Condition.onset >= 18 years'), ['true']);
    expect(await eval("Condition.onset >= 18 'a'"), isEmpty);
    expect(await eval('Condition.onset.toString()'), ['18 year']);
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

  test('a time string with an offset is not a Time', () async {
    // FHIRPath 3.0.0 (saved text, read 2026-12-25) says both: toTime() and
    // convertsToTime() give the format "hh:mm:ss.fff(+|-)hh:mm", and the
    // Time type says "Time values in FHIRPath do not have a timezone or
    // timezone offset". The only Time we could return drops the offset,
    // and 12:22+05:00 and 12:22Z are different moments, so the offset text
    // does not convert (Grey's decision 2026-12-25). HL7 Java, fhirpathpy
    // and Firely accept it; fhirpath.js does not.
    Future<List<String>> eval(String e) async => [
          for (final x in await engine.evaluate(parameters, engine.parse(e)))
            x.primitiveValue ?? x.fhirType,
        ];
    for (final text in ["'12:22+05:00'", "'12:22Z'", "'12:22:33.5-03:00'"]) {
      expect(await eval('$text.toTime()'), isEmpty, reason: text);
      expect(await eval('$text.convertsToTime()'), ['false'], reason: text);
    }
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
