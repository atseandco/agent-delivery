# Where the tokens of a session went (issue #46), from the lines of its transcript as run-tokens.sh cut them. The steps are those of
# hooks/run-watch.jq, by the same rules: what the status line shows and what is measured here cannot tell two stories.
include "run-watch";

# ---- names ----------------------------------------------------------------------------------------------------------
# A program is named only when it is known, or is a script; its first word, only when it is one of that program's subcommands listed here, or of that script's of the plugin. A
# word that is not is an argument, whatever it looks like, and nothing says it
def KNOWN: ["awk", "cat", "cd", "cp", "curl", "docker", "dotnet", "echo", "find", "gh", "git", "grep", "head", "jq", "ls", "make", "mkdir", "node", "npm", "npx", "openssl", "pnpm", "python3", "rg", "rm", "sed",
  "sleep", "tail", "terraform", "wc", "xargs"];
def SUBCOMMANDS: {
  docker: "build compose cp exec images inspect logs network ps pull push rm run start stop volume",
  dotnet: "add build clean ef format list new nuget pack publish remove restore run sln test tool watch",
  gh: "api issue label pr project release repo run search workflow",
  git: "add apply blame branch cat-file check-ignore checkout cherry-pick clean clone commit config describe diff fetch for-each-ref grep init log ls-files ls-remote ls-tree merge merge-base mv pull push rebase reflog remote reset restore rev-list rev-parse rm show stash status submodule switch symbolic-ref tag worktree",
  pnpm: "add audit build dlx exec format install lint list remove run test typecheck update why",
  "board.sh": "item render",
  "bp.sh": "accept blocked brief calls codex contract decisions design issues mode next numbers open post prepare push ran review revised settle split",
  "design.sh": "accept brief codex dir facts post prepare record resume",
  "issue-areas.sh": "check conflicts",
  "profile.sh": "check files get patterns regex verify",
  "protected-paths.sh": "approved listed",
  "review.sh": "ask check codex compare decide guard ids idsfile mark noids obligations pending repeat scan second settle targeted validate version",
  "run-plan.sh": "latest post",
  "run-report.sh": "fetch report",
  "security-pass.sh": "accept prepare",
  "verified-diff.sh": "check record",
  "withheld.sh": "add any check commits list visibility"} | map_values(split(" "));
