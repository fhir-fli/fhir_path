#!/usr/bin/env python3
"""Write test/fixtures/check_types_r4b: the R4B 4.3.0 StructureDefinitions
that check_types_test.dart reads.

Every base type (the roots and every specialization, not logical), and
the SimpleQuantity and MoneyQuantity profiles and two extensions
(patient-nationality, patient-birthPlace), so expressions
that reach any resource (contained, resolve(), aggregate()) are typed as
the Java reference types them with the whole package. Each is trimmed to
what type checking reads: the header and, per snapshot element, its id,
path, cardinality, base, types, contentReference and fixed value.

Usage: tool/check_types/fixture.py ~/.fhir/packages/hl7.fhir.r4b.core#4.3.0/package [out]

out defaults to test/fixtures/check_types_r4b; the fhir_r5_path and
fhir_r6_path HL7 suite runners write theirs from the R5 and R6 packages.
"""
import json
import pathlib
import sys

HEADER = ('resourceType', 'id', 'url', 'name', 'version', 'kind', 'abstract',
          'type', 'baseDefinition', 'derivation', 'status', 'fhirVersion',
          'extension')
ELEMENT = ('id', 'path', 'min', 'max', 'base', 'type', 'contentReference',
           'sliceName', 'isSummary', 'isModifier')

src = pathlib.Path(sys.argv[1])
out = (pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else
       pathlib.Path(__file__).resolve().parents[2] / 'test' / 'fixtures' / 'check_types_r4b')
out.mkdir(parents=True, exist_ok=True)
for old in out.glob('*.json'):
    old.unlink()
count = 0
for f in sorted(src.glob('StructureDefinition-*.json')):
    sd = json.loads(f.read_text())
    # The roots (Element, Resource) have no derivation. The two core
    # Quantity profiles are kept so a test can show that a type name never
    # resolves to a constraint (Java TypeManager.see skips them); the two
    # extensions so extension(url) and a complex extension's parts can be
    # typed.
    root = 'baseDefinition' not in sd
    profile = (sd.get('type') == 'Quantity' and sd.get('name') in (
        'SimpleQuantity', 'MoneyQuantity')) or sd.get('id') in (
        'patient-nationality', 'patient-birthPlace')
    if sd.get('kind') == 'logical' or not (
            root or profile or sd.get('derivation') == 'specialization'):
        continue
    keep = {k: sd[k] for k in HEADER if k in sd}
    keep['snapshot'] = {'element': [
        {k: v for k, v in e.items() if k in ELEMENT or k.startswith('fixed')}
        for e in sd['snapshot']['element']
    ]}
    (out / f.name).write_text(json.dumps(keep, separators=(',', ':')) + '\n')
    count += 1
    print(f.name, flush=True)
print(f'{count} definitions written to {out}', flush=True)
