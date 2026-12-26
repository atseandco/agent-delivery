#!/usr/bin/env bash
# What the suites of this skill share (issue #21): a small product with a local origin, a profile,
# gh-stub.sh as gh, a stub of codex, and the fixtures of a split, an exploration and a decision
# file. Sourced, never run, by bp.test.sh and split.test.sh, which set HERE and S.
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export AGENT_WITHHELD_DIR="$W/withheld"
export TMPDIR="$W/tmp"; mkdir -p "$TMPDIR" "$W/bin"
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); [ -f "$W/log" ] && tail -3 "$W/log" | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); [ -f "$W/log" ] && tail -3 "$W/log" | sed 's/^/    /'; fi; }

# ---- the product: BP-001 exists, BP-004 is cited, BP-002 existed once -------------------------
P="$W/product"; git init -q -b main "$P"; git init -q --bare -b main "$W/origin.git"
G() { git -C "$P" -c user.name=t -c user.email=t@example.invalid "$@"; }
mkdir -p "$P/docs/bp/BP-001-found" "$P/docs/bp/BP-002-old" "$P/docs/domain"
printf 'You are a reviewer.\n' > "$P/AGENTS.md"; printf '.claude/logs/\n' > "$P/.gitignore"
printf '| ADR | Title | Status |\n| --- | --- | --- |\n| ADR-1 | One | accepted |\n' > "$P/docs/decisions.md"
doc() { printf -- '---\nid: %s\ntitle: T\nstatus: %s\nvalidated_by: maint\nvalidated_on: 2026-01-01\napplies: []\n---\n\n# T\n\n%s\n' "$1" "$2" "${3:-}"; }
doc BP-001 validated 'Inviting belongs to BP-004.' > "$P/docs/bp/BP-001-found/process.md"; doc BP-001-acceptance validated > "$P/docs/bp/BP-001-found/acceptance.md"
doc BP-002 validated > "$P/docs/bp/BP-002-old/process.md"; echo '# Access' > "$P/docs/domain/access.md"
G add -A; G commit -qm one; G rm -rq docs/bp/BP-002-old; G commit -qm two
G remote add origin "$W/origin.git"; G push -q origin main
jq -n '{schema: "agent-profile/1", repository: "o/r", logins: {agent: "bot", maintainer: "maint"},
  decisions_index: "docs/decisions.md", issues: {convention: "docs/decisions.md", classification: "labels", labels: ["area", "kind:*"]},
  protected_paths: [{class: 7, patterns: ["docs/bp/**", "docs/domain/**"]}],
  verification: [{paths: ["src/**"], commands: ["true"]}],
  run_bounds: {attempts_per_issue: 3, main_moved_free_stops_per_issue: 2, minutes_per_run: 180, minutes_per_codex_review: 15},
  business_process: {directory: "docs/bp", domain: "docs/domain", situations: ["no network", "two people at once"], forbidden_terms: ["PostgreSQL"]}}' > "$W/profile.json"
export AGENT_PROFILE="$W/profile.json" RUN_LOG_DIR="$W/runlog" GH_STUB="$W/db.json"
unset CLAUDE_PROJECT_DIR
ln -s "$HERE/gh-stub.sh" "$W/bin/gh"
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub"; exit;; login) echo "Logged in using ChatGPT"; exit;; esac
echo call >> "$W/codex-calls"; cat > "$W/stdin"
[ ! -e "$W/codex-fails" ] || { echo "stream error: usage limit reached" >&2; exit 1; }
out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
printf 'model: stub-model\nreasoning effort: high\n' >&2
jq --argjson m "\$(grep -xE 'read-marker-[0-9]{10}' "$W/stdin" | jq -R . | jq -s .)" 'if .read_markers == ["@MARKERS"] then .read_markers = \$m else . end' "$W/codex.json" > "\$out"
printf 'tokens used\n12,345\n' >&2
STUB
chmod +x "$W/bin/codex"
B() { (cd "$P" && PATH="$W/bin:$PATH" bash "$S" "$@") > "$W/log" 2>&1; }
db() { jq "$@" "$GH_STUB" > "$W/db.new" && mv "$W/db.new" "$GH_STUB"; }
reset() { jq -n '{me: "bot", repository: "o/r", issues: {"7": {id: 7000, number: 7, title: "Invite", body: "An owner invites someone.", user: {login: "maint"}}}, comments: {"7": []}, labels: ["area", "kind:story"], pulls: [], reviews: {}, lines: {}}' > "$GH_STUB"; }
say() { # <login> <text> [<issue>]
  db --arg l "$1" --arg b "$2" --arg n "${3:-7}" '([.comments[][].id] | (max // 100) + 1) as $id | .comments[$n] += [{id: $id, html_url: "https://github.invalid/c\($id)", user: {login: $l}, body: $b}]'; }
mode() { B mode 7 "$W/m"; sed -n 's/^mode: //p' "$W/log"; }
answer() { jq -r --arg q "$1" '.answers[$q] | if . == null then "none" elif .reason then "refused" else "\(.option // "-")|\(.text // "-")" end' "$W/m/view.json"; }