def command_name:
  ([ .[] | select(test(READS) | not) ] + [ .[] | select(test("^(cd|echo|printf|set|export|true|for|case)\\b") | not) ] + . | first // "") | [ splits("\\s+") ]
  | (.[0] // "" | split("/") | last // "") as $p | (.[1] // "" | if IN((SUBCOMMANDS[$p] // [])[]) then " " + . else "" end) as $w
  | if $p | test("^[A-Za-z0-9][A-Za-z0-9_-]{0,40}(\\.test)?\\.sh$") then $p + $w
    elif $p | IN(KNOWN[]) then $p + $w
    else "other" end;
def tool_name: if .name == "Bash" then "Bash " + (.input.command // "" | segments | command_name) else .name | if test("^[A-Za-z0-9_-]{1,120}$") then . else "other" end end;

# ---- tokens ---------------------------------------------------------------------------------------------------------
def ZERO: {requests: 0, input: 0, cache_read: 0, cache_write: 0, cache_write_1h: 0, output: 0};
def spent($u): {requests: 1, input: ($u.input_tokens // 0), cache_read: ($u.cache_read_input_tokens // 0), cache_write: ($u.cache_creation_input_tokens // 0),
  cache_write_1h: ($u.cache_creation.ephemeral_1h_input_tokens // 0), output: ($u.output_tokens // 0)};
def plus($b): with_entries(.value += $b[.key]);
def total: reduce .[] as $s (ZERO; plus($s));

# The requests of one transcript: a request has a line for each of its blocks, and the last one has its final count
def requests: reduce (.[] | select(.kind == "assistant" and .model != "<synthetic>")) as $l ({ids: [], by: {}};
    (if .by[$l.id] then . else .ids += [$l.id] end) | .by[$l.id] = {id: $l.id, at: (.by[$l.id].at // $l.at), model: $l.model, usage: $l.usage, calls: ((.by[$l.id].calls // []) + $l.calls)})
  | . as $r | [ $r.ids[] | $r.by[.] ];

# ---- the steps ------------------------------------------------------------------------------------------------------
# A request counts for the last step that its own calls show. run-watch.sh sees the work tree at the step "branch" to know that a command changed it;
# here, the first command that does more than read, and shows no step, begins the change
def walk($answers):
  reduce .[] as $e ({now: 0, steps: [{step: 0, name: "session", cycle: null}], out: []};
    if $e.kind == "run" then begin(at(1; "read"; null); $e.at)
    else
      reduce $e.calls[] as $c (.; ($answers[$c.id].head // "") as $out
        | if .now == 0 or ($out | denied) then .      # no step before /fix-issue
          else .now as $now
            | (if $c.name == "Bash" then $c.input.command // "" | segments else [] end) as $segs
            | (if $c.name == "Bash" then [ $segs | shown($now; $out) ] elif $c.name == "Skill" and ($c.input.skill // "" | test("(^|:)code-review$")) then [at(7; "review"; null)] else [] end) as $seen
            | reduce $seen[] as $s (.; begin($s; $e.at))
            | if .now == 3 and $seen == [] and (($c.name | IN("Edit", "Write", "NotebookEdit")) and ($c.input.file_path // $c.input.notebook_path // "" | startswith(($e.cwd // "/") + "/"))
                or ($c.name == "Bash" and ($segs | reads | not))) then begin(at(4; "change"; null); $e.at) else . end end)
      | .out += [$e + {place: (.steps[-1] | {step, name, cycle})}] end) | .out;

def by_place: to_entries | map(.value + {nth: .key}) | group_by(.place) | map({nth: .[0].nth, row: (.[0].place + (map(spent(.usage)) | total))}) | sort_by(.nth) | map(.row);

# . : {main: [lines], subagents: [{agent, lines}], from, to, unreadable}
def report:
  . as $in | (($in.main | requests)) as $all
  | (reduce ($in.main[] | select(.kind == "user") | .results[]) as $r ({}; .[$r.id] = $r)) as $answers
  | (reduce ($all[] | .calls[]) as $c ({}; .[$c.id] = $c)) as $calls
  | (INDEX($in.main[] | select(.kind == "assistant"); .id) | map_values(.cwd)) as $cwd
  | ([ ($in.main[] | select(.kind == "user" and .run) | {kind: "run", at}), ($all[] | . + {kind: "request", cwd: $cwd[.id]}) ] | sort_by(.at) | walk($answers)) as $placed
  | def inside: .at >= ($in.from // 0) and .at < (($in.to // infinite) + 1);
    [ $placed[] | select(inside) ] as $mine
  | if $mine == [] then null else
    ([ $in.main[] | select(.kind == "compaction") | .at ]) as $cuts
  | def place($t): ([ $placed[] | select(.at <= $t) ] | last // $placed[0]).place;
    # How many later requests of the window carried what entered at $t: until the next compaction
    def carried($t): ([ $cuts[] | select(. > $t) ] | min // infinite) as $end | [ $mine[] | select(.at > $t and .at <= $end) ] | length;
    def context: .usage | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0);
    ([ $in.main[] | select(.kind == "user" and inside) | . as $l
       | (.results[] | {tool: (if $calls[.id] then $calls[.id] | tool_name else "other" end), bytes}),
         (.texts[] | {tool: (if $l.summary then "compaction summary" elif .skill then "skill text" elif $l.meta then "added text" else "prompt" end), bytes})
       | . + (place($l.at) | {step, name, cycle}) + {carried: carried($l.at)} ]) as $results
  | {session: $in.session,
     models: ([ $mine[].model ] | unique),
     steps: ($mine | by_place),
     subagents: ([ $in.subagents[] | .agent as $agent | (.lines | requests | map(select(inside))) | select(length > 0)
       | {agent: $agent, model: .[0].model} + place(.[0].at) + {at: .[0].at} + (map(spent(.usage)) | total) ] | sort_by(.at) | map(del(.at))),
     context_first: ([ $mine[] | select(.place.step > 0) ] + $mine | first | context), context_peak: ($mine | map(context) | max),
     compactions: ([ $in.main[] | select(.kind == "compaction" and inside) ] | length),
     tools: ($results | group_by(.tool) | map({tool: .[0].tool, calls: length, bytes: (map(.bytes) | add), largest: (map(.bytes) | max)}) | sort_by(-.bytes)),
     largest: ($results | sort_by(-.bytes) | .[:$in.top]),
     unreadable_lines: $in.unreadable}
  end;

# ---- the same, for a person -----------------------------------------------------------------------------------------
def pad($n): tostring | (" " * ([$n - length, 0] | max) // "") + .;
def left($n): tostring | . + (" " * ([$n - length, 0] | max) // "");
def where: "\(.step | pad(2)) \(.name)\(if .cycle then " c\(.cycle)" else "" end)";
def numbers: "\(.requests | pad(8)) \(.input | pad(9)) \(.cache_read | pad(11)) \(.cache_write | pad(11)) \(.cache_write_1h | pad(11)) \(.output | pad(8))";
def HEAD: "requests     input  cache read cache write   of it 1h   output";
def page:
  "session \(.session), \(.models | join(", ")): context \(.context_first) tokens at first, \(.context_peak) at most, \(.compactions) compactions"
    + (if .unreadable_lines > 0 then ", \(.unreadable_lines) lines left out, not JSON" else "" end),
  "", "\("step" | left(24))\(HEAD)", (.steps[] | "\(where | left(24))\(numbers)"), "\("total" | left(24))\(.steps | total | numbers)",
  "", "\("subagent" | left(48))\(HEAD)", (.subagents[] | "\("\(.agent) (\(.model)), \(where | ltrimstr(" "))" | left(48))\(numbers)"), "\("total" | left(48))\(.subagents | total | numbers)",
  "", "what entered the context      calls     bytes   largest", (.tools[] | "\(.tool | left(28))\(.calls | pad(7)) \(.bytes | pad(9)) \(.largest | pad(9))"),
  "", "the largest, and how many requests carried each before a compaction", (.largest[] | "\(.bytes | pad(9)) bytes \(.carried | pad(5)) requests  \(where | left(20)) \(.tool)");
