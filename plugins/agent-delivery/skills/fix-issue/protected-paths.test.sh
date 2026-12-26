#!/usr/bin/env bash
# Tests for protected-paths.sh (issue #382): which changed paths are protected under
# ADR-ORG-009 §4, one path of each protected class, paths that only look protected, a diff
# with none, and the diff of a branch read from git; then what the maintainer has opened on an
# issue (issue #35). Every fixture is built at runtime in a temporary directory; nothing reaches GitHub.
#
#   bash plugins/agent-delivery/skills/fix-issue/protected-paths.test.sh      # from the repository root
set -u
S="$(cd "$(dirname "$(realpath "$0")")" && pwd)/protected-paths.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
# The table comes from the repository profile (issue #460). This repository has none, so the test
# writes one: the table of saas-btp's profile at the import, which cases 1 to 5 were written for.
cat > "$W/profile.json" <<'EOF'
{
  "schema": "agent-profile/1",
  "protected_paths": [
    { "class": 9, "patterns": [".github/workflows/deliver-*.yml", ".github/workflows/deploy-*.yml", ".github/workflows/publish-*.yml", "infra/coolify/**"] },
    { "class": 7, "patterns": [".claude-context/context/decisions/**", "docs/business-processes/*/process.md", "docs/business-processes/*/acceptance.md", "docs/business-processes/*/contract.md", "docs/domain/**"] },
    { "class": 6, "patterns": [".claude/**", ".claude-plugin/**", "plugins/**", "CLAUDE.md", "**/CLAUDE.md", "AGENTS.md", ".mcp.json", ".github/**"] },
    { "class": 5, "patterns": ["SECURITY.md"] },
    { "class": 9, "patterns": ["infra/**"] }
  ]
}
EOF
export AGENT_PROFILE="$W/profile.json"
pass=0; fail=0
expect() { if [ "$2" = "$3" ]; then echo "PASS $1 (exit $3)"; pass=$((pass+1)); else echo "FAIL $1 (expected $2, got $3)"; fail=$((fail+1)); fi; }
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }
# protected <path>: the path alone, read from standard input, is listed as protected
protected() { [ "$(printf '%s\n' "$1" | bash "$S" - 2>/dev/null)" = "$1" ]; }
# free <path>: the path alone is not listed, and the script still succeeds
free() { out="$(printf '%s\n' "$1" | bash "$S" - 2>/dev/null)" && [ -z "$out" ]; }

# 1. One path of each protected class (ADR-ORG-009 §3), and infra/**
ok "class 9: deploy workflow"            'protected .github/workflows/deploy-api-staging.yml'
ok "class 9: deliver workflow"           'protected .github/workflows/deliver-api-staging.yml'
ok "class 9: publish workflow"           'protected .github/workflows/publish-api-images.yml'
ok "class 9: infra/coolify"              'protected infra/coolify/identity/compose.yml'
ok "class 7: a decision"                 'protected .claude-context/context/decisions/ai-os/ADR-ORG-009-x.md'
ok "class 7: process.md"                 'protected docs/business-processes/BP-002-access-platform/process.md'
ok "class 7: acceptance.md"              'protected docs/business-processes/BP-002-access-platform/acceptance.md'
ok "class 7: contract.md"                'protected docs/business-processes/BP-002-access-platform/contract.md'
ok "class 7: docs/domain"                'protected docs/domain/person.md'
ok "class 6: .claude"                    'protected .claude/skills/fix-issue/SKILL.md'
ok "class 6: root CLAUDE.md"             'protected CLAUDE.md'
ok "class 6: nested CLAUDE.md"           'protected apps/api/CLAUDE.md'
ok "class 6: AGENTS.md"                  'protected AGENTS.md'
ok "class 6: .mcp.json"                  'protected .mcp.json'
ok "class 6: other .github path"         'protected .github/workflows/ci-api.yml'
ok "class 6: pull request template"      'protected .github/pull_request_template.md'
ok "class 5: SECURITY.md"                'protected SECURITY.md'
ok "class 4 under infra/: infra/**"      'protected infra/supabase/config.toml'
ok "infra/**: any other infra path"      'protected infra/docker/compose.yml'
ok "class 6: the plugin"                  'protected plugins/agent-delivery/skills/fix-issue/SKILL.md'
ok "class 6: the marketplace"             'protected .claude-plugin/marketplace.json'

