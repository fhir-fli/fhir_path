#!/usr/bin/env python3
"""Write test/fixtures/check_types_r4b: the R4B 4.3.0 StructureDefinitions
that check_types_test.dart reads.

Every base type (the roots and every specialization, not logical), so expressions
that reach any resource (contained, resolve(), aggregate()) are typed as
the Java reference types them with the whole package. Each is trimmed to
what type checking reads: the header and, per snapshot element, its id,
path, cardinality, base, types and contentReference.

Usage: tool/check_types/fixture.py ~/.fhir/packages/hl7.fhir.r4b.core#4.3.0/package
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
out = pathlib.Path(__file__).resolve().parents[2] / 'test' / 'fixtures' / 'check_types_r4b'
out.mkdir(parents=True, exist_ok=True)
for old in out.glob('*.json'):
    old.unlink()
count = 0
for f in sorted(src.glob('StructureDefinition-*.json')):
    sd = json.loads(f.read_text())
    # The roots (Element, Resource) have no derivation.
    root = 'baseDefinition' not in sd
    if sd.get('kind') == 'logical' or not (
            root or sd.get('derivation') == 'specialization'):
        continue
    keep = {k: sd[k] for k in HEADER if k in sd}
    keep['snapshot'] = {'element': [
        {k: e[k] for k in ELEMENT if k in e} for e in sd['snapshot']['element']
    ]}
    (out / f.name).write_text(json.dumps(keep, separators=(',', ':')) + '\n')
    count += 1
    print(f.name, flush=True)
print(f'{count} definitions written to {out}', flush=True)
