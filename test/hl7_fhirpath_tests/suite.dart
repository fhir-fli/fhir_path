// Any failure of a step is the test's result, whatever its type.
// ignore_for_file: avoid_catches_without_on_clauses

import 'dart:convert';
import 'dart:io';

import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart'
    show CanonicalResourceCache, WorkerContext;
import 'package:xml/xml.dart';

/// HL7's FHIRPath test suite for R4B (https://github.com/FHIR/fhir-test-cases,
/// `r4b/fhirpath/tests-fhir-r4b.xml`), read straight from the published file
/// in `fhir-test-cases/` (commit in `fhir-test-cases/SOURCE`; refresh with
/// `tool/update_hl7_fhirpath_tests.sh`). `fhir_r4` is R4B, so this is the
/// R4B copy.
///
/// Each test runs as HL7's own runner runs it (org.hl7.fhir.r4b
/// FHIRPathTests.java): parse; check the expression's types against the
/// input's resource type; evaluate (after a `context` expression, if any,
/// which must select one item); then compare the outputs, in order unless
/// `ordered="false"`, each by `type` and by value as FHIRPath writes it (a
/// date with its `@`), a Quantity by value and unit. `invalid="syntax"`,
/// `"semantic"` or `"execution"` means that step must fail.
/// `mode="lenient/polymorphics"` allows `valueQuantity`-style names, which
/// are otherwise refused, as in HL7's runner.
///
/// Inputs written in XML are read from the JSON HL7's validator converted
/// them to (`fhir-test-cases/converted/`), since fhir_r4 reads JSON only,
/// with each decimal put back as the XML writes it.
///
/// Not done as HL7's runner does:
/// - HL7's runner sets the time zone to UTC+11; this one runs in the
///   machine's. The known failures were recorded at UTC; only a zone of
///   UTC+14 was seen to change one (period/testPeriodInvariantOld).
/// - HL7's runner runs each test with an input on two models (its classes
///   and its element model); there is one model here.
/// - The `<hacker>` group runs in hacker_test.dart, each test in its own
///   process with a time limit; the warnings file in
///   hl7_fhirpath_tests_test.dart.
const suiteDir = 'test/hl7_fhirpath_tests/fhir-test-cases';
const suiteFile = '$suiteDir/tests-fhir-r4b.xml';

class Hl7FpOutput {
  Hl7FpOutput(this.type, this.text);
  final String? type;
  final String text;
}

class Hl7FpTest {
  Hl7FpTest({
    required this.group,
    required this.name,
    required this.index,
    required this.expression,
    required this.invalid,
    required this.outputs,
    this.inputFile,
    this.mode,
    this.predicate = false,
    this.ordered = true,
    this.context,
    this.contextType,
  });

  final String group;
  final String name;

  /// Position in its group, counted from 1, as HL7's runner names a test.
  final int index;
  final String expression;
  final String? invalid;
  final List<Hl7FpOutput> outputs;
  final String? inputFile;
  final String? mode;
  final bool predicate;
  final bool ordered;
  final String? context;
  final String? contextType;

  String get id => '$group/$name[$index]';
}

List<Hl7FpTest> loadSuite([String file = suiteFile]) =>
    _load(XmlDocument.parse(File(file).readAsStringSync()).rootElement);

/// The `<hacker>` group: expressions written to break engines. HL7's file,
/// verbatim: "Run it with an execution time limit (core uses one second
/// here), on its own thread, with a hard timeout". hacker_test.dart runs
/// each in its own process.
List<Hl7FpTest> loadHacker([String file = suiteFile]) => _load(
      XmlDocument.parse(File(file).readAsStringSync())
          .rootElement
          .getElement('hacker')!,
    );