# 2. Paths that are not protected, some of them close to a protected pattern
ok "class 3: code"                       'free apps/api/src/Program.cs'
ok "class 4: openapi"                    'free apps/api/openapi/openapi.json'
ok "class 2: package.json"               'free package.json'
ok "class 1: other BP document"          'free docs/business-processes/BP-002-access-platform/notes.md'
ok "class 1: README.md"                  'free README.md'
ok "BP document one level too deep"      'free docs/business-processes/BP-002/drafts/contract.md'
ok "not a CLAUDE.md"                     'free docs/MY-CLAUDE.md'
ok "not .claude/"                        'free .claude-context/context/product/issues-convention.md'
ok "not a decisions file"                'free .claude-context/context/decisions-notes.md'
ok "workflow name only looks like one"   'free scripts/ci/deploy-api.yml'

# 3. A list: only the protected paths, in input order, once each
printf '%s\n' apps/api/src/A.cs .claude/hooks/run-record.sh docs/domain/person.md \
  apps/api/src/A.cs .claude/hooks/run-record.sh >"$W/list"
bash "$S" - <"$W/list" >"$W/3.out"; expect "list" 0 $?
ok "list: protected paths, in order, once" '[ "$(cat "$W/3.out")" = "$(printf "%s\n" .claude/hooks/run-record.sh docs/domain/person.md)" ]'

# 4. A diff with no protected path: nothing printed, exit 0
printf '%s\n' apps/api/src/A.cs apps/web/app/page.tsx >"$W/none"
bash "$S" - <"$W/none" >"$W/4.out"; expect "none" 0 $?
ok "none: nothing printed" '[ ! -s "$W/4.out" ]'
printf '' | bash "$S" - >"$W/4b.out"; expect "empty input" 0 $?
ok "empty input: nothing printed" '[ ! -s "$W/4b.out" ]'

