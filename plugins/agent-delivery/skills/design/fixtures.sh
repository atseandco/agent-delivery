# What the suites of the design skill share, sourced by design.test.sh and hold.test.sh, never run: a small
# product repository, a profile, stubs of codex and gh, the outputs of both designers, and the count.
# Everything is built at runtime under mktemp -d. Nothing reaches Codex or GitHub. The outputs are
# validated by the real ajv-cli, as in review.test.sh.
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
S="$HERE/design.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export AGENT_WITHHELD_DIR="$W/withheld"
export TMPDIR="$W/tmp"; mkdir -p "$TMPDIR"   # Codex's copies too: review.test.sh counts those in /tmp
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); [ -f "$W/log" ] && tail -3 "$W/log" | sed 's/^/    /'; fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }

# ---- the product, its profile, the stubs ----------------------------------------------------
P="$W/product"; git init -q "$P"
printf 'You are a reviewer.\n' > "$P/AGENTS.md"; printf '.claude/logs/\n' > "$P/.gitignore"
git -C "$P" add -A; git -C "$P" -c user.name=t -c user.email=t@example.com commit -qm init
HEADSHA="$(git -C "$P" rev-parse HEAD)"
printf '{"repository": "o/r", "logins": {"agent": "bot", "maintainer": "maint"}, "run_bounds": {"minutes_per_codex_review": 15}}\n' > "$W/profile.json"
export AGENT_PROFILE="$W/profile.json" RUN_LOG_DIR="$W/runlog"
unset CLAUDE_PROJECT_DIR
mkdir -p "$W/bin"
# codex: answers with $W/codex.json, its "@SHA" and "@MARKERS" filled from the input, as a model
# that read all of it would; records its arguments and its input; one line per call.
cat > "$W/bin/codex" <<STUB
#!/usr/bin/env bash
case "\$1" in --version) echo "codex-cli 0.0.0-stub"; exit;; login) echo "Logged in using ChatGPT"; exit;; esac
echo call >> "$W/codex-calls"; printf '%s\n' "\$@" > "$W/args"; cat > "$W/stdin"
out=""; while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && out="\$2"; shift; done
printf 'model: stub-model\nreasoning effort: high\n' >&2
[ -n "\${STUB_WRITE:-}" ] && echo x > "\$STUB_WRITE"
[ -n "\${STUB_EXIT:-}" ] && exit "\$STUB_EXIT"
# The usage limit, as Codex 0.180.0 reported it on 2026-12-24: the -o file is there, empty; what it said on
# the way is on stderr; the message comes twice, then the tokens; exit 1.
if [ -n "\${STUB_LIMIT:-}" ]; then
  : > "\$out"; printf 'codex\nI will read the rules first.\n\nERROR: %s\nERROR: %s\ntokens used\n46,806\n' "\$STUB_LIMIT" "\$STUB_LIMIT" >&2; exit 1
fi
[ -z "\${STUB_NOTHING:-}" ] || { : > "\$out"; echo "Warning: no last agent message; wrote empty content to \$out" >&2; exit 0; }
sha="\$(sed -n 's/^proposal sha256: \([0-9a-f]\{64\}\)\$/\1/p' "$W/stdin" | tail -1)"
grep -xE 'read-marker-[0-9]{10}' "$W/stdin" | jq -R . | jq -s . > "$W/m"
jq --arg s "\$sha" --slurpfile m "$W/m" 'if .proposal_sha256? == "@SHA" then .proposal_sha256 = \$s else . end
  | if .read_markers == ["@MARKERS"] then .read_markers = \$m[0] else . end' "$W/codex.json" > "\$out"
# An answer all the same, and then an error: in its file, or on stderr only
if [ "\${STUB_LATE:-}" = file ]; then echo 'ERROR: stream disconnected' >&2; exit 1; fi
if [ "\${STUB_LATE:-}" = stderr ]; then { echo codex; cat "\$out"; echo 'ERROR: stream disconnected'; } >&2; : > "\$out"; exit 1; fi
printf 'tokens used\n12,345\n' >&2
STUB
# gh: keeps each body it is asked to post in $W/posted-<n>, and fails on the post numbered GH_FAIL;
# serves $W/issue.json as an issue and the first comment posted as a comment of issue 7
cat > "$W/bin/gh" <<STUB
#!/usr/bin/env bash
file=""; for a in "\$@"; do case "\$a" in body=@*) file="\${a#body=@}";; esac; done
if [ -z "\$file" ]; then
  case "\$*" in
    *issues/comments/1*) jq -n --rawfile b "$W/posted-1" '{body: \$b, user: {login: "bot"}, issue_url: "https://api.github.com/repos/o/r/issues/7"}';;
    *) cat "$W/issue.json";;
  esac; exit