/// HL7's warnings file: for each test it names, the static type warnings
/// checking it should give, as text. Verbatim: "A test that isn't listed
/// should produce none."
Map<String, List<String>> loadWarnings([
  String file = '$suiteDir/tests-fhir-r4b-warnings.xml',
]) =>
    {
      for (final t in XmlDocument.parse(File(file).readAsStringSync())
          .rootElement
          .findElements('test'))
        t.getAttribute('name')!: [
          for (final w in t.findElements('warning')) w.innerText,
        ],
    };

List<Hl7FpTest> _load(XmlElement parent) {
  final tests = <Hl7FpTest>[];
  for (final group in parent.findElements('group')) {
    var index = 0;
    for (final t in group.childElements) {
      index++;
      if (t.name.local != 'test' && t.name.local != 'modeTest') continue;
      final expr = t.getElement('expression')!;
      String? attr(String n) {
        final v = t.getAttribute(n);
        return v == null || v.isEmpty ? null : v;
      }

      tests.add(
        Hl7FpTest(
          group: group.getAttribute('name') ?? '',
          name: attr('name') ?? '??',
          index: index,
          expression: expr.innerText,
          invalid: expr.getAttribute('invalid'),
          outputs: [
            for (final o in t.findElements('output'))
              Hl7FpOutput(o.getAttribute('type'), o.innerText),
          ],
          inputFile: attr('inputfile'),
          mode: attr('mode') ?? group.getAttribute('mode'),
          predicate: t.getAttribute('predicate') == 'true',
          ordered: t.getAttribute('ordered') != 'false',
          context: attr('context'),
          contextType: attr('contextType'),
        ),
      );
    }
  }
  return tests;
}

class Hl7FpResult {
  Hl7FpResult(this.test, {required this.passed, required this.detail});
  final Hl7FpTest test;
  final bool passed;

  /// Why it failed, or a step not run as HL7 runs it; one line.
  final String detail;
}

FHIRPathEngine? _engine;
final _inputs = <String, FhirBase>{};

FhirBase loadInput(String file) => _inputs.putIfAbsent(file, () {
      final path = file.endsWith('.xml')
          ? '$suiteDir/converted/${file.replaceAll('.xml', '.json')}'
          : '$suiteDir/$file';
      var json = decimalsAsText(File(path).readAsStringSync());
      if (file.endsWith('.xml')) {
        json = withXmlDecimals(
          json,
          File('$suiteDir/$file').readAsStringSync(),
        );
      }
      return Resource.fromJson(jsonDecode(json) as Map<String, dynamic>);
    });

final _decimalText = RegExp(r'^-?\d+(\.\d+)?([eE][+-]?\d+)?$');

/// [json] (from [decimalsAsText]) with each decimal written as the XML
/// input [xml] writes it. HL7's validator rewrites a decimal's text when it
/// converts (`9.5e2` to `9.5E+2`, `1.5e-3` to `0.0015`); HL7's runner reads
/// the XML, so the engine must see the XML's text. The decimals come in the
/// same order in both, and each pair must be the same BigDecimal.
String withXmlDecimals(String json, String xml) {
  final fromXml = [
    for (final e in XmlDocument.parse(xml).descendantElements)
      if (e.getAttribute('value') case final v?
          when _decimalText.hasMatch(v) &&
              (v.contains('.') || v.contains(RegExp('[eE]'))))
        v,
  ];
  final quoted = RegExp(r'"(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)"');
  final inJson = [
    for (final m in quoted.allMatches(json))
      if (m[1]!.contains('.') || m[1]!.contains(RegExp('[eE]'))) m,
  ];
  if (fromXml.length != inJson.length) {
    throw StateError(
      'decimals: ${fromXml.length} in the XML, ${inJson.length} in the JSON',
    );
  }
  final out = StringBuffer();
  var last = 0;
  for (var i = 0; i < inJson.length; i++) {
    final m = inJson[i];
    if (bigDecimal(m[1]!) != bigDecimal(fromXml[i])) {
      throw StateError(
        'decimal ${m[1]} in the JSON is ${fromXml[i]} in the XML',
      );
    }
    out
      ..write(json.substring(last, m.start))
      ..write('"${fromXml[i]}"');
    last = m.end;
  }
  out.write(json.substring(last));
  return out.toString();
}