# 5. A branch read from git: changed, added, deleted and renamed paths against its base
G="$W/repo"; git init -q -b main "$G"
gitq() { git -C "$G" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
mkdir -p "$G/.claude/hooks" "$G/apps/api" "$G/docs/domain"
echo a >"$G/.claude/hooks/old.sh"; echo a >"$G/apps/api/A.cs"; echo a >"$G/SECURITY.md"
gitq add -A; gitq commit -qm base
gitq switch -qc work
gitq mv .claude/hooks/old.sh apps/api/moved.sh        # a protected path renamed out
echo b >>"$G/apps/api/A.cs"                           # a free path changed
echo a >"$G/docs/domain/new.md"                       # a protected path added
gitq rm -q SECURITY.md                                # a protected path deleted
gitq add -A; gitq commit -qm work
(cd "$G" && bash "$S" main) >"$W/5.out"; expect "git" 0 $?
ok "git: renamed-out, deleted and added protected paths" '[ "$(sort "$W/5.out")" = "$(printf "%s\n" .claude/hooks/old.sh SECURITY.md docs/domain/new.md | sort)" ]'
ok "git: only the branch's changes" '! grep -q apps/ "$W/5.out"'
(cd "$G" && bash "$S" no-such-base) >/dev/null 2>&1; expect "git: unknown base" 2 $?

# 5b. Another repository's profile: its own table, every path protected
jq -n '{schema: "agent-profile/1", protected_paths: [{class: 9, patterns: ["**"]}]}' > "$W/all.json"
ok "another profile: any path protected" '[ "$(printf "%s\n" main.tf modules/a/b.tf | AGENT_PROFILE="$W/all.json" bash "$S" - 2>/dev/null)" = "$(printf "%s\n" main.tf modules/a/b.tf)" ]'
jq -n '{schema: "agent-profile/1", protected_paths: [{class: 6, patterns: [".github/**"]}]}' > "$W/gh.json"
ok "another profile: its table only" '[ -z "$(printf "%s\n" .claude/x docs/domain/p.md | AGENT_PROFILE="$W/gh.json" bash "$S" - 2>/dev/null)" ]'
printf '.claude/x\n' | AGENT_PROFILE="$W/none.json" bash "$S" - >/dev/null 2>"$W/5b.err"; expect "no profile: refused" 2 $?
ok "no profile: says so" 'grep -qF "profile" "$W/5b.err"'
jq -n '{schema: "agent-profile/1", protected_paths: []}' > "$W/empty.json"
printf '.claude/x\n' | AGENT_PROFILE="$W/empty.json" bash "$S" - >/dev/null 2>&1; expect "no pattern: refused" 2 $?

# 6. Usage
bash "$S" >/dev/null 2>&1; expect "usage: no argument" 2 $?
bash "$S" a b >/dev/null 2>&1; expect "usage: two arguments" 2 $?

# 7. approved: what the maintainer opened on the issue (issue #35). A stub `gh` serves saved pages of GitHub's answer,
# and refuses a call that would read the first page alone.
export GH_LOG="$W/gh.log" PAGES="$W/pages.json"; mkdir -p "$W/bin"
cat > "$W/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case "$*" in "api graphql "*--paginate*--slurp*|"api graphql "*--slurp*--paginate*) ;; *) echo "unexpected: $*" >&2; exit 1 ;; esac
cat "$PAGES"; [ ! -e "$PAGES.fails" ]
STUB
chmod +x "$W/bin/gh"; export PATH="$W/bin:$PATH"
jq '. + {logins: {agent: "bot[bot]", maintainer: "maint"}}' "$W/profile.json" > "$W/profile7.json"; export AGENT_PROFILE="$W/profile7.json"
U=https://example.invalid/i/7
# GitHub's GraphQL names an App without the "[bot]" that its REST API and the profile write
actor='def actor($l): if $l == "" then null else {__typename: (if $l | endswith("[bot]") then "Bot" else "User" end), login: ($l | sub("\\[bot\\]$"; ""))} end;'
change() { jq "$@" "$PAGES" > "$PAGES.new" && mv "$PAGES.new" "$PAGES"; }
# issue <author> <body> [<last editor>]: the issue, without a comment; comment <author> <body> [<last editor>] adds one
issue() {
  rm -f "$PAGES.fails"; N=0
  jq -n --arg a "$1" --arg b "$2" --arg e "${3:-}" --arg u "$U" "$actor"'[{data: {repository: {issue: {url: $u, body: $b, author: actor($a), editor: actor($e),
    lastEditedAt: (if $e == "" then null else "2026-12-24T00:00:00Z" end), comments: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: []}}}}}]' > "$PAGES"
}
comment() {
  N=$((N+1))
  change --arg a "$1" --arg b "$2" --arg e "${3:-}" --arg u "$U#c$N" "$actor"'.[-1].data.repository.issue.comments.nodes += [{url: $u, body: $b, author: actor($a), editor: actor($e),
    lastEditedAt: (if $e == "" then null else "2026-12-24T00:00:00Z" end)}]'
}
page() { change '.[-1].data.repository.issue.comments.pageInfo.hasNextPage = true | . + [.[-1] | .data.repository.issue.comments = {pageInfo: {hasNextPage: false}, nodes: []}]'; }
said() { issue 'bot[bot]' "## Scope"; comment maint "$1"; }              # one approval, on an issue of the agent
approved() { printf '%s\n' "$@" > "$W/files"; bash "$S" approved 7 --file "$W/files" > "$W/7.out" 2> "$W/7.err"; }
# opens <name> <path>, closed <name> <path>: what the check says of that path alone, with the issue as it stands
verdict() { # <name> <path> <exit> <line>
  local rc=0; approved "$2" || rc=$?
  if [ "$rc" = "$3" ] && grep -qF -- "$4" "$W/7.out"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1 (exit $rc: $(cat "$W/7.out" "$W/7.err"))"; fail=$((fail+1)); fi
}
opens() { verdict "$1" "$2" 0 "open: $2 $U"; }
closed() { verdict "$1" "$2" 13 "not open: $2"; }
named() { sed -n 's/^not open: //p' "$W/7.out"; }
A="Approved (ADR-ORG-009 §4): this issue may change"
C=docs/business-processes/x/contract.md

