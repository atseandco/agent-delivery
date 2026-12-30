#!/usr/bin/env bash
#
# What both reviewers of step 7 are shown beside the diff (issue #14), decided without a model:
#   - the quality rules that the diff touches, so that no rule is loosened unseen;
#   - the topics that its files call for, each with one short text (topics/<topic>.md);
#   - the technologies that the run was given (technology.sh reviewers), when the profile declares some.
#
#   diff-focus.sh <dir>    writes <dir>/diff-focus.md, the text that both inputs get as it is, empty when there is nothing to
#                          add; prints the same list, the topics picked, and the line of the pull request when there is one
#
# The diff is `git diff main`, renames followed, new files included. The list holds:
#   1. each changed file that the profile names under review_topics."quality-rules", with its changed lines;
#   2. in any other file, each added line that silences a rule or takes a test out of the run, in C#, MSBuild files,
#      TypeScript, JavaScript, shell, YAML, .editorconfig and package.json;
#   3. each test file deleted, or renamed to a name that no test runner takes.
# The topics are those of review_topics whose globs match a changed path, the former path of a renamed file included.
#
# It judges nothing, refuses nothing and stops nothing: the reviewers judge. What it does not see: each line is read alone, so
# that a line of a string or of a comment that spans several lines is read as code, and may be listed for nothing; a test taken out of a file
# that stays; a rule loosened in a file that the profile does not name, by another way than those of `silences`, below.
#
# Exit: 0 done, whatever is listed; 2 usage, or a file, git or the technologies of the run that cannot be read; 3 an invalid profile.

set -euo pipefail
export LC_ALL=C.UTF-8

die() { echo "diff-focus: $2" >&2; exit "$1"; }
HERE="$(dirname "$(realpath "$0")")"
TOPICS=(silent-failures tests database accessibility)