/// [json] with each number that has a fraction or an exponent written as
/// a JSON string of the same text. HL7's runner reads a decimal into a
/// Java BigDecimal, which keeps its text (9.5E+2 keeps two significant
/// digits; 1E+999999999 stays finite). Dart's jsonDecode makes a double of
/// it (950.0, Infinity), and FhirDecimal keeps a string's text exactly.
/// Integers are left as numbers: they lose nothing.
String decimalsAsText(String json) {
  final out = StringBuffer();
  var i = 0;
  while (i < json.length) {
    final c = json[i];
    if (c == '"') {
      // Copy the string, escapes included.
      final start = i++;
      while (json[i] != '"') {
        i += json[i] == r'\' ? 2 : 1;
      }
      out.write(json.substring(start, ++i));
    } else if (c == '-' || (c.codeUnitAt(0) ^ 0x30) <= 9) {
      final m = RegExp(r'-?\d+(\.\d+)?([eE][+-]?\d+)?').matchAsPrefix(json, i)!;
      final number = m[0]!;
      out.write(m[1] != null || m[2] != null ? '"$number"' : number);
      i = m.end;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

/// The R4B StructureDefinitions the type check reads: every base type, as
/// the package's own check() tests hold them (test/fixtures/check_types_r4b,
/// trimmed to what type checking reads). HL7's runner loads the full core
/// package.
CanonicalResourceCache _definitions() {
  final cache = CanonicalResourceCache();
  for (final f in Directory('test/fixtures/check_types_r4b')
      .listSync()
      .whereType<File>()) {
    cache.see(
      StructureDefinition.fromJson(
        jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
      ),
    );
  }
  // HL7's runner has the whole R4B core package; the tests reach it only
  // through the value sets documentFunctions' entryIn() and resourcesIn()
  // look up. These are copies of the R4B 4.3.0 package's files (package
  // hl7.fhir.r4b.core#4.3.0).
  for (final f in Directory('test/fixtures/terminology_r4b')
      .listSync()
      .whereType<File>()) {
    cache.see(
      Resource.fromJson(
        jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
      ),
    );
  }
  return cache;
}

String _oneLine(Object? o) {
  final s = o.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length > 300 ? '${s.substring(0, 300)}…' : s;
}

/// Runs [t]. [maxExecutionMillis] is the engine's time limit for the
/// evaluation (FHIRPathEngine.maxExecutionMillis); null keeps the default.
Future<Hl7FpResult> runTest(Hl7FpTest t, {int? maxExecutionMillis}) async {
  final engine = (_engine ??= await FHIRPathEngine.create(
    WorkerContext(resourceCache: _definitions()),
  ))
    ..fpContext.allowPolymorphicNames = t.mode == 'lenient/polymorphics'
    ..maxExecutionMillis =
        maxExecutionMillis ?? ExecutionLimits.defaultMaxMillis;
  final notes = <String>[];
  Hl7FpResult fail(String why) => Hl7FpResult(
        t,
        passed: false,
        detail: [_oneLine(why), ...notes].join('; '),
      );
  Hl7FpResult pass() => Hl7FpResult(t, passed: true, detail: notes.join('; '));

  // 1) Parse.
  ExpressionNode node;
  try {
    node = engine.parse(t.expression);
  } catch (e) {
    return t.invalid == 'syntax' ? pass() : fail('parse: ${_oneLine(e)}');
  }
  if (t.invalid == 'syntax') return fail('parsed; expected a syntax error');

  FhirBase? input;
  if (t.inputFile != null) {
    try {
      input = loadInput(t.inputFile!);
    } catch (e) {
      return fail('input ${t.inputFile} does not load: ${_oneLine(e)}');
    }
  }

  // 2) Check types, as HL7's runner does: on the contextType's types
  // (Java checkOnTypes), else against the input's resource type and the
  // test's context, else with no resource (Java check(null, null, node)).
  try {
    final rt = input?.fhirType;
    if (t.contextType != null) {
      final types = TypeDetails(CollectionStatus.singleton);
      for (final name in t.contextType!.split('|')) {
        types.addType('http://hl7.org/fhir/StructureDefinition/$name');
      }
      await engine.executeType(
        ExecutionTypeContext(Object(), rt, types, types),
        types,
        node,
        true,
      );
    } else if (rt != null) {
      await engine.check(
        Object(),
        resourceType: rt,
        context: t.context ?? rt,
        expressionNode: node,
      );
    } else {
      await engine.executeType(
        ExecutionTypeContext(Object(), null, null, null),
        null,
        node,
        true,
      );
    }
  } catch (e) {
    return t.invalid == 'semantic' ? pass() : fail('check: ${_oneLine(e)}');
  }
  if (t.invalid == 'semantic') {
    return fail('no semantic error');
  }

  // 3) Evaluate. HL7's runner enforces the singleton rule of `as` here
  // (FHIRPathTests.java: setDoNotEnforceAsSingletonRule(false)).
  engine.fpContext.doNotEnforceAsSingletonRule = false;
  List<FhirNode> outcome;
  try {
    if (t.context == null) {
      outcome = await engine.evaluate(input, node);
    } else {
      final focus = await engine.evaluate(input, engine.parse(t.context!));
      if (focus.length != 1) {
        return fail('context ${t.context} selected ${focus.length} items');
      }
      outcome = await engine.evaluateWithContext(
        null,
        input,
        input,
        focus.first,
        node,
      );
    }
  } catch (e) {
    return t.invalid == 'execution' || t.invalid == 'true'
        ? pass()
        : fail('evaluate: ${_oneLine(e)}');
  }
  if (t.invalid != null && t.invalid != 'false') {
    return fail('no ${t.invalid} error; got ${_describe(outcome)}');
  }

  // 4) Compare.
  if (t.predicate) {
    outcome = [
      FhirBoolean(engine.utilities.convertToBoolean(outcome)),
    ];
  }
  if (outcome.length != t.outputs.length) {
    return fail(
      'expected ${t.outputs.length} items, got ${outcome.length}: '
      '${_describe(outcome)}',
    );
  }
  for (var i = 0; i < outcome.length; i++) {
    final o = outcome[i];
    if (!t.ordered) {
      final s = _isQuantity(o)
          ? engine.utilities.convertToString(o)
          : _fpValue(o, fp: false);
      final found = t.outputs.any(
        (e) =>
            (e.type == null || e.type == o.fhirType) &&
            (e.text.isEmpty || e.text == s),
      );
      if (!found) {
        return fail('item $i: ${o.fhirType} $s not expected');
      }
      continue;
    }
    final e = t.outputs[i];
    if (e.type != null && e.type != o.fhirType) {
      return fail('item $i: type ${o.fhirType}, expected ${e.type}');
    }
    if (e.text.isEmpty) continue;
    if (_isQuantity(o)) {
      final why = _quantityMismatch(e.text, o);
      if (why != null) return fail('item $i: $why');
    } else {
      if (!o.isPrimitive) {
        return fail('item $i: ${o.fhirType} is not a primitive');
      }
      final got = _fpValue(o, fp: true);
      if (got != e.text) {
        return fail('item $i: expected ${e.text}, got $got');
      }
    }
  }
  return pass();
}

/// A value as the tests write it (HL7 FHIRPathTests.fpv): with `fp`, dates
/// and times carry FHIRPath's `@` (and `@T` for a time).
String? _fpValue(FhirNode n, {required bool fp}) {
  final v = n.primitiveValue;
  if (fp && n.hasType(['date', 'dateTime', 'instant'])) return '@$v';
  if (fp && n.hasType(['time'])) return '@T$v';
  return v;
}

bool _isQuantity(FhirNode n) => n.hasType(
      [
        'Quantity',
        'Age',
        'Duration',
        'Distance',
        'Count',
        'SimpleQuantity',
        'MoneyQuantity',
      ],
    );

const _ucum = 'http://unitsofmeasure.org';

/// The calendar words HL7's runner reads (FHIRPathEngine.parseQuantityString,
/// org.hl7.fhir.r4b): the UCUM code, and the unit text it keeps (null: the
/// word as written).
const _calendar = <String, (String, String?)>{
  'year': ('a', 'a'),
  'years': ('a', 'a'),
  'month': ('mo', 'mo'),
  'months': ('mo', 'mo'),
  'week': ('wk', null),
  'weeks': ('wk', null),
  'day': ('d', null),
  'days': ('d', null),
  'hour': ('h', null),
  'hours': ('h', null),
  'minute': ('min', null),
  'minutes': ('min', null),
  'second': ('s', null),
  'seconds': ('s', null),
  'millisecond': ('ms', null),
  'milliseconds': ('ms', null),
};

/// Why the Quantity [n] is not the quantity [text] (`2.5 'mg'`, `1 year`,
/// `5`), or null. As HL7's runner compares (parseQuantityString, then
/// Quantity.equalsDeep): the value as a Java BigDecimal (so 3.0 is not 3),
/// and the unit, system and code each exactly.
String? _quantityMismatch(String text, FhirNode n) {
  final t = text.trim();
  final space = t.indexOf(' ');
  final v = space < 0 ? t : t.substring(0, space);
  final rest = space < 0 ? '' : t.substring(space).trim();
  String unit;
  String code;
  if (rest.isEmpty) {
    unit = '1';
    code = '1';
  } else if (rest.length > 1 && rest.startsWith("'") && rest.endsWith("'")) {
    unit = code = rest.substring(1, rest.length - 1);
  } else if (_calendar.containsKey(rest)) {
    code = _calendar[rest]!.$1;
    unit = _calendar[rest]!.$2 ?? rest;
  } else {
    return 'expected quantity $text does not read';
  }
  final want = bigDecimal(v);
  if (want == null) return 'expected quantity $text does not read';
  final value = n.getChildByName('value')?.primitiveValue;
  final got = (
    value: value == null ? null : bigDecimal(value),
    unit: n.getChildByName('unit')?.primitiveValue,
    system: n.getChildByName('system')?.primitiveValue,
    code: n.getChildByName('code')?.primitiveValue,
  );
  if (got.value == want &&
      got.unit == unit &&
      got.system == _ucum &&
      got.code == code) {
    return null;
  }
  return 'expected $text, got value $value unit ${got.unit} '
      'system ${got.system} code ${got.code}';
}

/// A decimal as Java's BigDecimal holds it: unscaled digits and scale, so
/// that 3.0 and 3 differ and 1.5e2 and 150 differ, as BigDecimal.equals
/// has them. Null if [s] is not a decimal.
(BigInt, int)? bigDecimal(String s) {
  final m = RegExp(r'^([+-]?)(\d*)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$')
      .firstMatch(s.trim());
  if (m == null || ((m[2] ?? '') + (m[3] ?? '')).isEmpty) return null;
  final frac = m[3] ?? '';
  final digits = BigInt.parse('${m[1]}${m[2]}$frac'.replaceFirst('+', ''));
  final exp = m[4] == null ? 0 : int.parse(m[4]!);
  return (digits, frac.length - exp);
}

String _describe(List<FhirNode> items) => '[${items.map((n) {
      if (!_isQuantity(n)) return '${n.fhirType} ${n.primitiveValue}';
      String? f(String name) => n.getChildByName(name)?.primitiveValue;
      return "${n.fhirType} ${f('value')} '${f('code') ?? f('unit')}'";
    }).join(', ')}]';
