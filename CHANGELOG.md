## 0.16.6

- **The document functions of HL7 Java: `section()`, `entry()`,
  `entryIn()`, `resources()`, `resourcesIn()`, `sameSubject()`,
  `hasCoding()`, `isKnown()` and `hasData()`.** They are not part of
  FHIRPath or of FHIR's additional functions: HL7 Java added them "for
  clinical profiles of IPS documents" (org.hl7.fhir.core
  DocumentFunctions.java), and the FHIRPath test suite tests them in its
  documentFunctions group (mode="custom", "other engines run them only if
  they choose to implement the functions"). This is a port of that file:
  sections found by code in a document or Composition (nested too, with
  min/max), section entries resolved in the document as the HL7 validator
  resolves Bundle references (by fullUrl, relative against a RESTful
  Composition fullUrl, versioned fullUrl, `#id` contained; never passed to
  the host inside a document), resources of a document by code or value
  set, subject checks, and section emptiness. `entryIn()` and
  `resourcesIn()` ask value set membership the way `memberOf()` does,
  through the same host or worker, and a membership that can't be decided
  (a code system the value set needs isn't available) is an error, as the
  group's notes say. Of the 142 tests in the group, 125 pass (4 syntax-error
  tests already did). The 17 that fail all expect `.id` typed `id`:
  fhir_r4 types Resource.id as `string`, where R4B says `id` (as
  `testContainedId` already showed). HL7 known failures: 240 → 119.
  test/document_functions_test.dart: 59 tests (on 0.16.5 the file doesn't
  compile: the functions don't exist there).
- **`memberOf()` follows HL7 Java's FHIRPathEngine.membership.** Answers
  that change:
  - a CodeableConcept is a member when any of its codings is (FHIR's
    definition, hl7.org/fhir/R4B/fhirpath.html: "returns true if any code
    in the concept is a member of the given valueset"); a coding outside
    the value set made the whole concept false even when another coding
    was in it;
  - a CodeableConcept with no coding (text only) is not a member (was
    true);
  - a membership that can't be decided (a code system the value set needs
    isn't available, or the check needed a server the options don't allow)
    is empty (was false); the `memberOf` operator is true when any item is
    a member, else empty when any was undecided, else false;
  - a value that isn't a code, string, uri, Coding or CodeableConcept gives
    empty, as before;
  - a bare code, string or uri is checked in the value set's one code
    system (FHIR: "so long as the valueset only contains one codesystem
    ... an error is thrown" otherwise), read from the expansion when there
    is one, as the check reads it; it was never a member;
  - an include that lists its concepts admits those and no others even
    when its code system isn't loaded: a code it doesn't list is not a
    member (the checker said "can't tell");
  - a listed code matches regardless of case when its code system isn't
    case sensitive (`caseSensitive` false or missing), as HL7 Java does;
    it had to match exactly;
  - a terminology check that fails on the device (a value set filter
    whose regex doesn't compile, say) answers a Coding and the
    CodeableConcept around it alike: an error when there's no
    terminology server, undecided when there is one the options don't
    allow (HL7 Java BaseWorkerContext.validateCode). This engine has no
    terminology server client: a check that reaches the server path is an
    error, which `memberOf()` reads as no.
  fhir_validation's required-binding slice discriminators
  (`memberOf '<valueSet>'`) go through this check; its binding checks
  don't.
- `memberOf()` on a JSON Coding or CodeableConcept (fhir_node's JsonNode,
  the model fhir_validation evaluates on) no longer throws in the R4, R5
  and R6 bindings ("type 'JsonNode' is not a subtype of type 'FhirBase'").
- A value set membership the local checker can't decide carries the error
  class `codeSystemUnsupported`, as HL7 Java's ValueSetValidator answers;
  `TerminologyServiceErrorClass` gains the rest of Java's classes.
- `VersionUtilities.isR4BVer('4.3.0')` is true (it was false for every
  4.3 version: only 4.1 matched); `isR5Ver` counts 4.5, R5's pre-release,
  as Java's does; `VersionUtilities.isR4Plus` is new.

## 0.16.5

- **`comparable()` follows the FHIRPath 3.0.0 text.** "Comparable means
  that both have values, and the units are the same (irrespective of the
  system), or both have code and system values, and the system is
  recognized by the FHIRPath implementation, and the codes are comparable
  within that system", and "If either or both inputs are empty, or either
  input is not a single Quantity value, the result is empty ({ })".
  Answers that change:
  - two Quantities with the same free-text unit and no code (3 'tablets'
    and 4 'tablets') are comparable (was false), as `<` already compared
    them;
  - a Quantity with no value is not comparable (was true when the codes
    matched);
  - an empty input or argument, more than one item, or a value that is
    neither a Quantity nor a number gives empty (was false);
  - a number is the Quantity of unit '1' (the Conversion table makes it
    implicit), as the section's examples say: `2 '1'.comparable(3)` and
    `1.comparable(2)` are true (were false).
  HL7 Java gives false in all four cases; fhirpath.js gives false for the
  first, an error for empty or several items, and true for the numbers;
  Firely gives true for the first. test/comparable_test.dart: 5 tests, 4
  fail on 0.16.4.

## 0.16.4

- **A FHIR Quantity with a UCUM time code reads as the FHIRPath calendar
  duration, everywhere it is used as a System Quantity.** FHIR
  fhirpath.html "Use of FHIR Quantity" (R4B 2.9.1.3, R5 2.1.9.1.3):
  "time-valued UCUM units are mapped to the calendar duration units
  defined in FHIRPath, according to the following map: a year mo month d
  day h hour min minute s second e.g. the FHIR Quantity 1 'a' would be
  implicitly converted to the FHIRPath System.Quantity 1 'year'." So an
  Age of 18 'a' is 18 years in `=`, `~`, `<` ..., `+`, `-`, date
  arithmetic, `sum()`, `toQuantity()`, `toString()` ("18 year"),
  `round()`, `abs()`, `lowBoundary()`, `highBoundary()` and
  `comparable()`. Consequences, by the FHIRPath
  3.0.0 calendar rules: `age >= 18 years` is true, `age >= 18 'a'` is
  empty ("1 year = 1 'a' // empty"), `age ~ 18 'a'` is true. The map has
  no 'wk', which stays UCUM. Only FHIR data maps: the literal `1 'a'` is
  still the UCUM year, and `Age.code`, `Age.unit` and `is Age` read the
  data unchanged. HL7 Java does not map; fhirpath.js maps in comparison
  but not in `*` and `/`. A search of the 140 FHIR packages in the local
  cache found no quantity literal in 'a', 'mo', 'wk' or 'd' (the same
  search found 'mm[Hg]' literals, in CQL text in 5 files). Decided with
  Grey 2026-12-25. Other answers that change:
  - `toQuantity(unit)` from a FHIR 1 'a' converts the calendar year: to
    'd' it is 365 (was 365.25, the UCUM year), to 'wk' 52.1429.
  - A FHIR year compared with a unit of another kind (`= 1 'mg'`) is
    empty (was false), as `1 year = 1 'mg'` is.
  - A Range of Ages from 2 'wk' to 1 'a' has no order (`low <= high` is
    empty), so an invariant that needs it true (R4B rng-2) fails on it.
  - With a worker that is not a FhirWorkerContext only a JSON content
    tree maps: such a worker cannot tell FHIR data from values the engine
    made.
- **`*` and `/` with a calendar unit are empty**, as FHIRPath 3.0.0 says
  ("Multiplication involving calendar units (apart from the UCUM default
  unit '1') will return empty", "12 day * 45 'm' // empty", and the same
  for division). `1 year * 1 year` threw; `3 days * 2 'd'` gave a value in
  's2'. Multiplying or dividing by a plain number still works. A calendar
  unit is a keyword the engine made (`1 year`) or FHIR data with a mapped
  UCUM code, never the free-text unit: {2, unit 'weeks', code 'wk'} stays
  the UCUM week.
- **`comparable()` accepts an Age, Duration or other Quantity
  specialisation** (it was false for all of them) and reads the mapped
  units, so it agrees with `=` and `<`: FHIR 1 'a' is comparable with
  `1 year`, not with `1 'a'` (FHIRPath 3.0.0: "1 year.comparable(1 'a')
  // false").
- `toString()` of a FHIR Quantity takes the calendar word from the UCUM
  code, not the free-text unit: `{3, unit 'days', code 'd'}` was "3 days"
  from the display text.
- Time text with an offset (`'12:22+05:00'`) stays not a Time; a test now
  holds it, quoting both FHIRPath 3.0.0 sentences (the toTime() format
  has an offset, the Time type has none).
- arithmetic_test.dart and conversion_sum_log_test.dart asserted HL7
  Java's answers for FHIR Quantities with codes a, h and d; they now
  assert FHIR's mapping. 11 tests fail on 0.16.3.

## 0.16.3

- **Every to...() and convertsTo...() function converts by the item's
  FHIRPath type, as FHIRPath 3.0.0 lists for each.** "If the item is not
  one of the above types, the result is empty" (false for
  convertsTo...()). The engine now reads each item's System type once,
  from FHIR's own mapping (the value types in the published
  StructureDefinitions and fhirpath.html: uri, code, id, markdown ... are
  String; positiveInt and unsignedInt Integer; integer64 Long; instant
  DateTime; Age and the other Quantity specialisations Quantity), and each
  function accepts exactly the types its section names. Each
  convertsTo...() is now computed as its to...() is not empty, so the two
  cannot disagree. Answers that change (checked against the spec over 23
  types and 16 functions, 368 cases; fhirpath.js, fhirpathpy, Firely and
  HL7 Java compared):
  - a date or dateTime that looks like a number (2020) no longer
    converts to Integer or Decimal; a decimal 0 no longer converts to
    Integer;
  - a code, id, uri or markdown converts as a String does
    (`toBoolean()`, `toQuantity()`, `toDateTime()`, every
    `convertsTo...()`); positiveInt and unsignedInt convert as Integers,
    an instant as a DateTime, an Age as a Quantity;
  - `'1'.convertsToBoolean()` is true, as `'1'.toBoolean()` already was;
  - `'2020-01-01'.convertsToTime()` is false, as `toTime()` already was;
  - a Coding's `toString()` is empty (it was the Dart class name);
  - `toTime()` on a number, date or Boolean is empty (it threw);
  - `'true'.toDecimal()` is empty and `true.toDecimal()` is 1.0 (it was
    1), as toInteger() in 0.16.2;
  - a FHIR Quantity with no UCUM code (system http://unitsofmeasure.org
    and a code) is not a System Quantity, so it does not convert:
    `toString()` and `toQuantity()` are empty, `convertsTo...()` false
    (FHIR fhirpath.html, "Use of FHIR Quantity", R4B and R5); fhirpath.js
    and fhirpathpy agree;
  - an empty string, or a lone 'T', is not a Time.
  A wrong argument to `toQuantity()`, `toDate()` or `toDateTime()` is an
  error whatever the input, as it was for an input that converts.
  A leading T is accepted in a time string ('T12:22'), as HL7 Java,
  fhirpath.js and fhirpathpy accept it (the spec is silent).
- **An Age (and every Quantity specialisation) compares and equals as a
  Quantity.** `<`, `<=`, `>`, `>=`, `=` and `~` read only the type name
  Quantity, so an Age compared with `2 'a'` gave empty.
- test/conversion_types_test.dart: 204 tests, 66 of which fail on 0.16.2.
  test_no_arg_fxns.dart and to_date_test.dart asserted HL7 Java's answers
  for the text 'true' and for a uri; they now assert the spec's.

## 0.16.2

- **The text 'true' no longer converts to an Integer.** `'true'.toInteger()`
  gave 1 and `'false'.toInteger()` gave 0. FHIRPath 3.0.0 converts a
  Boolean (true is 1, false is 0) but a String only when it matches
  `(\+|-)?\d+`, otherwise empty. fhirpath.js, fhirpathpy and Firely give
  empty; HL7 Java gives 1, though its own `'true'.convertsToInteger()` is
  false. `true.toInteger()` and a FHIR boolean are unchanged: 1 and 0.

## 0.16.1

- **A String converts to Integer only within the Integer range.**
  `convertsToInteger()`, `toInteger()` and the index of `item()` read a
  String as Dart's 64-bit int, so `'-9999999999'.convertsToInteger()` was
  true and `toInteger()` returned values outside -2^31..2^31-1. They now
  follow FHIRPath 3.0.0: the format `(\+|-)?\d+`, whole (no surrounding
  white space, which Dart accepted), and the Integer range ("whole numbers
  in the range -2^31 to 2^31-1"), as HL7 Java's Utilities.isInteger checks
  it. A leading '+' stays accepted, as the spec's format allows (Java
  refuses it), and leading zeros do not count against the range (Java
  counts them, so its '0000000000001' fails).
- **A negative index is empty, not a crash.** `Patient.name[-1]` threw a
  RangeError. FHIRPath 3.0.0 Indexer: an index outside the collection
  gives an empty collection; HL7 Java's funcItem checks index >= 0.
- HL7 testStringLiteralConvertsToIntegerTooSmall and testIndexer3 now
  pass (known failures 242 -> 240). test/integer_range_test.dart: 24
  tests, 9 of which fail on 0.16.0.

## 0.16.0

- **Breaking, for hosts only.** `IEvaluationContext.conformsToProfile` now
  returns `Future<bool?>`, and its `appContext` may be null. A host can
  answer with a check that takes time (a validator walking the resource),
  and answers null when it cannot find the profile: offline, or not among
  its resources. Null is never read as false, which would say the item
  was checked and failed. A host that answered `false` writes
  `async => false`, or better `async => null` when it has no profiles.
- **Breaking, for hosts only.** `IEvaluationContext.resolveValueSet` now
  returns `Future<FhirNode?>`, so a host can look a value set up the way
  the worker does. A host that answered directly writes `async =>`.
- A host may answer null from `resolveConstant`, `resolveConstantType`,
  `resolveFunction`, `checkFunction`, `executeFunction` and
  `resolveReference`, as HL7 Java's interface documents ("or null, if it's
  not valid"; "null if the function is not known"). An explicit `%name`
  the host answers null for is the same unknown-constant error as with no
  host; so is a null from `resolveConstantType` or `checkFunction` in
  check(), and a null from `executeFunction` is no result, as with no
  host. Hosts that return a value need no change. This lets a host that
  only answers conformsTo() (a validator) leave everything else as it was.
- conformsTo() follows the bound FHIR version's text
  (hl7.org/fhir/R4B/fhirpath.html and hl7.org/fhir/R5/fhirpath.html, read
  2026-12-24). Empty input is empty in every version. Before R5, more than
  one item, or a profile the host cannot find, is an error. From R5 (and
  in the 6.0.0 ballots) both are empty. An empty structure counts as one
  that cannot be resolved. It gave false for any input that was not one
  item, as HL7 Java does; the spec gives a value there.
- Removed `FhirWorkerContext.isAbstractType(List)`, deprecated since type
  checking moved to HL7 Java's rule; nothing in the family called it.

## 0.15.40

- A single item that is not a Boolean, where a Boolean is expected, is
  true: `(0).not()` is false, `('false').not()` is false, `0 and true` is
  true, `iif(0, 'y', 'n')` is 'y', `where(0)` keeps the item. FHIRPath
  3.0.0 Singleton Evaluation of Collections: "IF the collection contains
  a single node AND the expected input type is Boolean THEN The collection
  evaluates to true"; Integer, Decimal and String convert to Boolean only
  explicitly (toBoolean()). We read 0, 1, '0', 'false', 'no' and the like
  as Booleans. HL7 Java, fhirpath.js and Firely agree with the spec. This
  covers not(), and, or, implies, xor, iif(), where(), check() and
  evaluateToBoolean(). HL7 testIntegerBooleanNotTrue now passes.
- evaluateToBoolean() and check() on a boolean element with only
  extensions (no value) now give true, as not(), and and or already did:
  one node with no value to convert "evaluates to true". They gave false.
  Firely agrees; fhirpath.js and fhirpathpy give empty; HL7 Java gives
  false on its element model and fails on its typed model.

## 0.15.39

- Two FHIR Quantities with neither a code nor a unit compare by value:
  `=` and `~` gave empty and false. The port of HL7 Java's qtyEqual and
  qtyEquivalent had turned `left.hasUnit() || right.hasUnit()` into
  "either unit is missing". The spec only says units must be respected
  ("recognizing when units differ"); HL7 Java, fhirpath.js, fhirpathpy and
  Firely all give true. A quantity with a unit against one without stays
  empty for `=`, as HL7 Java and tests-fhir-r4b.xml give. HL7
  testQuantityNoUnitEqual and testQuantityNoUnitEquivalent now pass.
- `~` on two FHIR Quantities with different unit text and no code
  (`1 'tablets'` against `1 'capsules'`) is false; it was true. HL7 Java,
  fhirpath.js and fhirpathpy give false (Firely true).

## 0.15.38

- **Fix: a negative zero did not equal zero.** `'-0.0'.toDecimal() = 0`
  was false and `~ 0` false; both are now true. Decimal `=` compares
  values, not text (FHIRPath 3.0.0: "values must be equal, trailing
  zeroes after the decimal are ignored"), and `~` rounds the written
  values exactly to the least precise one, trailing zeros not counting
  ("Trailing zeroes after the decimal are ignored in determining
  precision"), so `1.10 ~ 1.14` is true (HL7 Java, which counts them,
  says false). All four other engines agree that `-0.0` is `0`.
- **Fix: `~` on complex values was strict equality.** It now compares
  child by child with `~` ("equivalence requires all child elements to be
  equivalent, recursively"), so two HumanNames that differ only in the
  case of `family` are equivalent. HL7 Java walks children the same way;
  all four other engines agree.
- **`=` on complex values now walks children too, and a nested value of
  another FHIR type is not equal**: an extension with `valueString 'x'`
  does not equal one with `valueCode 'x'`. The spec does not settle this
  (both map to System.String); HL7 Java, fhirpath.js and fhirpathpy say
  not equal, Firely says equal. Resources of different types with the
  same fields (a Patient and a Practitioner) are not equal (HL7 Java,
  fhirpath.js, fhirpathpy). Other complex types are not checked by type:
  only HL7 Java says a HumanName is not an Address with the same text, and
  an element model without a type table (JsonNode) names them after the
  element. Nested numbers compare by value whatever their kind (5 and
  5.0). A nested primitive's own extensions count, as before; a nested
  date with only extensions equals another such date.
- HL7's R4B suite: 6 more tests pass (testEqualityNegativeZero1-4,
  testComplexEquality21, testComplexEquality45).

## 0.15.37

- **Fix: `round()` rounded through a double.** `1.005.round(2)` was 1.00
  and `12345678901234567890.5.round()` ended in ...168; they are now 1.01
  and 12345678901234567891. Halves round away from zero, exactly, as
  FHIRPath 3.0.0 says ("a decimal value less than or equal to -0.5 and
  greater than -1.0 will round to -1") and HL7 Java does.
- **Fix: `round()` crashed for a precision above 20.** `1.5.round(21)` and
  `1.5.round(30)` now give 1.5 with that many places. The spec sets no
  upper limit; a precision of 1000 or more gives empty, as in HL7 Java.
- `round()` with a negative precision raises a FHIRPath error ("must be >=
  0 or the evaluation will end and signal an error"), where it crashed with
  a Dart RangeError. HL7's testNegativeRoundPrecision expects empty and
  stays a known failure.
- **`round()` takes a Quantity** and keeps its unit: `(1.25 'kg').round(1)`
  is 1.3 kg. The spec says it "Accepts input types of Decimal, or
  Quantity"; it was refused. (HL7 Java refuses it too.) The type check now
  refuses a non-numerical focus as FHIRPATH_NUMERICAL_ONLY, accepts Age,
  Duration and the other Quantity types (for `abs()` too), and types
  `Observation.value.round(1)` as Quantity or Decimal.
- **Fix: `truncate()`, `floor()` and `ceiling()` returned integers outside
  FHIRPath's Integer range** (-2^31 to 2^31-1). `2147483648.5.truncate()`
  is now empty, as `2147483647 + 1` already was.
- **Fix: huge or tiny values in `round()`, `abs()` and `truncate()`.**
  `round()` of 1e999999999 gave Infinity and now gives empty (HL7 Java and
  fhirpath.js 6.0.0, run 2026-12-22); a tiny value rounds to 0 (HL7 Java
  gives empty). `abs()` is exact: 1e999999999
  stays itself and 1e-999999999 kg no longer becomes 0.0 kg. `truncate()`
  of 1e999999999 crashed and now gives empty.
- HL7's R4B suite: 3 more tests pass (testLargeExponentDecRound,
  testHugeRoundPrecision, testHackerNumberRound).

## 0.15.36

- **Fix: `toQuantity()` made a quantity with no unit.** `5.toQuantity().unit`
  and `'3 \'mg\''.toQuantity().unit` were empty; they are now `'1'` and
  `mg`, as FHIRPath 3.0.0 says ("the UCUM default unit ('1')", and a
  Quantity's unit "is required to be either a valid ... [UCUM] unit or one
  of the calendar duration keywords"). HL7 Java agrees.
- `toQuantity()` keeps the value's precision: `'1.50 \'mg\''.toQuantity()`
  is 1.50 mg, not 1.5 mg. The value is printed as HL7 Java's BigDecimal
  prints it (`+5` and `007` are 5 and 7).
- A string converts only if it matches the spec's toQuantity() format
  (`(\+|-)?\d+(\.\d+)?`, then a quoted unit of one character or more, or
  a word). `'1e3 \'g\''`, `'.5 \'g\''`, `'5. \'g\''` and `'1 \'\''` no
  longer convert, as in HL7 Java.
- **A calendar keyword in a string is a calendar duration.**
  `'1 year'.toQuantity()` is the calendar year `1 year`, and
  `'1 month'.toQuantity()` the calendar month (30 days by FHIRPath's
  table). They were the UCUM year `'a'` and the synodal month `'mo_s'`
  (29.53 days). FHIRPath 3.0.0 does not say this in so many words: an
  unquoted unit can only be a calendar keyword. fhirpath.js, fhirpathpy and
  Firely read it this way; HL7 Java uses `'a'` "until the committee
  decides". So `'1 year'.toQuantity() = 1 year` is now true and
  `= 1 'a'` empty. `'4 days'.toQuantity().toString()` is `4 days`.
- **Fix: a FHIR Quantity with a display unit but no UCUM code compared as
  if the unit were UCUM.** `<`, `<=`, `>` and `>=` against `5 'mg'` gave a
  boolean while `=` gave empty; all now give empty, as does a UCUM-system
  Quantity with no code (read as unit '1', as HL7 Java does). FHIR R4B fhirpath.html
  2.9.1.3: a FHIR Quantity maps to a System.Quantity only "if the FHIR
  Quantity has a UCUM code". This is HL7 Java's `sameUnit`. Two quantities
  with no code still compare by unit (tablets and tablets).
- **Fix: quantities of different dimensions compared as numbers.**
  `5 'mg' < 1 'm'` was true; it is empty, as FHIRPath 3.0.0 says ("units of
  'cm2' and 'cm' cannot" be compared). Quantities are compared in UCUM
  canonical form only when the canonical units match (HL7 Java
  `compareQuantities`).
- **Fix: quantity comparison and equality read the value as a double.**
  Digits past 17 were lost (`100000000000000000001 'mg' > 100000000000000000 'g'`
  was false) and values of 1e21 or more, or below 1e-6, were not converted
  (`0.0000001 'g' = 0.1 'ug'` was empty). They now use the exact value, as
  HL7 Java does, and values too large to write out are not converted.
  Quantity `=` now compares exactly too (`1.0000000000000000001 'g' = 1 'g'`
  was true).
- **Fix: values too large to write out could take minutes or gigabytes.**
  `toQuantity()` on 1e999999999, `toQuantity('g')` on 1e999999999 kg and
  `toQuantity('h')` or `~ 1 day` on 1e999999999 days took seconds to
  never finishing, as did adding one to a time (`@T10:00 + ...`). They now
  give empty (`~` gives false, `convertsToQuantity()` false), as HL7
  Java's isNormalSizeDecimal guard does.
- HL7's R4B suite: 12 more tests pass; testSystemQuantity20 (which expects
  `1 'a'`) joins testSystemQuantity19 on the known-failure list.

## 0.15.35

- **Fix: decimal `lowBoundary()` and `highBoundary()` crashed or gave
  wrong digits when the boundary carried or borrowed.** `9.95.highBoundary(1)`
  and `(-9.96).lowBoundary(1)` crashed; `10.lowBoundary(0)` gave `09`. They
  now give 10.0, -10.0 and 9, following the FHIRPath 3.0.0 examples
  (`1.587.lowBoundary(0) // 1`, `(-1.587).lowBoundary(0) // -2`). The code
  is a port of HL7 Java core 7.0.10 `Utilities.boundaryForDecimal`.
- A decimal written with an exponent in FHIR data (`9.5e2`, `1.5e-3`)
  keeps the precision of its mantissa: `9.5e2` is precise to the tens, so
  its boundaries are 945 and 955. This follows HL7 Java and HL7's tests
  (LowBoundaryDecimalExponent1, HighBoundaryDecimalExponent1). FHIRPath is
  silent on exponents; FHIR R4B asks that precision be kept "for
  presentation purposes" and does not require it in calculations.
  fhirpath.js and Firely read `9.5e2` as exactly 950. These crashed or gave
  values like 92 before.
- A Quantity boundary with a precision below 0 or above 16 is empty, as a
  decimal's already was (HL7 Java). A Quantity with precision 999999999
  built a billion-digit value; with precision -1 it crashed.
- A decimal or Quantity too large to expand (`1e999999999`) gives an empty
  boundary (HL7 Java's size guard); it gave wrong values like 0.50000000999999999.
- 23 HL7 tests pass that were on the known-failure list.

## 0.15.34

- **Fix: `comparable()` was false even for the same unit.** It read a
  Quantity's system and code one level too deep, so both were always
  missing. HL7 Java's `getNamedValue` reads the child itself. Now
  `3 'mg'.comparable(2 'mg')` and `1 'cm'.comparable(1 '[in_i]')` are true
  (HL7 Comparable1 passes). This matters for the R5 Range invariant
  rng-2 (StructureDefinition-Range, hl7.fhir.r5.core 5.0.0), which
  compares `low.lowBoundary()` with `high.highBoundary()` only when they
  are `comparable()`: a range from 3.0 mg to 2.0 mg, or 3 g to 2 mg,
  passed it. (3 mg to 2 mg still passes: the boundaries of 3 and 2 meet at
  2.5, as the rule is written.)
- `convertsToQuantity()` is true for an unsignedInt or positiveInt, which
  `toQuantity()` already converted (Java: `instanceof IntegerType`).
- `toQuantity()` and `convertsToQuantity()` accept an Age, Duration,
  Count, Distance, SimpleQuantity or MoneyQuantity, as Java's
  `instanceof Quantity` does; they gave empty and false.

## 0.15.33

- **Values the engine makes are FHIRPath System values**, as HL7's Java
  engine 7.0.10 marks them (`noExtensions()`). Results of `trim()`,
  `split()`, `join()`, `encode()`/`decode()`, `escape()`/`unescape()`,
  `not()`, `hasValue()`, `round()`, `precision()`, `sum()`, every
  `convertsTo…()`, `$index`, `toQuantity()` and `toDateTime()` of a date
  were FHIR content, so `'a '.trim() is System.String` was false (Java:
  true). 63 places changed, each compared with Java's code.
  `toDateTime()`, `toQuantity()` and a one-item `sum()` also give a new
  System value, as their FHIRPath 3.0.0 signatures say (Java returns its
  own DateTimeType unchanged, and gives empty for a dateTime or instant
  read from content).
  HL7 testResultTypes66 (`Patient.active.not() is Boolean`) now passes.
- The `type()` value for content held in another node class (fhir_node's
  `JsonNode`) is built by the binding without a cast; the bindings from
  fhir_r4/r5/r6_path 0.17.1 do so. `type()`, `abs()` and the boundary
  functions no longer crash on fhir_validation's JSON content.

## 0.15.32

- **Fix: content held in another node class is FHIR content again.** 0.15.31
  treated every node that is not one of the binding's own element classes
  as a System value, so `resource is Patient` and `value.ofType(Quantity)`
  were false on fhir_validation's JSON nodes and its type and value slicing
  failed (measured: 436 of 438 fhir_validation tests pass on 0.15.31, all
  438 on 0.15.32). A `JsonNode` is never a System value now, as HL7 Java's
  `isSystemValue` is false for its validator's own element tree; every
  other node is as the binding says. So `type()` results stay
  `System.ClassInfo` for `ofType` and `as`, and a primitive read from JSON
  is `FHIR.string`, not `System.String`.

## 0.15.31

- **Type names in `is`, `as` and `ofType` are looked up as FHIRPath 3.0.0
  says** (Types and Reflection, Models: the context model first, then the
  System model), as HL7's Java engine 7.0.10 resolves them
  (`FHIRPathEngine.resolveTypeName`). A bare name is the FHIR type when FHIR
  has one, else a System type: `string` is FHIR.string, `String` is
  System.String, `Quantity` is FHIR.Quantity. Names are matched exactly, so
  `FHIR.String` names no type: `as` and `ofType` give an error, `is` gives
  false, as in Java. Before R5 the engine no longer turns case-insensitive
  matching on by itself (Java 7.0.10 doesn't); `doNotEnforceAsCaseSensitive`
  still turns it on.
- **A literal or computed value is never of a FHIR type** (FHIR R4B
  fhirpath.html 2.9.1.2: FHIR.string is a different type to System.String).
  `'abc' is string`, `1 is integer` and `(4 'mg') is Quantity` are false;
  `'abc'.ofType(String)` keeps the string; `(1 + 2) is FHIR.integer` is
  false. A value read from a resource is unchanged: `Patient.name.given` is
  still FHIR.string. fhirpath.js, fhirpathpy and Firely give true for
  `(4 'mg') is Quantity`; HL7's tests and Java give false.
- `as` (operator and function) now filters as `ofType` does, as in Java, so
  `Patient.name.given.as(System.String)` is empty (HL7 testTypeNames 15, 16,
  19 and 20). FHIR R4B fhirpath.html 2.9.1.2 calls that expression valid;
  it still runs without error.
- Content that spelt a FHIR type with a capital now fails as it does in
  every engine measured on 2026-12-20: `value as Code`
  (subscriptions-backport R4 1.1.0) and `ofType(Uri)` are errors in HL7
  Java 7.0.10 and fhirpath.js 6.0.0 and empty in fhirpathpy and Firely;
  none returns the value. Set `fpContext.doNotEnforceAsCaseSensitive` to
  accept them.
- New `FhirWorkerContext.isTypeName`, an exact-case type-name check.
- HL7's R4B suite: 40 more tests pass, all 21 of testTypeNames among them.

## 0.15.30

- **Limits on one evaluation**, ported from HL7's Java engine
  (org.hl7.fhir.core 7.0.10: `ExecutionLimits`, `FHIRPathEngine.checkLimits`
  and `checkLength`, `MAX_REPEAT_ROUNDS`, `RegexTimeout`). An expression
  that runs past a limit is now an error, worded as HL7's messages word it,
  where before it could run for ever or exhaust memory. The limits: 60
  seconds (`FHIRPathEngine.maxExecutionMillis`), a collection of 10,000,000
  items and a string of 10,000,000 characters (`fpContext.maxItems`,
  `fpContext.maxStringLength`), 1,000 rounds of `repeat()`, and 500 ms for
  one regular expression (`fpContext.regexTimeoutMillis`). 0 or less turns
  a limit off. An evaluation started inside another spends the outer
  budget. `trace()`'s log stops at the string limit and ends with an
  ellipsis, and `evaluateToString()` is held to the string limit.
- **A regular expression runs in a worker isolate**, so one that never ends
  (`'aaaa…!'.matches('^(a+)+$')`) can be stopped at its deadline. On the web
  there are no isolates, and a match there has no deadline.
- **`distinct()` and `isDistinct()` key primitive values** rather than
  comparing every pair, as HL7's Java engine does, when no item is a
  decimal, Quantity, date, dateTime, instant or time. The answers are the
  same.
- **`repeat()` evaluates its expression as at the start of an expression**,
  as HL7's Java funcRepeat does: in `1.repeat($this + 1)`, `$this` is the
  item. It gave empty. HL7's testRepeat6 (`(1 | 2).repeat($this).count() =
  2`) now passes.
- The time and size checks cost about 10%: a million-item `select()` took
  1,187 to 1,216 ms against 1,072 to 1,092 ms before (fastest of 7 runs,
  measured 2026-12-20).
- HL7's hacker tests: 36 of 50 pass, from 13. Of the 14 still failing, 4 are
  regular expressions HL7 Java answers false and this engine stops at
  500 ms; 2 build a million items, which this engine does not do within
  HL7's one-second limit; 8 are number and date edge cases.

## 0.15.29

- **`toDate(format)`, `toDateTime(format)`, `convertsToDate(format)` and
  `convertsToDateTime(format)`** read a string by a template. FHIRPath 3.0.0
  (hl7.org/fhirpath/STU3/en, read 2026-12-19), verbatim: "'150124'.toDate('ddMMyy')
  // returns @2024-01-15" and "'12-27'.toDate('MM-yy') // returns @2027-12".
  The parser refused the argument. The codes come from that page's
  Date/DateTime String Format Codes table: every code it marks required
  (yyyy, MM, dd, hh, HH, mm, ss, S, a, Z) and the optional number codes
  (yy, M, d, h, H, m, s). yy reads 00-49 as 2000-2049 and 50-99 as
  1950-1999, the table's "common approach". Month names (MMM, MMMM) and
  time-zone names (z), marked optional there, are not read: a template
  with one gives empty. a (AM/PM) is read in English only.

## 0.15.28

- **A calendar duration added to UCUM 'a' or 'mo' is empty** (`1 'a' + 1 day`
  was 366.25 days). FHIRPath 3.0.0: "Quantity addition with month or year
  units requires explicit conversion, otherwise the result is empty." HL7
  Java, Firely and fhirpath.js give empty. `1 'a'.toQuantity('days') + 1 day`
  is 366.25 days.

## 0.15.27

Each change follows a rule or worked example in FHIRPath 3.0.0
(hl7.org/fhirpath/STU3).

- **String functions on a non-String are an error.** `1.upper()`,
  `true.length()`, `@2014.startsWith('2')` and `35.matches('3')` gave
  empty or matched the number's text; String Manipulation says "an item
  that is not a String" ends the evaluation with an error.
- **`lastIndexOf()` is added** (`'abcdefg'.lastIndexOf('bc')` is 1; an empty
  substring gives the string's length).
- **An argument that takes one value is an error when it has several, or
  the wrong type.** `split(',' | ';')` used the first separator,
  `startsWith('a' | 'b')` gave false, `lowBoundary('a')` ignored the text,
  `substring('1')`, `skip('1')` and `round(1.0)` went through. This covers
  the string functions, `join`, `skip`, `take`, `round`, `power`, `log`,
  `lowBoundary`, `highBoundary`, `toQuantity` and `extension`.
- **`~` on calendar durations converts to the coarser unit and rounds**:
  `1 year ~ 11 months` and `1 week ~ 8 days` are true, as the spec's example
  works it.
- **A number added to a Quantity is empty unless the unit is '1'**:
  `2 + 2 'cm'` is empty, as the spec's example says (it was 4 'cm', as HL7
  Java gives). `5 '%' + 1` is still 105 '%'. A sign is not addition:
  `-(2 'mg')` is -2 'mg'.
- **`toQuantity(unit)` and `convertsToQuantity(unit)`** take the unit
  argument: `52 'cm'.toQuantity('m')` is 0.52 'm', `1 'a'.toQuantity('d')`
  is 365.25 'd', `1 year.toQuantity('month')` is 12 months. The parser
  refused the argument. Between calendar and UCUM time units the conversion
  runs in the source's own system, as the spec says:
  `182.5 days.toQuantity('a')` is 0.5 'a' and `1 year.toQuantity('a') = 1 'a'`
  is true.
- **`true.toQuantity()` is 1.0 '1'** and `false.toQuantity()` 0.0 '1', as
  the spec says; both were empty.
- **Adding a calendar duration and a UCUM time gives calendar units**:
  `60 's' + 2 minutes` is 180 seconds and `4 days + 1 'd'` is 5 days (they
  were 's' and 'd').
- **`lowBoundary()`/`highBoundary()` on a Date return a Date**, default to 8
  digits (`@2014.lowBoundary()` is @2014-01-01, not a DateTime with an
  hour), and are empty past 8 digits.
- Eleven HL7 tests now fail on purpose and are listed in
  `test/hl7_fhirpath_tests/known_failures.tsv`: testQuantityArithmetic34-39
  and 42-45 expect a number to add to any Quantity (`1 'mg' + 1` is 2 'mg'),
  and testSystemQuantity16 expects `(4 days + 1 'd').unit` to be 'd'; both
  contradict the spec's examples.

## 0.15.26

- **String functions on several strings are an error.** `indexOf`,
  `substring`, `startsWith`, `endsWith`, `contains`, `upper`, `lower`,
  `replace`, `matches`, `matchesFull`, `replaceMatches`, `length`,
  `toChars`, `encode`, `decode`, `escape`, `unescape`, `trim` and `split`
  on more than one item gave empty or used the first item; FHIRPath 3.0.0
  String Manipulation says the evaluation ends with an error. `join()`
  still takes a collection.
- **`lowBoundary()`/`highBoundary()` at 10 and 12 digits on a DateTime**
  stop at the hour and the minute (`@2014-01-01T08:30Z.highBoundary(10)` is
  `@2014-01-01T08Z`). 10 cut at the day and 12 threw.
- **Calendar years and months follow the FHIRPath 3.0.0 table** (1 year =
  12 months or 365 days, 1 month = 30 days):
  - `1 year + 12 months` is empty, as the spec's example says (it was 24
    months, as HL7 Java gives).
  - `1 year = 12 months` is true and `(1 year | 12 months)` is one item;
    both overflowed the stack, as did `2 'foo' = 2 'foo'`.
  - `<`, `>`, `<=`, `>=` convert too: `6 months > 1 year` is false (the
    spec's example) and `1 year <= 2 days` false. HL7's test file expects
    empty for `1 year < 2 months`, `1 year > 2 months` and
    `1 year <= 2 days`; those three are known failures. A calendar year or
    month against UCUM `'a'` or `'mo'` stays empty.
  - `comparable()` is true for two calendar durations, as equality now
    succeeds for them.
  - Six HL7 tests that overflowed now pass, and two that gave empty
    (`1 year < 2 years`, `2 years >= 2 year`). HL7's
    `(1 year + 6 months) = 18 months` stays a known failure: the spec
    makes the sum empty.

## 0.15.25

- **`highBoundary()` on an hour-only DateTime ends at minute 59**, as the
  FHIRPath 3.0.0 example says: `@2014-01-01T08.highBoundary(17)` is
  `@2014-01-01T08:59:59.999` (with the widest timezone, -12:00, when none
  is given). It was `08:00:59.999`, which HL7's FHIR test file and HL7 Java
  give because "T08 is not legal in FHIR"; Firely SDK 5.13.4 and
  fhirpath.js 6.0.0 follow the specification. The two HL7 tests that
  expect 08:00 are now known failures.

## 0.15.24

Three FHIRPath 3.0.0 rules the engine did not follow.

- **A conversion on several items is an error.** `('1' | '2').toInteger()`
  gave empty and `('1' | '2').convertsToInteger()` gave false; every
  `to...()` and `convertsTo...()` function now ends with an error, as the
  Conversion section says (`toString()` already did). Firely SDK 5.13.4
  does the same.
- **`sum()` adds Quantities**, as the spec's example
  `( 1.0 'mg' | ... | 5.0 'mg' ).sum() // 15.0 'mg'` shows; it threw.
  Units convert as they do for `+`: `(1 'g' | 500 'mg').sum()` is
  `1500 'mg'`, as in fhirpath.js 6.0.0. FHIR's Quantity kinds (Age,
  Duration, Distance, Count, SimpleQuantity, MoneyQuantity) count as
  Quantities, so two Ages sum, and `+` and `-` now take them on either
  side (they refused them), including a date plus or minus a Duration. A Quantity with no value makes the total empty. A
  Quantity mixed with a number is still an error.
- **`log()` of a zero or negative number, or to a zero or negative base, is
  an error**, as the spec says; `16.log(0)` gave `-0.0` and the others gave
  empty. Firely SDK 5.13.4 raises an error for each. Base 1, which the spec
  does not cover, still gives empty.

## 0.15.23

The 0.15.22 rule for a FHIR primitive with extensions but no value, carried
to the functions and operators it had not reached. Each choice was checked
against HL7's Java engine (core 7.0.10, and the 6.0.22 copy the Android
FHIR SDK uses), Firely SDK 5.13.4, fhirpath.js 6.0.0 and fhirpathpy 3.0.3,
run side by side on 2026-12-18.

- **Math, conversion and boundary functions on it give empty.** `abs()`,
  `round()`, `truncate()`, `precision()`, `lowBoundary()` and
  `highBoundary()` threw (a value-less date's `lowBoundary()` crashed with
  a RangeError, its `precision()` said 0); `toString()` gave `''`;
  `toQuantity()` and `toBoolean()` gave an item with no value.
- **`sum()` gives empty when any item has no value** (it gave a number with
  no value, or crashed with a null-check error), as fhirpath.js and
  fhirpathpy do. Every item is still type-checked first, so a string in
  the list is an error as before.
- **`<`, `>`, `<=` and `>=` with it give empty**; for numbers and strings
  they gave false (dates already gave empty).
- **`convertsTo...()` on it is false**; it was true for most types. No
  spec sentence covers this; false is what Firely, fhirpath.js and
  fhirpathpy return (HL7 Java says true).
- **On a missing element, `convertsTo...()` and `precision()` give empty**,
  as FHIRPath 3.0.0 says; `convertsTo...()` gave false and `precision()`
  threw. `precision()`'s error for several items now names `precision`.
- **An empty or value-less argument gives empty** for `round()`,
  `lowBoundary()`, `highBoundary()`, `split()`, `encode()`, `decode()`,
  `escape()` and `unescape()`, as FHIRPath 3.0.0 says for an empty
  argument. With `{}` these threw (the five string functions with a Dart
  StateError); with a value-less argument `round()` threw and the
  boundaries ignored it.
- **Unchanged:** `=`, `!=` and `~` (every engine above agrees: `= 3` is
  false, `!= 3` true), and `and`, `or`, `not`, which read it as true by
  FHIRPath 3.0.0 Singleton Evaluation, as Firely does.

## 0.15.22

One rule for a FHIR primitive that has extensions but no value (JSON
`"_family": {"extension": [...]}` with no `"family"`). It has no FHIRPath
value (FHIR R5 fhirpath.html, getValue(): "Otherwise the return value is
empty"), so wherever its value is read it is an empty collection, and the
FHIRPath 3.0.0 rule for an empty one applies. The element itself is still
there: `exists()` is true and `count()` counts it.

- **String functions on it give empty.** Before, each did its own thing:
  `length()` was 0, `startsWith('')`, `endsWith('')` and `contains('')`
  true, `indexOf('')` 0, `matches('.*')` false, `replace('', 'x')` and
  `replaceMatches('.*', 'x')` gave a string, `join(',')` gave `'null'`.
  This covers every String Manipulation function the engine has.
- **As a string function's argument it is empty too**: `'abc'.startsWith(x)`
  with a value-less `x` was true and is empty.
- **The math operators give empty**: `family + 'x'` was `'nullx'`, and
  `multipleBirth + 1`, `- 1`, `* 2`, `div 2`, `mod 2` and
  `-multipleBirth` crashed with a Dart null-check error, and
  `birthDate + 1 'day'` was an error. Two or more items, even when one
  has no value, are still the more-than-one-item error.
- **`&` reads it as `''`**, as for any empty operand (unchanged).
- **A value-less boolean or other non-string given to `matchesFull()` is
  empty**, not the type error 0.15.21 gave: it has no value to be the
  wrong type.
- **`join()` follows its section**: `('A' | 'B' | 'C').join()` is `'ABC'`
  (it would not parse: the separator was required), an empty input gives
  empty (was `''`), an item with no value adds nothing, and an item that
  is not a string is an error ("takes a collection of strings"; it was
  turned into text: `(1 | 2).join(',')` was `'1,2'`).

Not changed: `=`, `~`, `!=` and `<` with a value-less operand still compare
it as before (`family = ''` is false).

## 0.15.21

`matchesFull()` follows the released FHIRPath 3.0.0 (hl7.org/fhirpath/STU3,
matchesFull). Not Java's: validator_cli 7.0.10 does the last four the old
way.

- **The whole value must match.** It checked only the start, so
  `'N8000123123'.matchesFull('N[0-9]{8}')` was true (the page's own example
  says false) and `'bad id!'` passed FHIR's id pattern. The pattern is now
  tested with `^` and `$` around it, as the page defines it.
- **The optional flags parameter**: `i` (ignore case) and `m` (`^` and `$`
  also match at line breaks). Because `^` and `$` surround the pattern,
  with `m` one whole line is a complete match:
  `'first line\nsecond line'.matchesFull('second line', 'm')` is true. Any
  other flag is an error.
- **An empty input or an empty regex gives empty**; both were false.
- **Several input items, or an input that is not a string, are an
  error** (String Manipulation: "If there is more than one item, or an item
  that is not a String, the evaluation of the expression will end and
  signal an error"). Both were false or matched as text:
  `123.matchesFull('1.3')` was true.
- **A string primitive with extensions but no value gives empty**: it has
  no String to match (FHIR R5 fhirpath.html, getValue() and hasValue()). It
  was false. A non-string one, such as a valueless `active`, is still an
  error.
- **xhtml counts as a String**, as in Java's list and the core xhtml
  definition (its value is `System.String`). So `Narrative.div` works with
  matchesFull and with the other string functions that check the type
  (`length()`, `substring()`, `indexOf()`, `contains()`, `startsWith()`,
  `endsWith()`, `upper()`, `lower()`, `replace()`, `replaceMatches()`,
  `toChars()`), with `+` and `&`, and with `<` `>` `<=` `>=`; these were
  empty or an error. Java gives the same results.
- **An invalid pattern is a FHIRPath error**, not a raw Dart
  `FormatException`. A pattern that is invalid on its own, such as
  `'a)|(b'`, stays invalid inside the markers.
- **An empty input gives empty before the flags are read**, as HL7's
  fhirpath.js does; the spec orders neither rule.
- **The empty string is matched like any other value**:
  `''.matchesFull('.*')` is true (was false). An empty regex (`{}`) gives
  empty; the empty string as a regex (`''`) matches only `''`.

## 0.15.20

Fixes to match the released FHIRPath 3.0.0 (hl7.org/fhirpath/STU3). The
first two are not Java's: validator_cli 7.0.10 does both the old way.

- **No maths on UCUM special units.** `+ - * /` with Cel, [degF], [pH], B
  and the other special units give empty, as the Math section says
  ("Attempting to operate on quantities with invalid or "special" units will
  result in empty"). `37 'Cel' + 1 'Cel'` was 38 'Cel', `2 'Cel' * 2` was
  4 'Cel', and `2 'Cel' * 2 'm'` threw. Comparing still works:
  `23 'Cel' = 73.4 '[degF]'` is true. Requires ucum 0.10.1 for
  `UcumService.isSpecialUnit`.
- **Strings are counted in characters (Unicode scalar values), not UTF-16
  halves.** `length()`, `indexOf()`, `substring()`, `toChars()` and
  `replace('', ...)` treat an emoji or other character outside the Basic
  Multilingual Plane as one character: `'🔥'.length()` is 1 (was 2),
  `'a🔥b'.indexOf('b')` is 2 (was 3), and `'a🔥b'.toChars()` no longer
  splits the emoji in two. The same holds for string comparison and
  `sort()` ("based on the Unicode value of the individual characters": an
  emoji sorts after U+FFFF), `matches()`, `matchesFull()` and
  `replaceMatches()` (`.` matches a whole emoji), and `split('')`.
- **Invalid units are refused like special units**, by the same sentence:
  `2 'foo' + 2 'foo'` was 4 'foo' and is empty.
- **A sign is not maths.** `-40 'Cel'` is still -40 'Cel' (Unary operators:
  "If the value is a Quantity, the unit remains unchanged"); a written
  `0 - 40 'Cel'` is empty.
- **`substring()` with a zero or negative length is `''`**, the page's
  example (`'abcdefg'.substring(3, 0) // ''`); it was empty.
- **`encode()` and `decode()` use the string's UTF-8 bytes** (a string "is
  UTF-8 encoded"): `'é'.encode('hex')` is `c3a9` (was `E9`), hex is in
  lowercase as the page says, `'🔥'.encode('base64')` works (it threw),
  and `encode('ascii')`, which gave nothing, replaces each character above
  127 with `?`.
- **`decode()` of content that is not valid UTF-8, or of bad hex or base64,
  is empty** ("If the content being decoded is not a valid UTF-8 value, the
  result will be empty"). `'ff'.decode('hex')` was 'ÿ'. Malformed hex or
  base64 (`'gg'`, `'/w=='`), which threw, is also empty: no sentence covers
  it, and empty follows the UTF-8 rule.
- **Patterns written for Java or PCRE keep matching by character.** FHIR
  patterns use identity escapes and stray brackets (`\@` in sliceName,
  `\'`, a lone `]`, `[\d\w-.]`) that Dart's Unicode mode refuses; they are
  rewritten to the same meaning first. `\p{L}` (Java and PCRE) and
  `\u{1F525}` (Unicode-mode only; Java and PCRE refuse it) are kept whole, so all 26 patterns in the R4, R5
  and cached IG definitions run in Unicode mode with unchanged results on
  936 sample strings.

## 0.15.19

- Requires ucum 0.10.0, its port of Ucum-java 1.0.11 and 1.0.12. Quantity
  arithmetic now gives Java's digits where it didn't: `6 'mg' / 2 'mg'` is
  3.0 (was 3.00) and `12 'cm2' / 3 'cm'` is 0.040 (was 0.04). The other
  1,767 tests are unchanged.

## 0.15.18

- `check()`, which works out the type of an expression's result without
  running it, is now HL7's Java type checker (org.hl7.fhir.core 7.0.10:
  FHIRPathEngine.check, executeType, evaluateFunctionType, operateTypes
  and getChildTypesByName). It failed on any expression that read a field
  (`name` threw "Invalid arguments passed to executeType"). On 258
  expressions, with the R4B definitions and Java's setting for
  polymorphic names, it gives Java's result for every one, errors
  included; `test/check_types_test.dart` holds them, generated from Java
  by `tool/check_types/`. What changed:
  - A field gives its own type and whether it is a list, from the
    definition: `name` is an ordered list of HumanName, `id` is `id`.
    An unknown name is an error ("FHIRPATH_UNKNOWN_NAME").
  - A context with a path (`Patient.name`, `Observation.value`) is read
    as Java reads it. It failed for every expression.
  - A resource's type name inside one of its elements is that resource
    (`contact.select(Patient.gender)`), as in Java's isAncestor. It was
    an unknown name.
  - A type name means a type, never a profile, as Java's TypeManager
    finds it: the definition whose `type` is that name.
  - Each function's parameters are typed in the context Java gives them
    (`$this` is the item for `where`, `select`, `exists`, `all`,
    `repeat`, `iif`, ...), and each function's result type is Java's:
    `select()` and `repeat()` give their parameter's type, `children()`
    and `descendants()` the types of every child (including an element
    that repeats another, such as `Questionnaire.item.item`),
    `resolve()` a Resource, `extension(url)` the extension's definition
    (and a relative url the part of a complex extension), `join()` a
    String. Functions that need a string, a number or a date check
    their input as Java does. A function at the start of a check() with
    no context, such as `today()` or `repeat(1)`, is typed.
  - A Reference keeps the types it may point to (`getTargets()`), from
    the definition's targetProfile.
  - Type guards: inside `and`, `or`, `implies` and `iif()`, a test such
    as `$this is boolean` narrows the type of `$this` for the rest of
    the condition, as in Java. A profile name (`SimpleQuantity`) does
    not narrow.
  - Arithmetic result types follow Java's arithmeticTypes: an operator
    on types that can't combine (`active + 1`, `birthDate + birthDate`)
    is an error.
- The FHIRPath built-in type names are `http://hl7.org/fhirpath/System.X`
  (`TypeDetails.FP_String` is `http://hl7.org/fhirpath/System.String`, and
  so on), as HL7's definitions and Java's engine write them. They were
  `http://hl7.org/fhirpath/X`, which never matched the types read from a
  definition. Code that compares type names with the old text needs the
  new one.
- `getResourceNames()` lists resources only. It listed the `name` of
  every cached canonical resource, so data types, profiles and value
  sets came back as resource names. It now takes loaded
  StructureDefinitions of kind resource and derivation specialization,
  as Java's BaseWorkerContext.generateResourceNames does.
- `IWorkerContext.getChildTypesByName` takes an optional `focus` (the
  type navigated from), as Java's does. A class that implements
  IWorkerContext itself must add the parameter.
  `FhirWorkerContext.isAbstractType(List)` is deprecated: it answered
  true for several types and for Resource, where Java's answers false.
- Still different from Java's check():
  - Error messages give the message key and its arguments, not Java's
    sentence (the same is true when evaluating).
  - Java's type warnings (a list where one item is expected, an unknown
    extension) are not kept.
  - Java's host-service `paramIsType` and document functions are not
    ported, and `hasTemplateIdOf()` is not parsed.
  - `timeOfDay()` and `sum()`, which Java does not have, are typed here
    (Time; the input's type).
  - Names like `deceasedBoolean` are accepted by default here
    (`allowPolymorphicNames` is true); Java's default is false.

## 0.15.17

- `coalesce(value, ...)`, from FHIRPath 3.0: it returns the first of its
  arguments that is not empty, or empty if all are. Each argument is
  evaluated against the focus, and arguments after the first non-empty
  one are not evaluated. It takes one or more arguments; its type is the
  union of theirs. As HL7's Java engine (org.hl7.fhir.core 7.0.10,
  funcCoalesce) does it; `test/coalesce_test.dart` holds 24 expressions,
  among them the specification's examples, with Java's results.

## 0.15.16

- Each expression node starts where HL7's does. The lexer moved its
  location only over whitespace, never past a token, and nodes held the
  lexer's own location object rather than a copy: in `code.coding.system`
  every step started at column 1. As in org.hl7.fhir.core 7.0.10 (and master):
  FHIRLexer.next copies the start location and moves on by the token's
  length, skipWhitespaceAndComments moves on by each character it
  skips, and parseExpression gives each node a copy of the location it
  starts at; an indexer starts at its `[`.
- An unknown function is "The name X is not a known function name", as
  HL7's parser says it (was "not a valid function name").
- The parser is org.hl7.fhir.core 7.0.10's parseExpression, as written:
  - A sign and its operand are one value before the operators are read:
    `-1 + 2` is `(-1) + 2` and `5 * -2` is `5 * (-2)`, and they print so.
    A sign with operators after it was kept apart from them by special
    cases in the precedence code, which are gone. A sign must be followed
    by a number (`--1` is "Found -- expecting a number").
  - An operator after an indexer applies to the whole expression:
    `name[0].family = 'x'` put the `=` on the `[0]`.
  - A node ends where its first token does (a function was one token
    late, at its `)`), and a group built for precedence keeps its
    operator's place.
  - More than 100 levels of nesting is "The expression is nested too
    deeply (more than 100 levels)", and more than 1,000 operators in a
    row is "The expression has too many operators in a row (more than
    1000)" (MAX_OPERATOR_CHAIN). Checking, printing and evaluating a
    chain recurse along it: 20,001 terms overflowed the stack, and
    isValid() did not catch it.
  - A backquoted name was never checked for (`startsWith('')`), so "Found
    X expecting a token name" was never raised.
  - "Path cannot be empty" carries its place (`Error @1, 1: ...`), and
    parse() rejects trailing tokens before it checks the tree, as Java
    does.
- A sign is Java's 0 - x and 0 + x, through the operators below:
  `-120.highBoundary(2)` is `-120.50`, `-1 is Integer` is true (it was
  false: the result was a FHIR integer), and `+'a'` is an error, as in
  Java (it gave `'a'`). Evaluating a parsed sign no longer changes the
  tree: a second evaluation of the same `-1` failed with "Unsupported
  unary operator".
- The arithmetic operators `+ - * / div mod &` are org.hl7.fhir.core
  7.0.10's (opPlus, opMinus, opTimes, opDivideBy, opDiv, opMod,
  opConcatenate and the Quantity helpers they call):
  - Every result is a System value, as Java's `.noExtensions()` makes
    it: `(1 + 1) is Integer` and `('a' & 'b') is String` are true, and
    `(1 + 1).type().namespace` is System (all were FHIR).
  - Numbers are exact decimals with Java's scale (java.math.BigDecimal,
    ported as JavaBigDecimal): `0.1 + 0.2` is 0.3 (was
    0.30000000000000004), `1.0 + 1.00` is 2.00, `2.50 * 2` is 5.00,
    `0.0000001 * 1.0` is 1.0E-7.
  - Integers are 32-bit: `2147483647 + 1` and `46341 * 46341` are empty
    (they gave 2147483648 and 2147488281), and `-2147483648 div -1` is
    empty.
  - `div` and `mod` truncate toward zero, the remainder taking the
    dividend's sign: `-10 mod 3` is -1 (was 2), `-5.5 mod 0.7` is -0.6
    (was 0.09999999999999964), and `-7.5 div 2` is the integer -3 (was a
    decimal).
  - Quantities add, subtract, multiply and divide as Java's do: a plain
    number or a unit of '1' takes the other side's unit (`5 'mg' + 2` is
    7 'mg', `2 * 5 'mg'` is 10 'mg', `5 '%' + 1` is 105 '%'); the same
    dimension in different units goes to the finer one (`3 'm' + 3 'cm'`
    is 303 'cm'); a calendar year and month go together (`1 year + 6
    months` is 18 'months'), and a calendar keyword is kept (`4 days + 1
    day` is 5 'days'); different dimensions are empty. All of these were
    errors, or `5 'mg' - 2 'mg'` was empty.
  - A time takes hours, minutes, seconds and milliseconds, wrapping at
    midnight, as Java's timeAdd and TimeType.add do (`@T23:30 + 1 hour`
    is 00:30:00; `@T10:00 + 1.5 seconds` is 10:00:01.500). It was an
    error. Not Java's on a negative exact multiple: Java borrows one too
    many and gives `@T10:00 - 60 minutes` as 08:60:00 and `@T00:00 - 24
    hours` as 24:00:00, outside the range FHIRPath N1 4.1.6 gives a Time
    (00:00:00.000 to 23:59:59.999); here they are 09:00:00 and 00:00:00.
  - Quantities in Cel or [degF] add only to the same unit: `1 'Cel' + 1
    'K'` is empty, as in Java, whose ucum refuses a unit with an offset
    from zero. The ucum package converts a bare Cel through K so that
    temperatures compare; without this check they added (275.15 K).
  - Date and dateTime arithmetic keeps its rules from 0.15.14 and
    0.15.15 (FHIRPath N1 where it differs from Java); its result is now a
    System value.
  - Division is not Java's. Java divides numbers, and a Quantity by a
    number, in UCUM's Decimal, which keeps the operands' significant
    figures: `1 / 3` is 0.3, `1.2 / 1.8` is 0.67, `5 'mg' / 3` is 2 'mg'.
    FHIRPath N1 4.1.4, verbatim: "The Decimal type represents real values
    in the range (-10^28+1)/10^8 to (10^28-1)/10^8 with a step size of
    10-8 ... must provide at least the range and precision defined here."
    A double (as before) cannot hold that range to 10^-8 either
    (`100000000000.00000001 / 1` lost its last digit). Here the quotient is
    exact decimal division rounded half-even to 34 significant digits
    (java.math.BigDecimal.divide with MathContext.DECIMAL128, checked
    against it on 1,400 pairs), written without an exponent: `1 / 3` is
    0.3333333333333333333333333333333333, `10 / 4` is 2.5, `0.00000001 / 3`
    is 0.000000003333333333333333333333333333333333. A Quantity divided by
    a Quantity goes through UCUM, as before and as in Java.
  - Measured: 159 expressions give what validator_cli's FHIRPathEngine
    gives, value, type and System flag alike (test/arithmetic_test.dart);
    150 of them failed before. Not the same as Java, known: messages are
    the worker's (with this package's default worker, the message key);
    the ucum package's decimals carry more or fewer places than Java's
    (`6 'mg' / 2 'mg'` is 3.00, Java 3.0; `5 'mg' / 1 'g'` is 0.005, Java
    0.0050; `5 / 2 'mg'` is 2500.00, Java 2500.00000), and its error text
    differs (`5 'mg' * 2 'foo'`);
    `abs()` of an integer is an integer here and a decimal in Java;
    string results are not checked against an execution limit (Java's
    ExecutionLimits are not ported).
- A quantity literal is a System.Quantity whose unit is its UCUM code
  or calendar word (`5 'mg'` has unit mg; it had none).
- A wrong parameter count is reported where the function starts, as
  Java's checkParamCount does (it was the lexer's place after the `)`),
  and a choice of two counts says "requires 0 or 1 parameters".
