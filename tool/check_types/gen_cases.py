#!/usr/bin/env python3
"""Write the cases of test/check_types_test.dart from the Java reference's
check() output.

  1. javac -cp validator_cli.jar Ck4.java     (org.hl7.fhir.core 7.0.10)
  2. java -cp validator_cli.jar:. Ck4 corpus.txt > java.txt
  3. tool/check_types/gen_cases.py java.txt

Errors are kept as the message key and its arguments, because this engine
prints the key, not Java's English sentence.
"""
import pathlib
import re
import sys

ERRORS = [
    (r"The name '(.+)' is not valid for any of the possible types: (\[.*\])",
     'FHIRPATH_UNKNOWN_NAME'),
    (r"^(.): left and right operand have incompatible or invalid types "
     r"\((\[.*\]), (\[.*\])\)", 'FHIRPATH_OP_INCOMPATIBLE'),
    (r"Unable to add type (\S+) to (\S+)", 'FHIRPATH_ARITHMETIC_PLUS'),
    (r"Unable to subtract type (\S+) from (\S+)", 'FHIRPATH_ARITHMETIC_MINUS'),
    (r"The function (\w+) can only be used on integer, decimal or Quantity "
     r"but found (\[.*\])", 'FHIRPATH_NUMERICAL_ONLY'),
    (r"The function (\w+) can only be used on a decimal but found (\[.*\])",
     'FHIRPATH_DECIMAL_ONLY'),
    (r"The type '(\S+)' is unknown or not supported at (\S+)",
     'FHIRPATH_UNKNOWN_TYPE'),
]


def q(s):
    raw = 'r' if ('$' in s or '\\' in s) else ''
    return raw + ("'" + s + "'" if "'" not in s else '"' + s + '"')


def case(line):
    expr, _, res = line.partition(' => ')
    context = 'Patient'
    if re.match(r'@[A-Z][A-Za-z.\[\]]* ', expr):
        context, _, expr = expr[1:].partition(' ')
    head = f'({q(context)}, {q(expr)},'
    if not res.startswith('ERR: '):
        status, _, types = res.partition(' ')
        return f'{head} {q(status)}, {q(types)}, <String>[]),'
    msg = res[5:]
    msg = re.sub(r'^Error evaluating FHIRPath expression:? ?', '', msg)
    msg = re.sub(r'^Error in date arithmetic: ', '', msg)
    msg = re.sub(r' \(@char \d+\)$', '', msg)
    for pattern, key in ERRORS:
        m = re.search(pattern, msg)
        if m:
            args = ''.join(f'{q(g)},' for g in m.groups())
            return f'{head} null, {q(key)}, [{args}]),'
    sys.exit('no message key for: ' + line)


lines = [l for l in pathlib.Path(sys.argv[1]).read_text().splitlines() if l]
test = pathlib.Path(__file__).resolve().parents[2] / 'test' / 'check_types_test.dart'
s = test.read_text()
marker = 'const _cases = <(String, String, String?, String, List<String>)>[\n'
a = s.index(marker) + len(marker)
b = s.index('];\n\nvoid main()')
test.write_text(s[:a] + ''.join(case(l) + '\n' for l in lines) + s[b:])
print(f'{len(lines)} cases written to {test}; run dart format test', flush=True)
