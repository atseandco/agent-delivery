#!/usr/bin/env bash
#
# The repository profile of the agent tooling (issue #460, ADR-ORG-016,
# https://github.com/michaelatsey/saas-btp/blob/46e4ce7cb33a928ea352d2df719941264d3aa1f8/.claude-context/context/decisions/ai-os/ADR-ORG-016-one-agent-tooling-and-a-profile-per-repository.md):
# what /fix-issue, the agreement review and their hooks need to know about the repository they run in, kept in that
# repository, so that the tooling itself names no repository.
#
#   profile.sh check            checks the profile; /fix-issue runs it before step 1
#   profile.sh files            checks that every file the skill reads exists in the work tree:
#                               .github/pull_request_template.md, AGENTS.md, CLAUDE.md, the
#                               decisions index, the issues convention and each verification
#                               instructions file; names each missing one (issue #9), and each
#                               heading the skill relies on that the template lacks (issue #17):
#                               "## Verification", "## Review", "## Closing"
#   profile.sh get <key>        prints a value (a dotted path): a string raw, anything else JSON
#   profile.sh patterns         prints the protected-path table, "<class> <glob>" per line
#   profile.sh verify [<ref>]   reads changed paths on stdin, or with <ref> takes those of
#                               `git diff --name-only <ref>`; prints each verification rule
#                               they trigger, one JSON object per line, in the profile's order
#   profile.sh regex <glob>...  prints the anchored ERE of each glob, one per line, as the other commands match it
#
# The profile is AGENT_PROFILE, or else .claude/agent-profile.json at the root of the git work
# tree. Its format is "agent-profile/1"; every key but business_process, sensitive_areas, critical_areas, shared_resources, review_topics, board, risk_classes, deployments, launch_limits and technologies is required, no
# other is accepted, and "$comment" is allowed at its top level and in each table entry:
#   repository          "<owner>/<name>"
#   logins              { agent, maintainer }: the GitHub logins whose comments the tooling trusts
#   decisions_index     path of the decisions index the plan and the reviews check
#   issues              { convention: path, classification: "labels" | "native-types",
#                         labels: [label or "<prefix>:*" pattern the agents may set] }
#   protected_paths     [ { class: 1..9 (ADR-ORG-009), patterns: [glob] } ], at least one pattern
#   verification        [ { paths: [glob], instructions: path } | { paths: [glob], commands: [cmd] } ]
#   run_bounds          { attempts_per_issue, main_moved_free_stops_per_issue, minutes_per_run,
#                         minutes_per_codex_review }: integers, 0 or more
#   business_process    optional, read by skills/design-bp only (issue #12): { directory: path of the
#                         Business Processes, domain: path of the domain files, situations: [each
#                         one always examined], forbidden_terms: [each term the business documents
#                         may not contain, whatever its case] }, at least one situation
#   sensitive_areas     optional, read by security-pass.sh (issue #13): [ { paths: [glob], stake: what is at
#                         stake there, in a few words } ], at least one. Without it there is no security pass
#   critical_areas      optional, read by codex-level.sh (issue #41): the same form as sensitive_areas, for the areas whose diffs
#                         the second reviewer reads at its strongest level. Without it, the sensitive areas are read as critical.
#                         It says where the risk is, never which model: the models are the plugin's (codex-levels.json)
#   shared_resources    optional, read by issue-areas.sh (issue #19): [ { name: in lower case, with hyphens, what: what two
#                         issues cannot take or change at the same time, in a few words, paths: [glob], when it has some } ],
#                         at least one, each name once
#   review_topics       optional, read by diff-focus.sh (issue #14): { <topic>: [glob] }, at least one, among "quality-rules" (the
#                         files that hold quality rules), "silent-failures", "tests", "database" and "accessibility". A changed
#                         path picks each topic that names it. Without it no topic is picked, and no file is one of rules
#   board               optional, read by skills/board/board.sh: { feature, priorities: [mark], by_hand, headings: [heading] },
#                         at least one of them; a mark is a label, an issue type or a value of a single-select field
#   risk_classes        optional, read by protected-paths.sh classes (issue #47): the form of protected_paths, for the paths that
#                         are not protected; with it, a path that no pattern of either names is code, class 3. Without it, the class
#                         of a path that is not protected is not known
#   deployments         optional, read by skills/board/after-merge.sh (issue #47): [environment], at least one: the GitHub
#                         environments whose deployments of a merge its proof reports
#   launch_limits       optional, read by identity/claude-agent.sh next (atseandco/agent-delivery#48): { in_progress: how many issues may be
#                         under way at once, 1 or more, exclusive: [name of shared_resources that one issue at a time may take] },
#                         at least one of them. Without it, nothing limits a launch
#   technologies        optional, read by technology.sh (atseandco/agent-delivery#82): [ { name: of a guide of the plugin, technologies/<name>.md,
#                         root: directory of the application whose dependencies are read, "." for the work tree's own, paths: [glob], the files of that
#                         technology, measure: the one command that shows its result, on one line, run by technology.sh measure } ], at least one, each
#                         name once at a root. Without it, a run is given no such guide
# Paths are relative to the work tree's root, never absolute and never through "..". In a glob,
# "**" alone is any path, "**/" any number of directories, a trailing "/**" anything below the
# directory, "*" anything within one path segment.
#
# Exit: 0 done; 2 usage; 3 no profile, an invalid one (each problem named, key first), or an
# unknown key.

