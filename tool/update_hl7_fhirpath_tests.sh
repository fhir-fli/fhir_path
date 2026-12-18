#!/usr/bin/env bash
# Replaces test/hl7_fhirpath_tests/fhir-test-cases with HL7's R4B FHIRPath
# test suite (FHIR/fhir-test-cases r4b/fhirpath) and the input files it
# names, at the given commit or branch (default master), unchanged, and
# records it in SOURCE. fhir_r4 reads JSON only, so each XML input is also
# converted to JSON by HL7's own validator (converted/); that needs Java 17+.
# Then run `dart run tool/hl7_fhirpath_tests_report.dart out.tsv` and update
# known_failures.tsv from what changed.
set -euo pipefail
ref="${1:-master}"
validator="${2:-7.0.10}"
dest="test/hl7_fhirpath_tests/fhir-test-cases"
# Absolute: the conversion below runs from inside $dest.
work="$(cd "$(mktemp -d "${TMPDIR:-.}/fhirpath-tests.XXXXXX")" && pwd)"
trap 'rm -rf "$work"' EXIT
git clone -q --filter=blob:none --no-checkout \
  https://github.com/FHIR/fhir-test-cases "$work/repo"
git -C "$work/repo" sparse-checkout set --no-cone /r4b/fhirpath/ /LICENSE.txt
git -C "$work/repo" checkout -q "$ref"
suite="$work/repo/r4b/fhirpath/tests-fhir-r4b.xml"
inputs="$(grep -o 'inputfile="[^"]*"' "$suite" | sed 's/inputfile="//;s/"$//' | sort -u)"
# shellcheck disable=SC2086
git -C "$work/repo" sparse-checkout add $(printf '/r4b/%s ' $inputs)
sha="$(git -C "$work/repo" rev-parse HEAD)"
date="$(git -C "$work/repo" log -1 --format=%ad --date=short)"
curl -sSfL -o "$work/validator_cli.jar" \
  "https://github.com/hapifhir/org.hl7.fhir.core/releases/download/${validator}/validator_cli.jar"
rm -rf "$dest"
mkdir -p "$dest/converted"
cp "$work/repo"/r4b/fhirpath/*.xml "$work/repo/LICENSE.txt" "$dest/"
for f in $inputs; do
  cp "$work/repo/r4b/$f" "$dest/"
  case "$f" in
    *.xml)
      (cd "$dest" && java -jar "$work/validator_cli.jar" -version 4.3.0 \
        -convert -output "converted/${f%.xml}.json" "$f" >"$work/convert.log" 2>&1) \
        || { cat "$work/convert.log"; exit 1; }
      ;;
  esac
done
printf 'https://github.com/FHIR/fhir-test-cases\ncommit %s (%s)\nfiles: r4b/fhirpath/*.xml, the r4b input files they name, LICENSE.txt, copied unchanged\nconverted/: each XML input as JSON, by HL7 validator_cli %s (-version 4.3.0 -convert)\n' \
  "$sha" "$date" "$validator" > "$dest/SOURCE"
echo "fhir-test-cases r4b/fhirpath at $sha ($date)"