# 7a. Who approves, and where
said "$A \`$C\`."
opens  "a comment of the maintainer" "$C"
closed "  another protected path" docs/business-processes/y/contract.md
issue maint $'## Goal\n\nx\n\n## Scope\n\n- `docs/domain/person.md`\n\n## Done when\n\n`docs/domain/other.md`'
opens  "the Scope of the maintainer's issue" docs/domain/person.md
ok     "  it says who opened it" 'grep -qxF "how: created by the maintainer" "$W/7.out"'
closed "  a path named after the Scope's end" docs/domain/other.md
issue other $'## Scope\n\n- `docs/domain/person.md`';    closed "the same Scope on another login's issue" docs/domain/person.md
issue 'bot[bot]' $'## Scope\n\n- `docs/domain/person.md`'; closed "the same Scope on the agent's issue" docs/domain/person.md
issue maint $'## Scope\n\n- nothing\n\n## Out of scope\n\n- `CLAUDE.md`'; closed "a path named only under Out of scope" CLAUDE.md
issue maint $'## Goal\n\n`CLAUDE.md`';                   closed "an issue without a Scope" CLAUDE.md
issue maint $'## Scope\n\n### A. First\n\n- `CLAUDE.md`'; opens "a heading of a lower level does not end the Scope" CLAUDE.md
issue maint $'```\n## Scope\n`CLAUDE.md`\n```\n\n## Goal\n\n`CLAUDE.md`'; closed "a heading inside a code block is no heading" CLAUDE.md
issue maint $'## Scope\n\n> `CLAUDE.md`\n\n```\n`SECURITY.md`\n```\n<!-- `AGENTS.md` -->'
closed "a quoted line opens nothing" CLAUDE.md
closed "  nor a code block" SECURITY.md
closed "  nor a hidden comment" AGENTS.md
said "Approval extended: \`CLAUDE.md\`";                  opens  "\"Approval ...\"" CLAUDE.md
said "Maintainer approval (ADR-ORG-009 §4): \`CLAUDE.md\`"; opens "\"Maintainer approval ...\"" CLAUDE.md
said $'Approved (ADR-ORG-009 §4). These paths:\n- `docs/domain/a.md`: one line\n- `CLAUDE.md`'; opens "a list below the first line" CLAUDE.md
for who in other 'bot[bot]' 'maint[bot]'; do issue 'bot[bot]' x; comment "$who" "$A \`CLAUDE.md\`"; closed "an approval by $who" CLAUDE.md; done
said "The run asks for \`CLAUDE.md\`.";                   closed "a comment that is no approval" CLAUDE.md
said $'> Approved (ADR-ORG-009 §4): `CLAUDE.md`\n\nNot yet: `CLAUDE.md` waits.'; closed "a comment that quotes an approval without being one" CLAUDE.md
said $'About this:\nApproved: `CLAUDE.md`';               closed "an approval after the first line" CLAUDE.md
said "$A CLAUDE.md";                                     closed "a path without backticks" CLAUDE.md

# 7b. The forecast lines of a Scope
issue maint $'## Scope\n\n- Work\n- Code areas (forecast): `CLAUDE.md`, `infra/**`\n- Shared resources (forecast): `SECURITY.md`\n- `AGENTS.md`'
closed "a forecast line of the maintainer's own issue: the areas" CLAUDE.md
closed "  a directory of it" infra/a.tf
closed "  the resources" SECURITY.md
opens  "  the line after them still counts" AGENTS.md
issue maint $'## Scope\n\n- Code areas (forecast): `src/a.cs`,\n  `CLAUDE.md`,\n`infra/**`\n\n  - `SECURITY.md`\n- `AGENTS.md`'
closed "a forecast over several lines" CLAUDE.md
closed "  a line of it that is not indented" infra/a.tf
closed "  a list below it" SECURITY.md
opens  "  the next item counts" AGENTS.md
issue maint $'## Scope\n\n- **Code areas (forecast):** `CLAUDE.md`'; closed "a forecast in bold" CLAUDE.md