- Constants print as 7.0.10's ExpressionNode.toString prints them: a
  quantity with its unit (`5 'mg'`, was `5 'null'`) and with no unit
  when it has none (`5 ''` is `5`, was `5 ''`), and a string escaped as
  FHIRPath writes it (`'a\'b'`, was `'a'b'`).
- A quantity's unit reads its escapes as a string does: after an escape
  it moved on by one character too few, so `1 'a\'b'` had the unit a''b
  and `1 'a\\b'` was "Unknown FHIRPath character escape \b". A delimited
  identifier reads them the same way: `\u` was read in base 32, so
  ``Patient.`\u006eame` `` found nothing. Strings, units and delimited
  identifiers all follow FHIRPath N1 4.1.2: the listed escapes, and a
  backslash before anything else is dropped (`'\p'` is p, `'\u005'` is
  u005). Java throws "Unknown FHIRPath character escape" and "Invalid
  FHIRPath unicode escape" for those.
- FHIRLexerException.toString no longer adds the place to a message
  that already starts with it ("Error @1, 3: Found -- expecting a number
  (@char 3)").
- PathEngineException.rep and PathEngineError.rep write a place as
  7.0.10's PathEngineException does: `(@line 2 char 2)`, with no comma.
  With no place, Java adds the expression only when there is none to add
  (Utilities.noString): a message with an expression and no place ends
  with nothing more (it ended with `(@~expression)`).
- Measured against the validator_cli 7.0.2 jar (built on core 7.0.10):
  its own FHIRPathEngine.parse on 73 expressions, dumping each node's
  kind, start, end and operator place and the printed tree, gives the
  same as ours on all 73. Also measured through fhir_validation's slicing
  discriminators, whose errors carry these places and texts.
- Not changed: `union()`, `combine()` and `join()` take the parameter
  counts they did; Java's `union` and `combine` require one and its
  `join` takes none or one. `coalesce()` is not a function here; Java
  has it.

## 0.15.15

- `toDate()` and `convertsToDate()` as FHIRPath N1 5.5.4 and HL7's
  FHIRPathEngine (asFHIRPathDate): a string converts only in the form
  YYYY[-MM[-DD]] and only for a real date (`'2025-03-07'.toDate()` gave a
  DateTime, and `'x2025y'.convertsToDate()` was true); a dateTime or instant
  gives its date part; another type gives empty, not an error. With
  fhir_r4/r5/r6 0.15.x the date part of a UTC time prints with a stray
  `TZ` (`@2016-12-31T10:00:00Z.toDate()` gave `2016-12-31TZ`, which
  equals no date); fhir_r4/r5/r6 0.16.0 write `2016-12-31`.
- `convertsToDateTime()` and `toDateTime()` test the whole string with the
  Java reference's DATE_TIME_REGEX (it found a date anywhere in the
  string; `'2015T'.toDateTime()` gave a value). As in Java, only a
  string, code or markdown converts; another type gives empty, not an
  error. `convertsToDateTime()` is false for a date that does not exist
  (`'2025-02-30'`), as N1 5.5.5 says ("is not convertible to a
  DateTime"); it was true. HL7's Java engine also says true there. Both
  need fhir_r4/r5/r6 0.16.0 (use the 0.16.0 bindings): with 0.15.x,
  `'2025-02-30'.convertsToDateTime()` is still true and `toDateTime()`
  still gives the impossible `2025-02-30`.
- Date arithmetic, as FHIRPath N1 6.7 says, where HL7's Java engine
  (validator_cli, core 7.0.2) differs as noted:
  - Adding months or years ends on the month's last day when it lacks the
    day (`@2025-01-31 + 1 month` gave 2025-03-03; Java agrees).
  - An amount finer than the value is first converted to the value's
    precision, dropping what is left over toward zero (N1 6.7.1, 6.7.2,
    with N1's own example): `@2016 + 365 days` is 2017, `@2025-01 + 30
    days` is 2025-02, `@2025-01 - 45 days` is 2024-12, `@2014 - 23
    months` is 2013. They gave 2016, 2025-01, 2024-11 and 2012, as Java
    does.
  - A Date takes only years, months, weeks or days (N1 6.7.1):
    `@2025-03-07 + 24 hours` is an error (it gave 2025-03-08, as Java
    does).
  - Every value adds on its own clock, field by field (N1 6.7, hour:
    "added to the hour component, with each 24 hour block counting as a
    calendar day"); a value with no offset gets none, as before. Java
    adds in the machine's zone and writes its offset: in New York it
    gives `@2025-03-08T12:00:00 + 24 hours` as `2025-03-09T13:00:00-04:00`
    (`12:00:00` here) and `@2025-03-08T20:00:00Z + 1 day` as `19:00:00Z`
    (`20:00:00Z` here); in Apia `@2011-12-29 + 1 day` is 2011-12-31 in
    Java (2011-12-30 here).
  - An offset keeps its minutes (`+05:30` + 1 hour came back `+05:00`).
  - A fraction keeps its length (`.1234` + 1 ms is `.1244`; it was
    `.5240`).
  - A resulting year outside 1-9999 is the engine's error (N1 6.7, year:
    "an error is thrown"). With fhir_r4 0.15.3 it gave a wrong year:
    `@9999-12-31 + 1 day` gave 1000, `@2025-01-01 + 3000000 days` gave
    1023, and `@2025-01-01 + 213503982 days` wrapped to 2024-12-31. HL7's
    official tests testHackerNumberDateAdd and
    testHackerNumberDateAddSeconds expect such sums to give empty; this
    follows N1's sentence and raises the error. Java gives `@0001-01-01 -
    1 day` as 0001-12-31 (the year before year 1), `@9999-12-31 + 1 day`
    as 10000-01-01, and wraps `@2015-01-01T00:00:00Z +
    999999999999999999 seconds` to 1967-11-22T18:22:55Z.
  - Unchanged, and the same as Java: a UCUM 'd' or 'wk' adds and 'mo' or
    'a' is an error, and a decimal number of seconds is cut to whole
    seconds, as HL7's official tests (testPlusDate13-19) expect, though
    N1 6.7 reads otherwise. Adding to a Time is still an error, though
    N1 6.7.1 allows it (Java errors too).
- `lowBoundary` and `highBoundary` of a DateTime to 14 digits, and of a
  Time to 2, 4 or 6, end at the seconds, minutes or hour, as HL7's
  official tests expect (LowBoundaryDateTimeSecond, LowBoundaryTimeHour,
  LowBoundaryTimeMinute, LowBoundaryTimeSecond and the four HighBoundary
  ones): `@2014-01-01T08:05+08:00.lowBoundary(14)` is
  `2014-01-01T08:05:00+08:00` and `@T10:30.highBoundary(6)` is
  `@T10:30:59`. They cut one character late, as Java does
  (`2014-01-01T08:05:+08:00`, `10:30:59.`), which is not a value: the
  DateTime one fhir_r4 0.16.0 refuses, and the Time ones threw a
  FormatException.
- An offset after a date or month (R5 and R6 allow `2025-03-07+05:30`)
  is read and kept; it was read only after a `T`, so `+ 1 day` dropped
  it. Comparing, such a date is not moved: a time is compared with it at
  the common offset (below), as with any date.
- Comparing: a date-time with no offset is read at one common offset,
  the machine zone's offset when the evaluation starts, the same instant
  `now()` gives (FHIRPath N1 6.1: "both values are converted to a common
  timezone offset. The timezone offset to use is an implementation
  decision. In the simplest case, it's the timezone offset of the local
  server."). It was taken as UTC. So two values with no offset compare as
  written, field by field, for every operator, and adding and comparing
  agree: in New York `(@2025-03-09T02:30:00 + 1 hour) =
  @2025-03-09T02:30:00` is false, `(@2025-03-09T02:30:00 |
  @2025-03-09T03:30:00).count()` is 2, and `@2025-03-07 <
  @2025-03-07T22:00:00` is empty (N1 6.2: a different precision is
  empty). A value with an offset is moved to the common offset to compare
  with one that has none; a date is not moved. So in Kolkata `@2025 <
  @2025-12-31T23:59:59Z` is true (it is 2026 there; it gave empty), and in
  New York `@2018-11-04 < @2018-11-05T02:59:00Z` is empty (still 11-04
  there; it gave true). `now() > today()` is now always empty, as HL7's
  testDateTimeGreaterThanDate2 expects; it was true in the evening in New
  York. `=` between a value with no offset and one with an offset is
  still empty within 14 hours either side (HL7's testEquality23); there
  the offset is unknown, so the window is centred on the wall clock read
  as UTC. Centred on the machine's offset, as HL7's Java engine does,
  testEquality23 and testNEquality17 fail east of +09:00 (Sydney,
  Auckland, Kiritimati). An offset is applied exactly (a value
  at `-03:30` was moved by 4:30). Two values with a time at the same
  offset compare as written. When a move cannot be held at a value's
  precision (an hour moved by 5:30), the two are compared as the spans
  of time they cover: one wholly before the other is ordered, the same
  span is equal, other overlapping spans are empty. A date is read at the
  common offset, even one that carries its own, so a date against a time
  can still depend on the zone (`@2025-03-07T < @2025-03-07T20:00Z` is
  empty in UTC and true in Kiritimati). A leap second (`:60`) was
  already read as the first second of the next minute in comparisons;
  now `lowBoundary`, `highBoundary` and `toDate()` read it that way too
  (`@2016-12-31T23:59:60Z.toDate()` is 2017-01-01; 0.15.14 cut the
  value as written). N1 has no rule for it. At the end of 9999 that
  minute is year 10000, past the DateTime range: comparisons still roll
  it, as before (Java rolls it for `<`, `>`, `<=` and `>=`, and throws
  for `=`, `!=`, `~` and union), the boundary functions throw (0.15.14
  gave `@9999-12-31T23:59:60Z.lowBoundary(8)` = 9999-12-31), and
  `toDate()` is empty (0.15.14 gave the date written, printed
  9999-12-31TZ with fhir_r4/r5/r6 0.15.x). HL7's
  Java engine rolls it when it parses the value, so its `toString()`
  gives the next minute too; here `toString()` keeps `:60`. Checked over
  every pair and triple of 125
  values in 7 zones (UTC, New York, Kolkata, Kathmandu, St John's,
  Kiritimati, UTC-12): no order goes in a circle, and answers between
  two values that both have a time and an offset are the same in every
  zone.
  So `@2012-04-15T15+05:30 < @2012-04-15T10:15Z` is empty (that hour runs
  09:30Z to 10:30Z); it was true, as in Java. A fraction of 20 digits compares as a
  decimal (it threw with assertions on and compared false with them
  off).
  HL7's Java engine (validator_cli, core 7.0.2) reads each value with no
  offset in the machine's zone on its own date instead. In New York it
  reads 02:45 on 2025-03-09, which the clocks skip, as 03:45, so
  `@2025-03-09T02:45:00 < @2025-03-09T03:30:00` is false there and true
  here; it finds 02:00 `=` 03:00 that day and 2011-12-30 `=` 2011-12-31
  in Apia; it makes the union above 1 item; and it gives `@2025-03-07 <
  @2025-03-07T22:00:00` true. Across 389 expressions in 12 zones, run on
  2026-12-14, this release differs from the last commit before it in 0
  to 23 answers per zone (none in UTC, Dublin or Troll, which were all at
  +00:00 that day), all from this reading.
- `now()`, `today()` and `timeOfDay()` give one value for the whole
  expression, as N1 5.10 says ("now() should always return the same
  DateTime in a given expression"); each call read the clock, so `now() =
  now()` could be false.
- `sort()` orders dates, date-times and times by time, with the
  comparison operators, as the FHIRPath continuous build (3.1.0-ballot)
  says; it compared the text, as HL7's Java engine does, so
  `@2025-03-07T06:00:00Z` sorted before `@2025-03-07T10:00:00+05:00`
  (05:00Z). Two values the operators cannot order (a date and a time
  that day: `<=` and `>=` are empty) are an error, as that text says. A
  time with no offset and the same moment in UTC tie (`<=` and `>=` are
  true, `=` is empty), and the next sort key decides. That text counts
  items equal only when `=` is true; stopping at such a tie made the
  order depend on the input order. The sort is stable, so items that tie
  on every key keep their input order (it was not). An
  empty key still sorts last, as in Java and HL7's testSort10, though
  that text puts it first.
- Times compare hours first, as date-times do (N1 6.1): the first part
  that differs decides, and empty comes only when the parts both have
  are equal. Seconds and their fraction compare as one decimal, for `=`
  too: `@T10:30:00 = @T10:30:00.0` is true (it compared the text and
  said false, as Java does, though HL7's testLessOrEqual27 has `<=` true
  for the pair), `@T10:00 = @T10:00:00` is empty (it was false), and
  `@T10:00:00.10000000000000001 > @T10:00:00.1` is true (read as a
  double it was false). A time with no value (only an extension) is now
  compared as a date-time with no value is: `=` is empty and `~` false
  (two such times were equal, as in Java). `@T10:00 > @T09:00:00` is true (as in Java and as
  `@2025-03-08T10:00 > @2025-03-08T09:00:00` already was); it was empty,
  as was every time pair with a different number of parts.
- `subsetOf()` and `supersetOf()` decide membership with `=`, as N1
  5.1.8 and 5.1.9 say ("Membership is determined using the = (Equals)
  (=) operation"), so they agree with `in`. They used the model's deep
  equality, as HL7's Java engine does, which matched a time with no
  offset to the same moment in UTC where `=` is empty.
- `distinct()` keeps two items whose `=` is empty, and `isDistinct()` is
  then true (N1 5.1.11 keeps "the unique items in the input", judged by
  `=`, and the union operator already read empty as not the same). It
  returned no items at all, and `isDistinct()` empty, as HL7's Java
  engine does.
- `combine()`, `union()` and `contains()` work with no resource
  (`1.combine(2).count()` is 2, as in Java); they threw.
- Other differences from Java found in 12 zones, kept here: a sum with
  no offset equals the same value written out (`(@2025-03-07 + 1 day) =
  @2025-03-08` and `(@2025-03-07T10:00:00 + 0 days) =
  @2025-03-07T10:00:00` are true; Java gives empty); a fraction past milliseconds compares in full
  (`@2025-03-07T10:00:00.1234Z = @2025-03-07T10:00:00.1235Z` is false;
  Java cuts both to `.123` and says true); before
  1582-10-15 Java uses the Julian calendar (`@1582-10-10 = @1582-10-20`
  is true there); comparing a time with no offset in year 0001 with one
  in UTC, Java's answer is reversed in Lord Howe, Kwajalein and Apia;
  `@2025T + 366 days` is a dateTime here and a date in Java;
  `-00:00` is kept (Java writes `+00:00`); a fraction past milliseconds
  is kept (Java cuts it); and Java cannot read some times this reads,
  such as `@2025-03-07T10:00`.
- Tested with fhir_r4 0.16.0 and fhir_r4_path 0.16.0.

## 0.15.14

- `value` on a primitive is its text, as a FHIR string, as in HL7's
  element model (org.hl7.fhir.core 7.0.2 Element.getProperty: a
  primitive with text answers `value` with `new StringType(value)`). A
  primitive with no text, or empty text, has no `value`. Measured with
  validator_cli 7.0.2's `fhirpath` command: `birthDate.value` gives
  `2000-01-01`, its type is FHIR.string, and
  `name.given.where(value = 'A').exists()` is true. This engine found
  nothing, so a slice HL7's validator picks with `where(value = '…')`
  (InstanceValidator 7.0.2, line 6831) matched no entry. `children()` and
  `descendants()` still leave `value` out, as HL7's do. Narrative's div
  (type xhtml) has no `value`: validator_cli gives
  `text.div.value.exists()` false (HL7's element model holds a div's
  content as xhtml; its Element.setValue refuses xhtml, 7.0.2 lines
  268 to 271). A JsonNode reads a div as xhtml only
  when its element-type table says so; untyped, a div is a string.

## 0.15.13

- `resolve()` of a `#id` reference looks in the contained resources of
  the resource holding the reference: the nearest resource above it that
  is not itself contained, as HL7's FHIRPathEngine.funcResolve
  (org.hl7.fhir.core 7.0.2) finds it through findContainingResource,
  falling back to `%rootResource`. A Bundle rule such as
  `entry.resource.ofType(Observation).all(device.resolve().exists())`
  looked in the Bundle and found nothing (HL7's bundle-resolve-deep
  test). Nodes have no parent, so each evaluation notes, for each child
  it hands out, the resource holding it (`ExecutionContext.holders`, a
  `ResourceHolders`; `FHIRPathEngine.getChildrenByName` takes it as
  `holders:`). A contained resource that resolve() answered is held by
  its container, and a resource the host's resolve() returned holds what
  is read from it. A node the evaluation did not reach (its base,
  `%resource`, a contained resource handed in as the base) is taken to be
  in `%rootResource`, as before: fhirpath.html defines %rootResource as
  "the container resource for the resource identified by %resource".
  With no `%rootResource`, a resource holds its own. One limit: a single node object placed in two
  resources is taken, within one evaluation, to be in the one it was
  last reached through; a resource the host's resolve() returns that this
  evaluation reached before keeps where it was reached (so a clause read
  earlier can change a later one's answer; for typed nodes only, since a
  JSON node is made afresh on each read). Holders are noted only when the
  expression calls resolve(): with noting, navigation took 2 to 4 times
  as long (2,000-entry Bundle); without, it times as main did. A copy of a contained
  resource returned by the host is its own root, as in HL7, where main
  looked in `%rootResource`.

## 0.15.12

- A function's parameters are evaluated on `$this`, as HL7's
  FHIRPathEngine evaluates them (`baseToList(context.thisItem)`), not on
  the function's input. `select(path.substring(path.indexOf('.') + 1))`
  threw `Bad state: No element` (stack trace: funcSubstring, n1.first on
  an empty result; `path` was looked up on the string). It now gives the
  rest of the path. aggregate, iif and defineVariable keep evaluating on
  the input, as HL7's do. 26 call sites changed.
- `substring`, `skip` and `take` with an empty parameter give what HL7's
  give (no result; for substring's length, the rest of the string)
  instead of throwing.

## 0.15.11

- `FHIRPathEngine.allowUnknownFunctions` (Java's `allowUknownFunctions`):
  when set, `parse` accepts a call to a function neither FHIRPath nor the
  host services know, as a `Custom` node whose parameters are not checked.
  HL7's snapshot generator sets it while it reads the shape of a constraint
  such as `(a | b | c).count() = 1` (ProfileUtilities.processConstraint);
  fhir_validation's port of that generator needs it.

## 0.15.10

- `CanonicalResourceCache.see` no longer scans every key in the cache to
  find a url's latest version; it keeps each url's versions. Loading
  60,000 resources (an IG with its dependencies) took 5 min 20 s; it now
  takes under a second (test/canonical_resource_cache_test.dart). Found
  running HL7's validator test suite, where one Da Vinci PAS test spent
  8 minutes loading its packages.

## 0.15.9

- `ConceptIndex` finds a code system's parent property by its uri
  `http://hl7.org/fhir/concept-properties#parent`, as HL7's
  CodeSystemUtilities.crossLinkCodeSystem does (hapifhir/org.hl7.fhir.core
  89a4df6d), as well as by the code `parent`. The HL7 v3 code systems name
  it `subsumedBy` and list every concept at the top level, so a filter such
  as is-a `_ActEncounterCode` on v3-ActCode found only the code itself.
  Seen validating the R4B examples with hl7.terminology.r4b loaded:
  Encounter.class AMB, IMP, EMER, HH and VR, and five Location types, were
  reported as outside their value sets.

## 0.15.8

- **Value set filters and imports are applied.** Membership
  (`ValueSetChecker`, so `memberOf` and code validation against a value
  set) never read an include's `filter` or `valueSet`: an include of a
  code system admitted every code in it whatever its filters, and an
  include of other value sets admitted nothing. It now follows HL7's
  ValueSetValidator.inComponent (hapifhir/org.hl7.fhir.core 89a4df6d): the
  code must be in every imported value set, meet every filter, and be one
  of the listed concepts when there are any (R4B ValueSet.compose.include:
  "If one or more filters are listed, all of the filters must apply. If
  one or more value sets are listed, the codes must be in all the value
  sets"). A filter it cannot evaluate, or a code system or value set it
  cannot find, answers "unable to validate" rather than yes.
- `ValueSetExpanderSimple` expands the same way: is-a and descendent-of
  selected ancestors instead of descendants, several filters were joined
  with OR, an include of a whole code system or of other value sets
  expanded to nothing, and generalizes was not implemented.
- Operators: is-a, descendent-of, is-not-a, generalizes, child-of, in,
  not-in and = on `concept`; =, regex, in and not-in on `code`; =, exists,
  regex, in and not-in on a concept property, with HL7's built-in values
  for inactive and deprecated. The hierarchy is the nesting plus the
  `parent` and `child` properties.
- `ConceptIndex` and `codeInFilter` are exported, so a validator can
  apply a filter the same way without a model binding.
- Removed from `ValueSetExpanderSimple`: `processFilters`,
  `processValueSetReference`, `findConceptsMatchingFilter`,
  `matchesFilter`, `matchesPropertyValue` and `isChildOf`. They gave the
  wrong answers above, and nothing in the fhir_fli packages calls them.
- `FhirWorkerContext.loadResource` of a StructureDefinition also drops the
  kept list of StructureDefinitions (tested now).

## 0.15.7

- `FhirWorkerContext.allStructures()` reads every StructureDefinition once
  and keeps the list, as HL7's ContextUtilities.allStructures does
  (hapifhir/org.hl7.fhir.core 89a4df6d); `specializedTypeNames()` and
  `primitiveTypeNames()` use the same list. It was read from the cache
  again for every type it was asked about. A StructureDefinition
  loaded through the context drops the kept list.

## 0.15.6

- **A value set the resource cache holds as plain JSON works with any binding.** `memberOf`, code validation and expansion threw "type 'JsonNode' is not a subtype of type 'FhirBase'" when the value set (or code system) came from the cache as a `JsonNode`, which is how fhir_validation loads every package: the engine handed it to the binding's `toJson`, and the fhir_r4/r5/r6 bindings convert only their own model's nodes. Every conversion now goes through the new `FhirModelBinding.jsonOf`: a `JsonNode` is its own JSON, anything else goes to `toJson`, so the 0.15 bindings work unchanged. Found by checking lipidprofile's slices, whose LDL slice tests its code with `memberOf` against a required value set.

## 0.15.5

- **`hasValue()` is false for a complex item.** Only a primitive's text was meant to count; every complex item had a non-blank text, so `hasValue()` was true for any single complex item and ele-1 (`hasValue() or (children().count() > id.count())`) held for an element with nothing but an id. As HL7's FHIRPathEngine.funcHasValue (hapifhir/org.hl7.fhir.core): a primitive's text, else the item's primitive value.

## 0.15.4

- **`resolve()` finds a contained resource.** A `#id` reference threw "Too many values for contained found" when the resource held more than one contained resource, and with one it answered the child's name as a string. It now answers the contained resource whose id matches, as HL7's FHIRPathEngine.funcResolve does (hapifhir/org.hl7.fhir.core). Found by validating the R4B examples: apd-1 (`formOf.resolve().route`) could not be evaluated on the MedicinalProductDefinition co-packaged example.

## 0.15.3

- `ElementConstraint` gains `key`, `severity` and `isBestPractice` (the `elementdefinition-bestpractice` extension set to true). A validator needs all three to report a failed constraint as HL7's validator does: an `error` constraint as an error, a `warning` as a warning, a best-practice constraint at a level its settings choose.

## 0.15.2

- **`htmlChecks()` and `htmlChecks2()` answer.** Both returned false for every input. They now answer from the model's own narrative check, through two new `FhirModelBinding` methods, `narrativeMarkupProblems` and `narrativeHasContent`, as HL7's FHIRPathEngine does (hapifhir/org.hl7.fhir.core): `htmlChecks()` is txt-1, empty unless there is one item, an xhtml value as it is and a string wrapped in a div, and from R6 also asks for content; `htmlChecks2()` is txt-2. Both methods default to `null`, and a binding that does not override them gets the old answer, false, so the 0.14.0 bindings work unchanged.

## 0.15.1

- `typeCodeCanonical(code)`: the canonical a type code names. A relative code
  is resolved against `http://hl7.org/fhir/StructureDefinition/`; an
  absolute one (a logical model, a FHIRPath system type) is kept. Quoted from
  ElementDefinition.type.code (packaged profiles-types.ndjson, 4.3.0); HAPI
  and Firely resolve the same way.
- `FhirWorkerContext.fetchTypeDefinition` asks the cache for that one
  canonical. It also tried the bare name and
  `http://terminology.hl7.org/StructureDefinition/<name>`; the spec gives
  neither, and every StructureDefinition terminology.hl7.org publishes is
  an extension, so a type name could only ever find the wrong resource there.

## 0.15.0

- `ElementNode`, an ElementDefinition read by element name (path, types,
  cardinality, binding, pattern, bounds, constraints, extension urls),
  shared by fhir_validation and fhir_mapping.

- `FhirModelBinding` extends fhir_node 0.6.1's `ResourceModel`
  (`resourceTypeNames` comes from the type table: kind `resource`,
  derivation `specialization`); the terminology tests' stub is fhir_node's
  `JsonNode`.

- **The worker context, resource caches and terminology layer live here now**, written over `FhirNode`: `FhirWorkerContext`, `ResourceCache` / `CanonicalResourceCache` / `OnlineResourceCache(parse:)`, `ValueSetChecker`, `ValueSetExpanderSimple`, `TerminologyCache`, `FhirToolingClient`, `ValidationResult`, the logging and exception types. Until now each `fhir_r*_path` binding carried its own typed copy (39 files, about 3,300 lines, three times over). A binding supplies one `FhirModelBinding` (version, type table, value factory, JSON codec, the two casts) and subclasses the worker; nothing else is per version but `TypeConvertor`.
- The caches return `FhirNode`. A caller that wants its model's class casts (the binding's node IS its typed object); `fhir_r*_path` adds a `TypedResourceCache` extension (`structureDefinition`, `codeSystem`, `valueSet`, `canonical<T>`). `getResourceMap` is gone (no callers).
- `ValidationResult.severity` is `ValidationSeverity`, its `definition` a `ConceptDefinition`, `asCoding()` a `CodingValue`; `TerminologyServiceErrorClass` is a Dart enum. `FhirToolingClient` takes and returns Parameters as JSON maps.
- Behaviour, measured against the old copies: `ValueSetChecker.codeInValueSet` now applies `compose.exclude` (the old code returned true on the first include match before reading any exclude; quoted from hl7.org/fhir/R4B/valueset-definitions.html, fetched 2026-10-03: exclude is "Exclude one or more codes from the value set"). The worker's `hasDataType` asked an ElementDefinition whether its own type name was in an empty list, which was always false; it is Java's "has a type" now.
- New dependency: `http`.

## 0.14.2

- `resolve()` on a literal reference now hands the reference string to the
  host's `resolveReference`, as the Java reference does (`FHIRPathEngine
  .funcResolve`: `url = convertToString(p.getValues().get(0))` on the
  `reference` property). The port looked for a primitive CHILD of the
  reference element and so never resolved a literal reference; with a host
  service wired, `subject.where(resolve() is Patient)` was always empty.
  Contained (`#id`) resolution is unchanged. `test/resolve_test.dart`.

## 0.14.1

- Fixed: `defineVariable(name, expression)` bound the Future returned by evaluating the expression rather than the value it resolved to, because `funcDefineVariable` did not await it. `setDefinedVariable` took `dynamic`, so nothing complained, and the variable compared unequal to everything — the expression simply returned an empty collection. Every use of the two-parameter form was affected; the one-parameter form, which binds the focus, was not
- A variable bound to a `Future` is now an error naming the missing await, instead of being answered as an empty collection. That silent fallback is why the bug above read as "this expression matched nothing" rather than as a defect, and why it survived a release

## 0.14.0

- BREAKING: `memberOf` now throws `PathEngineException` when the value set cannot be resolved, instead of returning an empty collection. The spec is explicit ("If the valueset cannot be resolved as a uri to a value set, an error is thrown"), and the old behavior made `where(code.memberOf(...)).count()` answer a confident `0` that a caller could not distinguish from a genuine none
- BREAKING: `memberOf` now asks only whether the code is in the value set, not whether it is also valid in its own code system. A value set enumerating SNOMED concepts is answerable from the enumeration alone, and SNOMED is licensed — the wider question returned `false` offline for a code the value set plainly lists. The operator form (`memberOf(...)` as an operation) had both defects and now matches the function form
- Divergence from the Java reference, taken on the spec's wording: Java's `funcMemberOf` passes plain validation options

## 0.13.1

- Example file renamed to `fhir_path_example.dart` so pub.dev's analyzer recognizes it; no code changes

## 0.13.0

> **Complete rewrite.** Versions up to 0.12.0 were the original
> petitparser-based FHIRPath library (`walkFhirPath`). From 0.13.0 the
> package is the fhir-fli family's standalone, model-independent FHIRPath
> engine — a new codebase with a new API, developed at
> [fhir-fli/fhir_path](https://github.com/fhir-fli/fhir_path). Users of the
> legacy API should either stay on 0.12.0 or migrate to
> `FHIRPathEngine` via a version binding (`fhir_r4_path` / `fhir_r5_path`
> / `fhir_r6_path`), which is the recommended entry point.

First release of the standalone, model-independent FHIRPath engine,
extracted from `fhir_r4_path` (which is now a thin binding over this
package, alongside `fhir_r5_path` and `fhir_r6_path`).

- **Architecture**: no FHIR model dependency. Data is navigated through the
  `FhirNode` reflection contract (package `fhir_node`); FHIR-version
  knowledge (type metadata, terminology, value construction) enters through
  the `IWorkerContext` / `IFhirValueFactory` boundary interfaces that each
  binding implements. A port of the Java reference engine
  (org.hl7.fhir.core FHIRPathEngine); conformance is verified by the
  official FHIRPath test suite run in all three bindings (1070 tests each).
- **Curated public API**: the barrel exports the engine surface
  (`FHIRPathEngine`, `ExpressionNode`, the boundary interfaces, exceptions,
  type machinery, `FHIRLexer` — public because the FHIR Mapping Language
  parser lexes with it, as in Java). The implementation collaborators are
  `src`-internal and not exported.
- **Exceptions**: `PathEngineException` is the catchable root for all
  expression failures; `FHIRLexerException` extends it (Java parity via the
  shared FHIRException root). `PathEngineError` (an `Error`) is reserved
  for programming errors.
- **Java-parity fix**: `parse(String)` rejects trailing tokens ("Premature
  ExpressionNode termination"), while `parseLexer(FHIRLexer)` remains the
  lenient overload for embedded parsing.
- **Performance contract**: the engine is deliberately cache-free, like the
  Java reference — parse once, evaluate many; cache `ExpressionNode`s in
  the caller (bindings' WorkerContext layers are the right home for an
  expression cache). Parsed nodes are tied to the `IFhirValueFactory` that
  parsed them.
- Known pre-1.0 work: several engine methods that exist for the internal
  collaborator classes are still public on `FHIRPathEngine`; they will be
  narrowed before 1.0.
