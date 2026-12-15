## 0.15.15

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
- A sign prints with its operand, `-1`, as 7.0.10's
  ExpressionNode.toString prints it (was ` - 1`).
- Measured against validator_cli 7.0.2 (built on core 7.0.10) through
  fhir_validation's slicing discriminators, whose errors carry these
  places and texts.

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