# ---- fixtures: a decision file ----------------------------------------------------------------
q() { jq -n --arg t "$1" '{subject: "Inviting", title: $t, situation: "someone is invited", question: ("which " + $t + "?"), no_source: "docs/bp and docs/domain say nothing",
  difference: "the person sees it", choice: "business", options: [{option: "one", consequence: "c1"}, {option: "two", consequence: "c2"}], recommended: "a", reason: "simple", cost: null, from: []}'; }
decisions() { # <number of questions> [<jq filter>]
  local i; for ((i = 1; i <= $1; i++)); do q "t$i"; done | jq -s '{kind: "new", bp: "BP-003", branch: "docs/bp-003-invite", summary: "Someone is invited.",
    paths: ["docs/bp/BP-003-invite/process.md", "docs/bp/BP-003-invite/acceptance.md"], impact: [{path: "docs/domain/access.md", what: "read"}], drafts: [],
    situations: [{title: "an invitation is sent", must: ["it arrives"], must_never: ["twice"], from: ["A-S1", "B-S1"]}],
    rules: [], deduced: [], proposed: [], applied_together: {situations: [1], corrected: []}, questions: ., technical: [], set_aside: [{id: "A-Q1", why: "answered by docs/decisions.md"}, {id: "B-Q1", why: "same as A-Q1"}]}' | jq "${2:-.}"
}
exploration() { jq -n '{situations: [{title: "sent", who: "an owner", what: "sends", must: ["m"], must_never: ["n"]}],
  examined: [["no network", "two people at once", "acting for somebody else", "acting outside one'\''s right", "acting after a right was withdrawn", "acting on another company'\''s data", "acting by repetition"][] | {situation: ., applies: true, where: ["sent"], why: "w"}],
  rules: [{rule: "r", source: "docs/decisions.md, One"}],
  questions: [{situation: "s", question: "q?", options: [{option: "o1", consequence: "c1"}, {option: "o2", consequence: "c2"}], recommended: 1, reason: "r", no_source: "looked"}],
  technical: ["t"], read_markers: ["@MARKERS"]}' | jq "${1:-.}"; }
brief() { printf '## Triage\nA new BP, BP-003: an owner, asks to invite, someone is invited.\n\n## Touched\n- docs/domain/access.md: profile.\n\n## Drafts and superseded\nNone found.\n\n## Commit\n%s\n' "$(git -C "$P" rev-parse HEAD)"; }
claude() { # <dir> [<call of a split>], its answer on stdin
  local in out call=(); [ -z "${2:-}" ] || call=("$2")
  B prepare "$1" "${call[@]}" || return $?
  in="$(sed -n 's/^input: //p' "$W/log")"; out="$(sed -n 's/^output: //p' "$W/log")"; cp "$in" "$W/claude-stdin"
  jq --argjson m "$(grep -xE 'read-marker-[0-9]{10}' "$in" | jq -R . | jq -s .)" 'if .read_markers == ["@MARKERS"] then .read_markers = $m else . end' > "$out"
  B accept "$1" "${call[@]}" --model m1 --tokens 1000 --seconds 60
}
calls() { if [ -f "$W/codex-calls" ]; then grep -c . "$W/codex-calls"; else echo 0; fi; }

# ---- fixtures: a split ---------------------------------------------------------------------------
HEAD_="$(git -C "$P" rev-parse HEAD)"
split_brief() { # <needs, each the exact words of the issue>
  local n=0 w; echo "## Needs"; for w in "$@"; do n=$((n + 1)); printf -- '- N%s: "%s"\n' "$n" "$w"; done
  printf '\n## Touched\n- docs/domain/access.md: profile.\n\n## Drafts and superseded\nNone found.\n\n## Commit\n%s\n' "$HEAD_"; }
proc() { # <title> <needs, comma separated> [<jq filter>]
  jq -n --arg t "$1" --arg n "$2" '{title: $t, actor: "the actor of \($t)", trigger: "the trigger of \($t)", outcome: "the outcome of \($t)", changes: null, needs: ($n | split(",")), depends_on: []}' | jq "${3:-.}"; }
proposal() { # [<jq filter>], the processes on stdin
  jq -s '{processes: ., goal: 1, left_out: [], questions: [], read_markers: ["@MARKERS"]}' | jq "${1:-.}"; }
common() { jq '. + {taken: [{from: "A", took: "its titles", left: "its order", why_left: "N1 says otherwise"}, {from: "B", took: "its outcomes", left: null, why_left: null}], answers: []}' | jq "${1:-.}"; }
holds='{verdict: "holds", resolutions: [], defects: [], remarks: [], split: null, read_markers: ["@MARKERS"]}'
# ---- fixtures: the foundations ---------------------------------------------------------------------
foundations() { jq -n '{answer: "enough", stands_on: [{kind: "security", need: "who may invite", use: "reuse", paths: ["docs/domain/access.md"], why: null}],
  not_needed: (["provider", "storage", "cost", "quota", "shared component"] | map({kind: ., why: "nothing in the feature calls for it"})), missing: []}' | jq "${1:-.}"; }
enough() { foundations > "$W/enough.json"; B foundations "${2:-7}" "$1" "$W/enough.json"; } # <dir> [<issue>]: what exists is enough
one_process() { # <dir>: a split where both see one process
  enough "$1" && B split 7 "$1" "$W/one.md" && proc Invite N1 | proposal | claude "$1" proposal && proc Invite N1 | proposal > "$W/codex.json" && B codex "$1" proposal; }
split_brief "An owner invites someone." > "$W/one.md"