# 7c. The forms that a named path takes
said "$A \`infra/\` and \`docs/domain/**\`"
opens  "a directory" infra/a/b.tf
opens  "a directory with **" docs/domain/a/b.md
said "$A \`infra\` and \`docs/domain/*\`"
closed "a directory without its slash" infra/a.tf
closed "a glob is no form" docs/domain/a.md
D=.claude-context/context/decisions
said "$A \`$D/ADR-7-<slug>.md\`, \`docs/business-processes/<process>/contract.md\` and \`infra/<area>/\`"
opens  "a placeholder" $D/ADR-7-a-choice.md
opens  "a placeholder for a whole name" "$C"
opens  "a placeholder in a directory" infra/api/x/y.tf
closed "  it crosses no /" $D/ADR-7-a/b.md
closed "  it stands for something" $D/ADR-7-.md
closed "  the rest is exact" $D/ADR-8-a.md
said "$A \`contract.md\`, \`CLAUDE.md\` and \`/SECURITY.md\`"
closed "a file name without its directory" "$C"
opens  "  it opens the file at the root" CLAUDE.md
closed "  and no other of that name" apps/api/CLAUDE.md
closed "a path that begins with /" SECURITY.md
said "$A \`**\`, \`/\`, \`/**\`, \`<path>\`, \`<dir>/**\`, \`<dir>/<file>\`, \`*\`, \`.\`, \`./\`, \`../\`"
closed "what names nothing opens nothing: at the root" CLAUDE.md
closed "  in a directory" infra/a.tf
closed "  under .claude" .claude/x
said "$A \`.*\`, \`docs/domain/a.c\`, \`docs/domain/(a|b)+.md\`, \`docs/domain/[ab].md\`"
closed "an approval is no pattern: .*" CLAUDE.md
closed "  a dot" docs/domain/abc
closed "  a group" docs/domain/a.md
opens  "  such a name, literally" 'docs/domain/[ab].md'

# 7d. Edited by another
issue 'bot[bot]' x; comment maint "$A \`CLAUDE.md\`" 'bot[bot]'; closed "an approval last edited by the agent" CLAUDE.md
ok     "  it says so" 'grep -qF "last edited by bot[bot]" "$W/7.out"'
issue 'bot[bot]' x; comment maint "$A \`CLAUDE.md\`" maint; opens "one last edited by the maintainer" CLAUDE.md
issue maint $'## Scope\n`CLAUDE.md`' 'bot[bot]';          closed "an issue of the maintainer last edited by the agent" CLAUDE.md
issue maint $'## Scope\n`CLAUDE.md`' other;              closed "  by another login" CLAUDE.md
said "$A \`CLAUDE.md\`"; change '.[0].data.repository.issue.comments.nodes[0].lastEditedAt = "2026-12-24T00:00:00Z"'
closed "an edit whose author is not known" CLAUDE.md

# 7e. Several approvals, pages, Windows line ends
said "$A \`CLAUDE.md\`"; comment maint "Approval extended: \`infra/\`"
approved CLAUDE.md infra/a.tf src/a.cs infra/b.tf; expect "several approvals together" 0 $?
ok "  each protected path with its approval, in order, and no other path" '[ "$(grep "^open: " "$W/7.out")" = "$(printf "open: %s $U#c%s\n" CLAUDE.md 1 infra/a.tf 2 infra/b.tf 2)" ] && ! grep -q src/ "$W/7.out"'
ok "  the words for the pull request name both" 'grep -qxF "how: approved in the maintainer'"'"'s comments $U#c1 and $U#c2" "$W/7.out"'
approved CLAUDE.md; ok "  and one alone" 'grep -qxF "how: approved in the maintainer'"'"'s comment $U#c1" "$W/7.out"'
issue maint $'## Scope\n`CLAUDE.md`'; comment maint "$A \`infra/\`"; approved CLAUDE.md infra/a.tf
ok "  the Scope and a comment" 'grep -qxF "how: created by the maintainer, and approved in the maintainer'"'"'s comment $U#c1" "$W/7.out"'
issue 'bot[bot]' x; comment other hello; page; comment maint "$A \`CLAUDE.md\`"; opens "an approval on the second page of comments" CLAUDE.md
issue maint $'## Goal\r\n\r\nx\r\n\r\n## Scope\r\n\r\n- Code areas (forecast): `SECURITY.md`\r\n- `CLAUDE.md`\r\n\r\n## Out of scope\r\n\r\n`AGENTS.md`\r\n'
opens  "Windows line ends: the Scope" CLAUDE.md
closed "  its end" AGENTS.md
closed "  its forecast" SECURITY.md
said $'Approved.\r\n\r\n- `CLAUDE.md`\r\n';               opens "  a comment" CLAUDE.md
printf 'CLAUDE.md\r\n' > "$W/files"; bash "$S" approved 7 --file "$W/files" >/dev/null 2>&1; expect "  the list of files" 0 $?