set -uo pipefail

die() { local code="$1"; shift; echo "profile: $*" >&2; exit "$code"; }
command -v jq > /dev/null || die 2 "jq is required"

profile_path() {
  if [ -n "${AGENT_PROFILE:-}" ]; then printf '%s' "$AGENT_PROFILE"; return; fi
  local top; top="$(git rev-parse --show-toplevel 2> /dev/null)" || die 3 "not inside a git work tree, and AGENT_PROFILE is not set"
  printf '%s/.claude/agent-profile.json' "$top"
}

# Every problem of the profile, "<key>: <problem>" per line; nothing when it is valid.
problems() {
  jq -r '
    def str: type == "string" and length > 0;
    def rel: str and (startswith("/") | not) and ((split("/") | index("..")) == null);
    def nat: type == "number" and . >= 0 and . == floor;
    def strs: type == "array" and all(.[]; str);
    def only($k; $at): (keys - $k - ["$comment"])[] | "\($at)\(.): unknown key";
    def need($k; $at): ($k - keys)[] | "\($at)\(.): missing";
    def classes($k): to_entries[] | .key as $i | .value | "\($k)[\($i)]." as $at
      | if type != "object" then "\($k)[\($i)]: not an object" else
          only(["class","patterns"]; $at), need(["class","patterns"]; $at),
          (if has("class") and (.class | nat and . >= 1 and . <= 9 | not) then "\($at)class: not an integer from 1 to 9" else empty end),
          (if has("patterns") and (.patterns | strs and length > 0 | not) then "\($at)patterns: not a non-empty list of globs" else empty end)
        end;
    if type != "object" then "(root): not an object" else
    ["schema","repository","logins","decisions_index","issues","protected_paths","verification","run_bounds"] as $top
    | only($top + ["business_process", "sensitive_areas", "critical_areas", "shared_resources", "review_topics", "board", "risk_classes", "deployments", "launch_limits", "technologies"]; ""), need($top; ""),
      (if has("schema") and .schema != "agent-profile/1" then "schema: \(.schema | tojson), expected \"agent-profile/1\"" else empty end),
      (if has("repository") and (.repository | type == "string" and test("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$") | not) then "repository: not \"<owner>/<name>\"" else empty end),
      (.logins // null | if . == null then empty elif type != "object" then "logins: not an object" else
         only(["agent","maintainer"]; "logins."), need(["agent","maintainer"]; "logins."),
         (to_entries[] | select(.key != "$comment" and (.value | str | not)) | "logins.\(.key): not a non-empty string")
       end),
      (if has("decisions_index") and (.decisions_index | rel | not) then "decisions_index: not a relative path inside the work tree" else empty end),
      (.issues // null | if . == null then empty elif type != "object" then "issues: not an object" else
         only(["convention","classification","labels"]; "issues."), need(["convention","classification","labels"]; "issues."),
         (if has("convention") and (.convention | rel | not) then "issues.convention: not a relative path inside the work tree" else empty end),
         (if has("classification") and (.classification | IN("labels","native-types") | not) then "issues.classification: \(.classification | tojson), expected \"labels\" or \"native-types\"" else empty end),
         (if has("labels") and (.labels | type == "array" and all(.[]; type == "string" and length > 0) | not) then "issues.labels: not a list of labels" else empty end)
       end),
      (if has("risk_classes") | not then empty else .risk_classes | if type != "array" or length == 0 then "risk_classes: not a non-empty list" else
         classes("risk_classes") end end),
      (if has("deployments") and (.deployments | strs and length > 0 | not) then "deployments: not a non-empty list of environments" else empty end),
      (.protected_paths // null | if . == null then empty elif type != "array" then "protected_paths: not a list" else
         (if ([.[] | .patterns? // [] | .[]] | length) == 0 then "protected_paths: no pattern" else empty end),
         classes("protected_paths")
       end),
      (.verification // null | if . == null then empty elif type != "array" or length == 0 then "verification: not a non-empty list" else
         (to_entries[] | .key as $i | .value | "verification[\($i)]" as $at
          | if type != "object" then "\($at): not an object" else
              only(["paths","instructions","commands"]; "\($at)."), need(["paths"]; "\($at)."),
              (if has("paths") and (.paths | strs and length > 0 | not) then "\($at).paths: not a non-empty list of globs" else empty end),
              (if (has("instructions") and has("commands")) or ((has("instructions") or has("commands")) | not)
                 then "\($at): exactly one of instructions or commands" else empty end),
              (if has("instructions") and (.instructions | rel | not) then "\($at).instructions: not a relative path inside the work tree" else empty end),
              (if has("commands") and (.commands | strs and length > 0 | not) then "\($at).commands: not a non-empty list of commands" else empty end)
            end)
       end),
      (.run_bounds // null | if . == null then empty elif type != "object" then "run_bounds: not an object" else
         ["attempts_per_issue","main_moved_free_stops_per_issue","minutes_per_run","minutes_per_codex_review"] as $b
         | only($b; "run_bounds."), need($b; "run_bounds."),
           (to_entries[] | select(.key != "$comment" and (.value | nat | not)) | "run_bounds.\(.key): not an integer, 0 or more")
       end),
      (if has("business_process") | not then empty else .business_process | if type != "object" then "business_process: not an object" else
         ["directory","domain","situations","forbidden_terms"] as $b
         | only($b; "business_process."), need($b; "business_process."),
           (("directory","domain") as $k | select(has($k) and (.[$k] | rel | not)) | "business_process.\($k): not a relative path inside the work tree"),
           (if has("situations") and (.situations | strs and length > 0 | not) then "business_process.situations: not a non-empty list of situations" else empty end),
           (if has("forbidden_terms") and (.forbidden_terms | strs | not) then "business_process.forbidden_terms: not a list of terms" else empty end)
         end end),
      (("sensitive_areas", "critical_areas") as $k | if has($k) | not then empty else .[$k] | if type != "array" or length == 0 then "\($k): not a non-empty list" else
         (to_entries[] | .key as $i | .value | "\($k)[\($i)]" as $at
          | if type != "object" then "\($at): not an object" else
              only(["paths","stake"]; "\($at)."), need(["paths","stake"]; "\($at)."),
              (if has("paths") and (.paths | strs and length > 0 | not) then "\($at).paths: not a non-empty list of globs" else empty end),
              (if has("stake") and (.stake | type == "string" and test("[^[:space:]]") | not) then "\($at).stake: does not say what is at stake" else empty end)
            end)
         end end),
      (if has("shared_resources") | not then empty else .shared_resources | if type != "array" or length == 0 then "shared_resources: not a non-empty list" else
         (to_entries[] | .key as $i | .value | "shared_resources[\($i)]" as $at
          | if type != "object" then "\($at): not an object" else
              only(["name","what","paths"]; "\($at)."), need(["name","what"]; "\($at)."),
              (if has("name") and (.name | type == "string" and test("^[a-z0-9]+(-[a-z0-9]+)*$") and . != "none" | not) then "\($at).name: not a name in lower case with hyphens, other than \"none\"" else empty end),
              (if has("what") and (.what | type == "string" and test("[^[:space:]]") | not) then "\($at).what: does not say what is shared" else empty end),
              (if has("paths") and (.paths | strs and length > 0 | not) then "\($at).paths: not a non-empty list of globs" else empty end)
            end),
         ([.[] | objects | .name | strings] | group_by(.)[] | select(length > 1) | "shared_resources: the name \"\(.[0])\" twice")
         end end),
      (if has("review_topics") | not then empty else .review_topics
         | ["quality-rules","silent-failures","tests","database","accessibility"] as $t
         | if type != "object" or (keys - ["$comment"]) == [] then "review_topics: not an object with at least one topic" else
             ((keys - $t - ["$comment"])[] | "review_topics.\(.): unknown topic, expected one of \($t | join(", "))"),
             ($t[] as $k | select(has($k) and (.[$k] | strs and length > 0 | not)) | "review_topics.\($k): not a non-empty list of globs")
           end end),
      (if has("board") | not then empty else .board | if type != "object" or (keys - ["$comment"]) == [] then "board: not an object with at least one key" else
         only(["feature","priorities","by_hand","headings"]; "board."),
         (("feature","by_hand") as $k | select(has($k) and (.[$k] | str | not)) | "board.\($k): not a non-empty string"),
         (("priorities","headings") as $k | select(has($k) and (.[$k] | strs and length > 0 | not)) | "board.\($k): not a non-empty list of strings")
         end end),
      (if has("launch_limits") | not then empty else ([.shared_resources? | arrays | .[] | objects | .name]) as $names | .launch_limits
         | if type != "object" or (keys - ["$comment"]) == [] then "launch_limits: not an object with at least one key" else
         only(["in_progress","exclusive"]; "launch_limits."),
         (if has("in_progress") and (.in_progress | nat and . > 0 | not) then "launch_limits.in_progress: not an integer, 1 or more" else empty end),
         (if has("exclusive") | not then empty elif .exclusive | strs and length > 0 | not then "launch_limits.exclusive: not a non-empty list of names"
          else .exclusive[] | select(IN($names[]) | not) | "launch_limits.exclusive: \(tojson) is not a resource of shared_resources" end)
         end end),
      (if has("technologies") | not then empty else ["nextjs"] as $known | .technologies | if type != "array" or length == 0 then "technologies: not a non-empty list" else
         (to_entries[] | .key as $i | .value | "technologies[\($i)]" as $at
          | if type != "object" then "\($at): not an object" else
              only(["name","root","paths","measure"]; "\($at)."), need(["name","root","paths","measure"]; "\($at)."),
              (if has("name") and (.name | IN($known[]) | not) then "\($at).name: \(.name | tojson), unknown technology, expected one of \($known | join(", "))" else empty end),
              (if has("root") and (.root | rel and (test("[\\n\\r]|^\\./|/$|//") | not) | not) then "\($at).root: not a relative path inside the work tree, without a last slash" else empty end),
              (if has("paths") and (.paths | strs and length > 0 and all(.[]; test("[\\n\\r]|^/|//|/$|(^|/)\\.\\.?(/|$)") | not) | not) then "\($at).paths: not a non-empty list of globs from the root, without a first or a last slash, . or .." else empty end),
              (if has("measure") and (.measure | type == "string" and test("[^[:space:]]") and (test("[\\n\\r]") | not) | not) then "\($at).measure: not one command on one line" else empty end)
            end),
         ([.[] | objects | select((.name | type) == "string" and (.root | type) == "string") | [.name, .root]] | group_by(.)[] | select(length > 1) | "technologies: \(.[0][0]) at \(.[0][1]) twice")
         end end)
    end' "$1"
}

load() { # -> PROFILE, after checking it
  PROFILE="$(profile_path)" || exit $?
  [ -f "$PROFILE" ] || die 3 "no profile at $PROFILE"
  jq -e . "$PROFILE" > /dev/null 2>&1 || die 3 "$PROFILE: not a JSON document"
  local p; p="$(problems "$PROFILE")" || die 3 "$PROFILE: cannot be read"
  if [ -n "$p" ]; then
    printf 'profile: %s\n' "$p" >&2
    die 3 "$PROFILE: invalid ($(grep -c . <<<"$p") problem(s)); fix it in an issue the maintainer approves (ADR-ORG-009)"
  fi
}

to_regex() {
  local g="$1" r
  [ "$g" = "**" ] && { printf '^.*$'; return; }
  r="$(sed -e 's/[.+?()|^$[]/\\&/g' \
           -e 's#\*\*/#\x01#g' -e 's#/\*\*$#\x02#' \
           -e 's#\*#[^/]*#g' \
           -e 's#\x01#(.*/)?#g' -e 's#\x02#/.*#' <<<"$g")"
  printf '^%s$' "$r"
}

case "${1:-}" in
  check)
    [ $# -eq 1 ] || die 2 "usage: profile.sh check"
    load; echo "profile: valid ($PROFILE)" ;;
  files)
    [ $# -eq 1 ] || die 2 "usage: profile.sh files"
    load
    top="$(git rev-parse --show-toplevel 2> /dev/null)" || die 3 "not inside a git work tree, where the files are checked"
    missing=0
    while IFS= read -r f; do
      if [ ! -f "$top/$f" ]; then echo "files: missing $f" >&2; missing=$((missing + 1)); fi
    done < <(jq -r '[".github/pull_request_template.md", "AGENTS.md", "CLAUDE.md", .decisions_index, .issues.convention,
                     (.verification[] | .instructions // empty)] | unique[]' "$PROFILE")
    template=".github/pull_request_template.md"
    if [ -f "$top/$template" ]; then
      for h in "## Verification" "## Review" "## Closing"; do
        grep -qE "^$h[[:space:]]*\$" -- "$top/$template" \
          || { echo "files: missing heading \"$h\" in $template" >&2; missing=$((missing + 1)); }
      done
    fi
    [ "$missing" -eq 0 ] || die 3 "$missing file(s) or heading(s) the skill relies on missing from $top; stop for the maintainer"
    echo "files: present ($top)" ;;
  get)
    [ $# -eq 2 ] || die 2 "usage: profile.sh get <key>"
    load
    jq -er --arg k "$2" 'getpath($k | split(".")) | if . == null then error("unknown") elif type == "string" then . else tojson end' \
      "$PROFILE" 2> /dev/null || die 3 "no key $2 in $PROFILE" ;;
  patterns)
    load; jq -r '.protected_paths[] | .class as $c | .patterns[] | "\($c) \(.)"' "$PROFILE" ;;
  verify)
    [ $# -le 2 ] || die 2 "usage: profile.sh verify [<ref>]"
    load
    if [ $# -eq 2 ]; then
      git rev-parse -q --verify --end-of-options "$2^{commit}" > /dev/null 2>&1 || die 2 "no such commit: $2"
      changed="$(git diff --name-only "$2" --)" || die 2 "cannot list the paths changed since $2"
    else changed="$(cat)"; fi
    n="$(jq '.verification | length' "$PROFILE")"
    for ((i = 0; i < n; i++)); do
      hit=0
      while IFS= read -r g; do
        re="$(to_regex "$g")"
        while IFS= read -r path; do
          [ -n "$path" ] && [[ "$path" =~ $re ]] && { hit=1; break; }
        done <<<"$changed"
        [ "$hit" -eq 1 ] && break
      done < <(jq -r --argjson i "$i" '.verification[$i].paths[]' "$PROFILE")
      if [ "$hit" -eq 1 ]; then jq -c --argjson i "$i" '.verification[$i] | del(."$comment")' "$PROFILE"; fi
    done ;;
  regex)
    [ $# -ge 2 ] || die 2 "usage: profile.sh regex <glob>..."
    shift; for g in "$@"; do to_regex "$g"; echo; done ;;
  *) die 2 "usage: profile.sh check | files | get <key> | patterns | verify [<ref>] | regex <glob>..." ;;
esac