fi
printf '%s\n' "\$@" > "$W/gh-args"; echo post >> "$W/posts"; n="\$(grep -c . "$W/posts")"
[ "\${GH_FAIL:-}" = "\$n" ] && { echo "HTTP 502" >&2; exit 1; }
cp "\$file" "$W/posted-\$n"; echo "https://github.com/o/r/issues/7#issuecomment-\$n"
STUB
chmod +x "$W/bin/codex" "$W/bin/gh"
D() { (cd "${IN:-$P}" && PATH="$W/bin:$PATH" bash "$S" "$@") > "$W/log" 2>&1; }
posts() { if [ -f "$W/posts" ]; then grep -c . "$W/posts"; else echo 0; fi; }
noposts() { rm -f "$W/posts" "$W/gh-args" "$W"/posted-*; }
calls() { if [ -f "$W/codex-calls" ]; then grep -c . "$W/codex-calls"; else echo 0; fi; }

# ---- fixtures -------------------------------------------------------------------------------
brief() { # [<commit>]
  printf '## Need\nLimit wrong codes.\n\n## What must be true at the end\nAt most 20 wrong codes per address per hour.\n\n## Constraints\nNo new service.\n\n## Active decisions\nNone found.\n\n## Commit\n%s\n' "${1:-$HEADSHA}"
}
answer() { jq -n '{real_problem: "p", existing_capability: "e", from_scratch: "f", team_of_one: "t", model_for_later: "m",
  solutions: [{choice: "D1", solution: "s", alternative: "a", wrong_if: "w"}],
  facts_to_check: [{fact: "f", changes: "c", where: "README.md"}], read_markers: ["@MARKERS"]}'; }
Q='{"kind":"spending","question":"Is 40 euros a month accepted?"}'
# choice <id> [<jq filter>]
choice() { jq -n --arg id "$1" '{id: $id, title: ("title " + $id), decision: ("decision of " + $id),
  end_state: {reached: true, how: "a counter"}, maintainer_question: null, reversible: true,
  safest_option: {option: ("safest of " + $id), trade_off: "slower"},
  rejected: [{option: "r", why: "y"}], evidence: [{fact: "f", source: "README.md"}],
  assumptions: ["as"], reopen_if: ["ro"], sorting: [{kind: "agreement", point: "x"}], revision: null}' | jq "${2:-.}"; }
proposal() { jq -s '{problem: "prob", choices: ., read_markers: ["@MARKERS"]}' "$@"; }
# v <id> <agreed|agreed_with_checks|approach_fails> [<jq filter>]
v() { jq -n --arg id "$1" --arg v "$2" '{choice: $id, verdict: $v, reason: "why", end_state_reached: ($v != "approach_fails"),
  checks: (if $v == "agreed_with_checks" then [{title: ("check of " + $id), criterion: ("test of " + $id + " passes")}] else [] end),
  failure: (if $v == "approach_fails" then {kind: "constraint_broken", broken: "No new service", evidence: "it adds one", replacement: ("replacement of " + $id)} else null end),
  maintainer_question: null}' | jq "${3:-.}"; }
verdict() { jq -s '{proposal_sha256: "@SHA", verdicts: ., read_markers: ["@MARKERS"]}' "$@"; }
# A Claude call: prepare, answer in the subagent's place with stdin, accept.
claude() { # <dir> <call> [accept options]
  local d="$1" c="$2" in out m; shift 2
  D prepare "$d" "$c" || return $?
  in="$(sed -n 's/^input: //p' "$W/log")"; out="$(sed -n 's/^output: //p' "$W/log")"
  cp "$in" "$W/claude-stdin"; echo "$in" > "$W/claude-in"
  m="$(grep -xE 'read-marker-[0-9]{10}' "$in" | jq -R . | jq -s .)"
  jq --argjson m "$m" 'if .read_markers == ["@MARKERS"] then .read_markers = $m else . end' > "$out"
  D accept "$d" "$c" "$@"
}
codex() { cat > "$W/codex.json"; D codex "$1" "$2"; }   # <dir> <call>, its answer on stdin
start() { # <dir> <level> [<issue>]: up to the facts; made once per level and issue, then copied
  local t="$W/started-$2-${3:-none}"
  if [ ! -d "$t" ]; then
    brief > "$W/brief.md"; D brief "$t" "$2" "$W/brief.md" ${3:+"$3"}
    answer | claude "$t" answer; answer | codex "$t" answer
    printf 'Nothing to check: no fact changes a choice.\n' > "$W/facts.md"; D facts "$t" "$W/facts.md"
  fi
  cp -r "$t" "$1"
}
c() { choice "$@" > "$W/c-$1.json"; }
vv() { v "$@" > "$W/v-$1.json"; }
proposed() { # <dir> <level> [<issue>]: up to an accepted proposal of the choices in $W/c-D*.json
  start "$@"; proposal "$W"/c-D*.json | claude "$1" proposal
}
clean() { rm -f "$W"/c-D*.json "$W"/v-D*.json; }
end_suite() {
  ok "the repository is unchanged" '[ -z "$(git -C "$P" status --porcelain)" ] && [ "$(git -C "$P" rev-parse HEAD)" = "$HEADSHA" ]'
  echo "== $pass passed, $fail failed"
  [ "$fail" -eq 0 ]
}