[ $# -eq 1 ] || die 2 "usage: diff-focus.sh <dir>"
TOP="$(git rev-parse --show-toplevel 2> /dev/null)" || die 2 "not inside a git work tree"
D="$(realpath -m -- "$1")"
case "$D/" in "$(realpath -m -- "$TOP")"/*) die 2 "$D is inside the work tree" ;; esac
[ -d "$D" ] || die 2 "no such directory: $D"
rm -f -- "$D/diff-focus.md" || die 2 "cannot remove $D/diff-focus.md"   # before anything can fail: that of an earlier cycle is never taken for this one
cd "$TOP"
git rev-parse -q --verify 'main^{commit}' > /dev/null || die 2 "no main to compare with"
bash "$HERE/profile.sh" check > /dev/null || exit $?
NAMED="$(bash "$HERE/profile.sh" get review_topics 2> /dev/null)" || NAMED='{}'
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
git ls-files -z --others --exclude-standard | xargs -0 -r git add --intent-to-add --

# git's own settings are overridden: the reading below relies on this exact form
git -c core.quotePath=false -c diff.external= diff --no-color --no-ext-diff --no-textconv -M -U0 --inter-hunk-context=0 \
  --src-prefix=a/ --dst-prefix=b/ main -- > "$W/diff" || die 2 "git diff failed"

# files: <number> <status A|D|M|R> <former path> <path>; lines: <number> <+|-> <line number> <text>. A hunk's header says how many
# lines it holds, so that a line of a file is never taken for a header.
awk -v files="$W/files" -v lines="$W/lines" '
  function plain(p) { if (p ~ /^".*"$/) { p = substr(p, 2, length(p) - 2); gsub(/\\t/, "\t", p); gsub(/\\"/, "\"", p); gsub(/\\\\/, "\\", p) } gsub(/\t/, " ", p); return p }
  function flush() { if (n) printf "%d\t%s\t%s\t%s\n", n, status, old, new > files }
  BEGIN { printf "" > files; printf "" > lines }
  del > 0 && /^-/ { printf "%d\t-\t%d\t%s\n", n, at++, substr($0, 2) > lines; del--; next }
  add > 0 && /^\+/ { if (!del0) { at = first; del0 = 1 } printf "%d\t+\t%d\t%s\n", n, at++, substr($0, 2) > lines; add--; next }
  /^diff --git / { flush(); n++; status = "M"; rest = substr($0, 12)   # both names are the same here, unless "rename" says otherwise
    if (rest ~ /^"/) { new = plain(substr(rest, 1, (length(rest) - 1) / 2)); new = substr(new, 3) } else new = plain(substr(rest, 3, (length(rest) - 5) / 2))
    old = new; next }
  /^new file mode/ { status = "A"; next }
  /^deleted file mode/ { status = "D"; next }
  /^rename from / { status = "R"; old = plain(substr($0, 13)); next }
  /^rename to / { new = plain(substr($0, 11)); next }
  /^@@ / { split($2, a, ","); split($3, b, ","); at = -a[1]; first = b[1] + 0
    del = ($2 ~ /,/) ? a[2] + 0 : 1; add = ($3 ~ /,/) ? b[2] + 0 : 1; del0 = 0; next }
  END { flush() }' "$W/diff" || die 2 "the diff could not be read"

# The numbers of the files that each topic names, by either path: "<topic> <number>" per line
jq -r 'to_entries[] | select(.key != "$comment") | .key as $t | .value[] | "\($t)\t\(.)"' <<< "$NAMED" > "$W/globs"
: > "$W/named"
if [ -s "$W/globs" ]; then
  mapfile -t globs < <(cut -f2- "$W/globs")
  bash "$HERE/profile.sh" regex "${globs[@]}" | paste <(cut -f1 "$W/globs") - > "$W/regexes"
  { cut -f1,3 "$W/files"; cut -f1,4 "$W/files"; } | sort -u > "$W/paths"
  for t in quality-rules "${TOPICS[@]}"; do
    awk -F '\t' -v t="$t" '$1 == t { print $2 }' "$W/regexes" > "$W/one"
    [ ! -s "$W/one" ] || { cut -f2- "$W/paths" | { grep -nE -f "$W/one" || true; } | cut -d: -f1 \
      | awk -F '\t' -v t="$t" 'NR == FNR { hit[$1] = 1; next } FNR in hit { print t "\t" $1 }' - "$W/paths" >> "$W/named"; }
  done
fi
awk -F '\t' '$1 == "quality-rules" { print $2 }' "$W/named" | sort -nu > "$W/rules"

# Only the lines that may matter go further: those of a file of rules, those that hold a word of `silences` in a form that it could
# take, and the tests that a deleted file declared
awk -F '\t' 'FILENAME == ARGV[1] { rule[$1] = 1; next } FILENAME == ARGV[2] { if ($2 == "D") gone[$1] = 1; next }
  ($1 in rule) { print; next }
  { l = tolower($0) }
  l ~ /disable|suppressmessage|auditsuppress|nowarn|warnings|ignore|nosonar|nosemgrep|gitleaks:|excludefromcode|explicit|continue-on-error|notests|--quiet|eslint |@ts-|generated_code|severity/ \
  || l ~ /(\.|assert\.|\[ *)(skip|only|todo|fixme|fail)|skip[a-z]* *[=:]|(only|todo) *:|\[ *skip|^[0-9]+\t.\t[0-9]+\t *skip|(xit|xtest|xdescribe|fit|fdescribe) *[(.]/ \
  || l ~ /\|\| *(true|:|exit)|(if|#if)[ :].*(false|0)|>[ ]*(false|none|disable)/ \
  || (($1 in gone) && l ~ /fact|theory|\[ *test|(it|test)[(.]/)' "$W/rules" "$W/files" "$W/lines" > "$W/kept"

jq -Rrn --rawfile files "$W/files" --rawfile rules "$W/rules" --arg top "$TOP" '
  # What a line is made of, by language: its code, its strings emptied, and each of its comments
  def STRINGS: "\"(?:[^\"\\\\]|\\\\.)*\"|\u0027(?:[^\u0027\\\\]|\\\\.)*\u0027";
  def SLASHES: "(?<c>//.*$|/\\*.*?(?:\\*/|$))";
  def HASH: "(?<c>(?:^|(?<=\\s))#.*$)";
  def lexer($lang):
    if $lang == "cs" then "(?<s>\"\"\".*?\"\"\"|(?:@\\$?|\\$@)\"(?:[^\"]|\"\")*\"|" + STRINGS + ")|" + SLASHES
    elif $lang == "js" then "(?<s>`(?:[^`\\\\]|\\\\.)*`|" + STRINGS + ")|" + SLASHES
    elif $lang == "xml" then "(?<s>\u0000)|(?<c><!--.*?(?:-->|$))"
    else "(?<s>" + STRINGS + ")|" + HASH end;
  def code($lang): if $lang == "json" then . elif ($lang | IN("cs", "js")) and test("^\\s*\\*(\\s|/|$)") then ""
    else gsub(lexer($lang); if .c then " " elif ($lang | IN("yaml", "xml")) then .s else "\"\"" end) end;
  def comments($lang): [ match(lexer($lang); "g").captures[] | select(.name == "c" and .string != null) | .string ];
  def language: (split("/") | last) as $f
    | if $f | test("\\.(cs|csx|razor|cshtml)$") then "cs" elif $f | test("\\.([cm]?[jt]sx?|vue|svelte)$") then "js"
      elif $f | test("\\.(sh|bash|bats|zsh)$|^[^.]+$|^Dockerfile") then "shell" elif $f | test("\\.ya?ml$") then "yaml"
      elif $f | test("\\.(csproj|props|targets|fsproj|vbproj)$") then "xml" elif $f == "package.json" then "json"
      elif $f | test("^\\.(editorconfig|globalconfig)$|\\.(globalconfig|editorconfig)$") then "ini" else null end;
  def in_tests: test("(^|/)(tests?|__tests__|e2e|specs?)/|\\.(test|spec)\\.|(Tests?|Specs?)\\.cs$|\\.[A-Za-z]*Tests?/");
  def named_test: test("\\.(test|spec)\\.([cm]?[jt]sx?|sh|bash)$|(Tests?|Specs?)\\.cs$|\\.bats$");
  def declares_test: test("\\[\\s*\\w*(Fact|Theory|TestMethod|TestCase|Test)\\b|(^|[^.\\w])(it|test)(\\.\\w+)*\\(");

  # The commands that a rule or a test makes fail, and how their failure is ignored
  def in_shell:
    if test("(^|[\\s;&|(\"])((dotnet|pnpm|npm|npx|yarn|tsc|eslint|vitest|jest|playwright|shellcheck|actionlint)\\s|(bash |sh |\\./)?[^\\s=]*test[^\\s/]*\\.sh\\b)[^|;]*\\|\\|\\s*(true|:|exit 0)(\\W|$)") then "a failure of a check ignored"
    elif test("--passWithNoTests|--ignore-exit-code|eslint\\b[^|;&]*\\s--quiet\\b") then "a check that passes when it should not"
    elif test("(-|/)p(roperty)?:(NoWarn=|TreatWarningsAsErrors=false|RunAnalyzers=false)|(\\s|^)[-/](p:)?nowarn[:=]"; "i") then "a warning ignored" else empty end;

  # Why an added line silences a rule or takes a test out of the run, or nothing
  def silences($lang; $path):
    code($lang) as $code | comments($lang) as $said | ($path | in_tests) as $tests
    | if $lang == "cs" then
        if test("^\\s*#\\s*pragma\\s+warning\\s+disable\\b") then "a warning disabled"
        elif test("^\\s*#\\s*nullable\\s+disable\\b") then "null checks disabled"
        elif test("^\\s*#\\s*if\\s+(false|0)\\b") then "code taken out"
        elif $code | test("(^|[\\[.,:(]\\s*)(Unconditional)?SuppressMessage(Attribute)?\\s*\\(") then "a rule suppressed"
        elif $code | test("\\[[^\\]]*\\bExcludeFromCodeCoverage\\b") then "taken out of the coverage"
        elif ($code | test("\\[.*\\(.*\\bSkip(Unless|When|Type|Exceptions)?\\s*=[^=]"))
          or ($tests and ($code | test("^\\s*Skip(Unless|When)?\\s*=\\s*(\"\"|nameof\\([^)]*\\))\\s*[,)]|\\bAssert\\.Skip\\w*\\(|\\[\\s*(Ignore|Skip|Explicit)\\s*[(\\],]|\\[.*\\bExplicit\\s*=\\s*true"))) then "a test skipped"
        else empty end
      elif $lang == "js" then
        if any($said[]; test("^(//+|/\\*+)[\\s*]*eslint-disable")) or test("^\\s*eslint-disable") or any($said[]; test("^/\\*\\s*eslint\\s.*(\"off\"|\u0027off\u0027|\"warn\"|\u0027warn\u0027|:\\s*\\[?\\s*[01]\\b|:\\s*(off|warn)\\b)")) then "ESLint silenced"
        elif any($said[]; test("^(//+|/\\*+)[\\s*]*@ts-(ignore|expect-error|nocheck)\\b")) then "the type check silenced"
        elif any($said[]; test("^(//+|/\\*+)[\\s*]*(biome-ignore|oxlint-disable|stylelint-disable)\\b")) then "a lint rule silenced"
        elif any($said[]; test("^(//+|/\\*+)[\\s*]*(istanbul|c8|v8) ignore\\b")) then "taken out of the coverage"
        elif $code | test("\\bignore(BuildErrors|DuringBuilds)\\s*:\\s*true\\b") then "a check of the build ignored"
        elif $code | test("(^|[^.\\w])(it|test|describe|suite|context|specify|bench)(\\.\\w+|\\([^()]*\\))*\\.(skip|only|todo|fixme|failing|fails?|skipIf|runIf)\\s*[(.`]") then
          if $code | test("\\.only\\b") then "a test made exclusive" else "a test skipped" end
        elif $tests and ($code | test("(^|[^.\\w])(xit|xtest|xdescribe)\\s*[(.]|\\b(ctx|context|t|testInfo|this)\\.(skip|fixme)\\(|[{,]\\s*(skip|todo)\\s*:\\s*(true|\"\")")) then "a test skipped"
        elif $tests and ($code | test("(^|[^.\\w])(fit|fdescribe)\\s*[(.]|[{,]\\s*only\\s*:\\s*true")) then "a test made exclusive"
        else empty end
      elif $lang == "xml" then
        $code | if test("<NoWarn>|\\bNoWarn=|<WarningsNotAsErrors>|<TreatWarningsAsErrors[^>]*>\\s*false|<NuGetAuditSuppress\\b|<NuGetAudit>\\s*false"; "i") then "a warning ignored"
        elif test("<(EnableNETAnalyzers|RunAnalyzers\\w*|EnforceCodeStyleInBuild)[^>]*>\\s*false|<Analysis(Level|Mode)\\w*[^>]*>\\s*none|<Nullable>\\s*disable"; "i") then "a check of the build turned off"
        elif test("<IsTestProject>\\s*false"; "i") then "tests taken out of the run" else empty end
      elif $lang == "ini" then if $code | test("severity\\s*=\\s*(none|silent|suggestion)\\b|generated_code\\s*=\\s*true"; "i") then "a severity lowered" else empty end
      elif $lang == "json" then in_shell
      elif any($said[]; test("^#\\s*(shellcheck disable=|hadolint ignore=|yamllint disable|zizmor: ignore)")) then "a lint rule silenced"
      elif $lang == "yaml" then
        if $code | test("^\\s*(-\\s+)?[\"\u0027]?continue-on-error[\"\u0027]?\\s*:\\s*(?!false\\b)\\S") then "a failure of a check ignored"
        elif $code | test("^\\s*(-\\s+)?if\\s*:\\s*[\"\u0027]?(false\\b|\\$\\{\\{\\s*false\\s*\\}\\})") then "a step taken out" else $code | in_shell end
      elif $lang == "shell" then
        if ($path | endswith(".bats")) and ($code | test("^\\s*skip(\\s|$)")) then "a test skipped" else $code | in_shell end
      else empty end
    // (if any($said[]; test("\\bNOSONAR\\b|^\\S+\\s*nosemgrep\\b|gitleaks:allow")) then "a rule silenced" else empty end);

  def trimmed: sub("^\\s+"; "") | sub("\\s+$"; "");
  def shown: split($top) | join(".") | sub("\r$"; "") | if length > 300 then .[0:300] + " (cut)" else . end;
  def quoted: "`" + . + "`";

  ($files | rtrimstr("\n") | [ splits("\n") | select(. != "") | split("\t") | {key: .[0], value: {status: .[1], old: .[2], path: .[3]}} ] | from_entries) as $f
  | ([ $rules | splits("\n") | select(. != "") | {key: ., value: true} ] | from_entries) as $rule
  | [ inputs | capture("^(?<n>[0-9]+)\t(?<sign>[-+])\t(?<at>[0-9]+)\t(?<text>.*)$") ] as $lines
  | (reduce ($lines[] | select($rule[.n])) as $l ({}; .[$l.n] += [$l])) as $changed
  | (reduce ($lines[] | select(.sign == "-" and $f[.n].status == "D" and (.text | declares_test))) as $l ({}; .[$l.n] = true)) as $tested
  # What a file loses, so that a line that only moves within it is not taken for a new one
  | (reduce ($lines[] | select(.sign == "-")) as $l ({}; .[$l.n + " " + ($l.text | trimmed)] += 1)) as $lost
  | (reduce ($lines[] | select(.sign == "-")) as $l ({}; .[$l.text | trimmed] = $f[$l.n].old)) as $left
  | (reduce ($lines[] | select(.sign == "+" and ($rule[.n] | not))) as $l ({lost: $lost, moved: 0, found: []};
      ($f[$l.n].path) as $p | ($p | language) as $lang | (if $lang then first($l.text | silences($lang; $p)) // null else null end) as $why
      | if $why == null then . else ($l.n + " " + ($l.text | trimmed)) as $k
          | if (.lost[$k] // 0) > 0 then .lost[$k] -= 1 | .moved += 1
            else .found += [{path: $p, at: $l.at, why: $why, text: $l.text, from: $left[$l.text | trimmed]}] end end)) as $inline
  | [ $f | to_entries[] | .key as $n | .value | select(.status == "D" or .status == "R")
      | if .status == "D" then select((.old | named_test) or ((.old | in_tests) and $tested[$n]))
        else select((.old | named_test) and (.path | named_test | not)) end ] as $gone
  | ([ $f | to_entries[] | select($rule[.key]) | .key as $n | .value
       | "- \(.path | quoted), a file of quality rules, \({A: "new", D: "deleted", M: "changed", R: "renamed from \(.old | quoted)"}[.status])" + (if $changed[$n] then ":" else "" end),
         ($changed[$n] // [] | .[] | "  \(.at) \(.sign) \(.text | shown)") ]
     + [ $inline.found[] | "- \(.path + ":" + .at | quoted), \(.why)\(if .from and .from != .path then ", a line that left \(.from | quoted)" else "" end):", "  + \(.text | shown)" ]
     + [ $gone[] | "- \(.old | quoted), " + (if .status == "D" then "test file deleted" else "test file renamed to \(.path | quoted), which no test runner takes" end) ]) as $list
  | {list: $list, moved: $inline.moved,
     rules: [ $f | to_entries[] | select($rule[.key]) | .value.path ], silenced: ([ $inline.found[].path ] | unique), gone: [ $gone[].old ]}
  | tojson' "$W/kept" > "$W/found" || die 2 "the diff could not be read"

picked=()
for t in "${TOPICS[@]}"; do if grep -q "^$t$(printf '\t')" "$W/named"; then picked+=("$t"); fi; done
# What the run was given of its technologies: composed again now. When it cannot be, no file is left that lacks it
rc=0; bash "$HERE/technology.sh" reviewers "$D" > /dev/null || rc=$?
case "$rc" in 0) ;; 1) rm -f -- "$D/technology-reviewers.md" ;; *) die "$rc" "the text of the technologies could not be composed" ;; esac
if jq -e '.list != []' "$W/found" > /dev/null || [ "${#picked[@]}" -gt 0 ]; then echo 1 > "$W/any"; fi

{
  if jq -e '.list != []' "$W/found" > /dev/null; then cat -- "$HERE/topics/quality-rules.md"; echo; jq -r '.list[]' "$W/found"; echo; fi
  if [ "${#picked[@]}" -gt 0 ]; then
    printf '%s\n' "# What to look at in this diff" "" \
      "Its files call for the points below. They say where to look, never what blocks: the priorities, the evidence and the verdict stay" \
      "those of AGENTS.md. Where AGENTS.md or a CLAUDE.md of this repository says otherwise, it prevails."
    for t in "${picked[@]}"; do echo; cat -- "$HERE/topics/$t.md"; done
  fi
  if [ -s "$D/technology-reviewers.md" ]; then [ ! -s "$W/any" ] || echo; cat -- "$D/technology-reviewers.md"; fi
} > "$D/diff-focus.md" || die 2 "cannot write $D/diff-focus.md"

if jq -e '.list != []' "$W/found" > /dev/null; then echo "quality rules: $(jq -r '[.list[] | select(startswith("- "))] | length' "$W/found") to judge"; jq -r '.list[]' "$W/found"
else echo "quality rules: none"; fi
jq -r 'select(.moved > 0) | "\(.moved) line\(if .moved > 1 then "s" else "" end) moved within its file, not listed"' "$W/found"
echo "topics: $( [ "${#picked[@]}" -gt 0 ] && printf '%s\n' "${picked[@]}" | paste -sd, - | sed 's/,/, /g' || echo none)"
jq -r 'def named($why): .[] | "`\(.)` (\($why))"; select(.list != [])
  | [ (.rules | named("file of rules")), (.silenced | named("rule or test silenced")), (.gone | named("test file deleted")) ]
  | "pull request: Quality rules touched: \(join(", "))."' "$W/found"
if [ -s "$D/diff-focus.md" ]; then echo "for both inputs: $D/diff-focus.md"; else echo "for both inputs: nothing to add"; fi