# 7f. The refusal: the paths that are not open, and the comment to post, which opens them once posted
said "$A \`CLAUDE.md\`"; approved CLAUDE.md infra/a.tf src/a.cs "$C"; expect "some are open, some are not" 13 $?
ok "  only those that are not are named" '[ "$(named)" = "$(printf "%s\n" infra/a.tf "$C")" ] && ! grep -qF "CLAUDE.md" "$W/7.out"'
sed -n '/^Approved/,$p' "$W/7.out" > "$W/ready"
ok "  the comment: a first line, then one item a path" '[ "$(cat "$W/ready")" = "$(printf "%s\n" "Approved (ADR-ORG-009 §4). This issue may change these protected paths:" "- \`infra/a.tf\`" "- \`$C\`")" ]'
comment maint "$(cat "$W/ready")"; approved CLAUDE.md infra/a.tf "$C"; expect "  posted as it is, it opens them" 0 $?

# 7g. Nothing protected, and what cannot be read
: > "$GH_LOG"; approved src/a.cs README.md; expect "no protected path" 0 $?
ok "  nothing is printed, and GitHub is not asked" '[ ! -s "$W/7.out" ] && [ ! -s "$GH_LOG" ]'
unread() { local rc=0; approved CLAUDE.md || rc=$?; expect "$1" 2 "$rc"; ok "  nothing is said of the path" '[ ! -s "$W/7.out" ] && [ -s "$GH_LOG" ]'; : > "$GH_LOG"; }
OPEN=$'## Scope\n`CLAUDE.md`'
issue maint "$OPEN"; touch "$PAGES.fails"; unread "a read that fails, whatever it printed"
issue maint "$OPEN"; page; change '.[:1]'; unread "a page that is missing"
echo '[{"data":{"repository":{"issue":null}}}]' > "$PAGES"; unread "no such issue"
echo 'not json' > "$PAGES"; unread "an answer that is not JSON"
echo '[]' > "$PAGES"; unread "an empty answer"
issue maint "$OPEN"; change 'del(.[0].data.repository.issue.editor)'; unread "an answer that does not say who edited"
issue maint "$OPEN"
for bad in ./CLAUDE.md /CLAUDE.md infra/../CLAUDE.md infra/ '- CLAUDE.md' ' CLAUDE.md' '`CLAUDE.md`' 'infra/**' 'infra//a.tf' 'CLAUDE.md (new)'; do
  approved "$bad"; expect "a list with \"$bad\", which is not a plain path" 2 $?
  ok "  it names it" 'grep -qF -- "$bad" "$W/7.err"'
done
: > "$W/files"; bash "$S" approved 7 --file "$W/files" >/dev/null 2>"$W/7.err"; expect "an empty list" 2 $?
ok "  it says so" 'grep -qF "names no file" "$W/7.err"'
usage() { # <name> <words of the message> <arguments>...
  local n="$1" m="$2" rc=0; shift 2; bash "$S" "$@" >/dev/null 2>"$W/7.err" || rc=$?; expect "$n" 2 "$rc"; ok "  it says so" 'grep -qF -- "'"$m"'" "$W/7.err"'; }
printf 'CLAUDE.md\n' > "$W/files"
usage "no such list" "no such file" approved 7 --file "$W/absent"
usage "an issue that is no number" "must be a number" approved x --file "$W/files"
usage "an unknown source of paths" "--work-tree" approved 7 --other x
usage "no source of paths" "--work-tree" approved 7
jq 'del(.logins)' "$W/profile7.json" > "$W/p"; AGENT_PROFILE="$W/p" usage "a profile without logins" "logins.maintainer" approved 7 --file "$W/files"
jq '.logins.agent = "maint"' "$W/profile7.json" > "$W/p"; AGENT_PROFILE="$W/p" usage "a profile whose agent is its maintainer" "same login" approved 7 --file "$W/files"

