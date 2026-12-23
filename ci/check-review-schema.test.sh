#!/usr/bin/env bash
#
# Tests ci/check-review-schema.sh (issue #436) on the committed review output schema and
# on copies of it, each broken one way, built at runtime under mktemp -d. Nothing reaches the
# network.
#
#   bash ci/check-review-schema.test.sh   # from the repository root

set -euo pipefail

CHECK="$PWD/ci/check-review-schema.sh"
SCHEMA="$PWD/plugins/agent-delivery/skills/fix-issue/review-output.schema.json"
[ -f "$CHECK" ] || { echo "no such script: $CHECK" >&2; exit 2; }
[ -f "$SCHEMA" ] || { echo "no such schema: $SCHEMA" >&2; exit 2; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pass=0; fail=0

expect() { # name expected-exit actual-exit
  if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass + 1))
  else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail + 1)); fi
}
ok() { # name condition
  if eval "$2"; then echo "PASS $1"; pass=$((pass + 1)); else echo "FAIL $1"; fail=$((fail + 1)); fi
}
run() { local rc=0; bash "$CHECK" "$@" > "$work/out" 2>&1 || rc=$?; echo "$rc"; }

# 1. the committed schema conforms
expect "committed schema" 0 "$(run "$SCHEMA")"

# 2. a declared property missing from required, as cd027cb had escalation: 1, both named
jq '."$defs".blocking_finding.required -= ["escalation"]' "$SCHEMA" > "$work/missing.json"
expect "declared, not required" 1 "$(run "$work/missing.json")"
ok "names the object and the property" 'grep -qF "\$defs/blocking_finding: property \"escalation\" is declared but not required" "$work/out"'

# 3. an object whose additionalProperties is not false: 1
jq '."$defs".resolution.additionalProperties = true' "$SCHEMA" > "$work/open.json"
expect "additionalProperties not false" 1 "$(run "$work/open.json")"
ok "names additionalProperties" 'grep -qF "\$defs/resolution: additionalProperties is true, not false" "$work/out"'

# 4. a required name that is not declared, at the root: 1
jq '.required += ["extra"]' "$SCHEMA" > "$work/extra.json"
expect "required, not declared" 1 "$(run "$work/extra.json")"
ok "names the root" 'grep -qF "(root): \"extra\" is required but not declared" "$work/out"'

# 5. usage: a missing file, a file that is not JSON, two arguments: 2
expect "missing file" 2 "$(run "$work/none.json")"
printf 'not json' > "$work/bad.json"
expect "not JSON" 2 "$(run "$work/bad.json")"
expect "two arguments" 2 "$(run "$SCHEMA" "$SCHEMA")"

# 11. issue #446: the committed schema declares and requires read_markers, a list of strings
ok "read_markers declared, required, a list of strings" \
  'jq -e ".required | index(\"read_markers\")" "$SCHEMA" > /dev/null && jq -e ".properties.read_markers.type == \"array\" and .properties.read_markers.items.type == \"string\"" "$SCHEMA" > /dev/null'

# 13. issue #10: a blocking finding gives an exact location, never null, and a quote with its source
ok "blocking finding: location and evidence required, location never null" \
  'jq -e ".\"\$defs\" | (.blocking_finding.required | index(\"location\") != null and index(\"evidence\") != null) and .blocking_location.type == \"string\" and (.evidence.required | sort) == [\"quote\", \"source\"]" "$SCHEMA" > /dev/null'

# 12. issue #11: without an argument, every output schema of the plugin is checked, the design's too
expect "every schema of the plugin" 0 "$(run)"
for f in fix-issue/review-output design/answer design/proposal design/verdict; do
  ok "checks $f.schema.json" 'grep -qF "skills/$f.schema.json conforms" "$work/out"'
done
mkdir -p "$work/tree/plugins/agent-delivery/skills/a" "$work/tree/plugins/agent-delivery/skills/b"
cp "$SCHEMA" "$work/tree/plugins/agent-delivery/skills/a/x.schema.json"
cp "$work/missing.json" "$work/tree/plugins/agent-delivery/skills/b/y.schema.json"
rc=0; (cd "$work/tree" && bash "$CHECK") > "$work/out" 2>&1 || rc=$?
expect "one schema of several breaks a rule" 1 "$rc"
rc=0; (mkdir "$work/none" && cd "$work/none" && bash "$CHECK") > "$work/out" 2>&1 || rc=$?
expect "no schema found" 2 "$rc"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