# 7h. The paths of a branch and of the work tree
issue maint "$OPEN"
(cd "$G" && bash "$S" approved 7 --base main) > "$W/7.out"; expect "from a base" 13 $?
ok "  renamed-out, deleted and added paths" '[ "$(named | sort)" = "$(printf "%s\n" .claude/hooks/old.sh SECURITY.md docs/domain/new.md | sort)" ]'
(cd "$G" && usage "  an unknown base" "unknown base" approved 7 --base no-such-base | grep -c PASS | grep -qx 2); expect "  an unknown base" 0 $?
T="$W/tree"; git init -q -b main "$T"
gitt() { git -C "$T" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
mkdir -p "$T/docs/domain" "$T/infra" "$T/src"
for f in docs/domain/a.md infra/a.tf infra/staged.tf SECURITY.md src/a.cs; do echo a > "$T/$f"; done
echo 'infra/ignored' > "$T/.gitignore"; gitt add -A; gitt commit -qm base; gitt switch -qc work
tree() { (cd "$T/src" && bash "$S" approved 7 --work-tree) > "$W/7.out" 2> "$W/7.err"; }
tree; expect "from the work tree: nothing changed" 0 $?
echo b > "$T/infra/a.tf"; gitt commit -qam work                                   # committed on the branch
echo b > "$T/docs/domain/a.md"; echo b > "$T/docs/domain/été.md"; echo b > "$T/src/a.cs"; echo x > "$T/infra/ignored"; rm "$T/SECURITY.md"
echo b > "$T/infra/staged.tf"; gitt add infra/staged.tf; echo a > "$T/infra/staged.tf"   # in the index alone
mkdir "$T/.claude"; echo n > "$T/.claude/new"
tree; expect "from the work tree, in a directory of it" 13 $?
ok "  committed, changed, staged, deleted and new files, whatever their names; none that git ignores" '[ "$(named | LC_ALL=C sort)" = "$(printf "%s\n" .claude/new SECURITY.md docs/domain/a.md docs/domain/été.md infra/a.tf infra/staged.tf | LC_ALL=C sort)" ]'
mainsha="$(gitt rev-parse main)"; later="$(gitt commit-tree -p main -m later "$(GIT_INDEX_FILE="$W/ix" gitt read-tree --empty; blob="$(echo m | gitt hash-object -w --stdin)"; GIT_INDEX_FILE="$W/ix" gitt read-tree main; GIT_INDEX_FILE="$W/ix" gitt update-index --add --cacheinfo "100644,$blob,AGENTS.md"; GIT_INDEX_FILE="$W/ix" gitt write-tree)")"
gitt update-ref refs/heads/main "$later"; tree; expect "  main went on" 13 $?
ok "  what main did since is not the branch's" '! grep -q AGENTS.md "$W/7.out"'
gitt update-ref refs/heads/main "$mainsha"
printf 'x\n' > "$T/docs/domain/"$'two\nlines.md'; tree; expect "  a name of two lines" 2 $?
ok "  it says so" 'grep -qF "line break" "$W/7.err"'
gitt branch -qm main other; tree; expect "  no main to compare with" 2 $?
ok "  it says so" 'grep -qF "no main" "$W/7.err"'

# The class of each path (issue #47): the highest whose pattern matches it, in protected_paths then in risk_classes
jq '.risk_classes = [{class: 4, patterns: ["db/**"]}, {class: 1, patterns: ["docs/**", "README.md"]}]' "$W/profile.json" > "$W/classes.json"
classes() { printf '%s\n' "$@" | AGENT_PROFILE="${P:-$W/classes.json}" bash "$S" classes 2>/dev/null; }
ok "classes: a protected path, a class of the table, and any other path is code" \
  '[ "$(classes infra/x.tf db/1.sql README.md src/a.ts)" = "$(printf "9 infra/x.tf\n4 db/1.sql\n1 README.md\n3 src/a.ts")" ]'
ok "classes: the highest of two that match" '[ "$(classes docs/domain/person.md)" = "7 docs/domain/person.md" ]'
ok "classes: without risk_classes, a path that is not protected has no known class" \
  '[ "$(P="$W/profile.json" classes CLAUDE.md src/a.ts)" = "$(printf "6 CLAUDE.md\n? src/a.ts")" ]'

echo "passed: $pass, failed: $fail"
[ "$fail" -eq 0 ]
