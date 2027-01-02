# What run-watch.sh sees in the tool calls of a fix-issue run (issue #14), without a model.
#
# The steps of skills/fix-issue/SKILL.md, and the event that shows each one:
#    1 read     /fix-issue was typed (run-record.sh expansion)
#    2 plan     run-plan.sh, design-checks.sh, protected-paths.sh on the plan's files, review.sh on a plan; its cycle, from the name of the review's files
#    3 branch   git switch or git checkout to a branch other than main
#    4 change   the first edit in the work tree once on the branch, or a work tree that a command left dirty
#    5 tests    nothing: writing a test and writing the change are the same event. The line stays at step 4
#    6 verify   profile.sh verify, verified-diff.sh record
#    7 review   protected-paths.sh on the work tree, /code-review, security-pass.sh, review.sh on a diff; its cycle, as above
#    8 commit   git commit
#    9 push     git push, git rebase, protected-paths.sh on the branch, gh pr create
#   10 opened   pr-checks.sh --opened, or its former form, which waited for the checks; --now, which reads them, shows nothing; "stopped" when declare-stop.sh has posted a stop, whatever step it came from
# A script's exit code does not matter, a call that a guard refused shows nothing, and a step that nothing shows is not
# guessed: the last one seen stays.
#
# A loop, in the calls of the session itself:
#   failure         the same command fails, or the same call of another tool, and nothing that could change its result was
#                   done since: no edit, no other command than one that reads, or that was run already since the last edit. A
#                   suite run again after a fix is therefore no loop. A command that waits (sleep, a lock, the CI) is not
#                   counted. "The same" leaves out how its output is cut or kept.
#   refusal         a guard or a bound refuses for the same reason, within one step. Once is a rule learnt, twice may be another
#                   try written as the reason says.
#   back-and-forth  a file goes from one content to another that it already went to from there. Taking a change out and
#                   putting it back once, to see a test fail, makes each move twice at most; other mutations are other moves.
#                   Only the Edit and Write tools are seen, not a file that a command writes.
# The threshold is the number of times that raises the alert: 3 for each. An alert goes away when the run moves on: its
# command passes or something is changed, a call goes through, the file gets a new content, or another step begins.
def LIMITS: {failure: 3, refusal: 3, "back-and-forth": 3};

# A number that stands for a text
def mark: reduce explode[] as $c (7; (. * 31 + $c) % 140737488355213) | tostring;
def keep($n): to_entries | .[-$n:] | from_entries;
def text: if type == "string" then . elif type == "array" then (map(.text? // "") | join("")) else tojson end;

# ---- a Bash command, as far as it needs to be read ------------------------------------------------------------------
# Without the text of its here-documents, nor its quoted texts of several words
def bare:
  gsub("<<-?[ \\t]*['\"]?(?<d>[A-Za-z_]\\w*)['\"]?(?<r>[^\\n]*)\\n(?:[\\s\\S]*?\\n)?[ \\t]*\\k<d>(?=[\\s)]|$)"; .r)
  | gsub("\"(?<q>[^\"]*)\"|'(?<s>[^']*)'"; (.q // .s // "") | if test("\\s") then "Q" else . end);
# Its simple commands, without what precedes a program's name
def segments:
  [ bare | gsub("[0-9]?>&[0-9]"; "") | gsub("&>"; ">") | splits("[;\\n|&(){}]+") | sub("^\\s+"; "")
    | until(test("^([A-Za-z_]\\w*=\\S*|then|do|else|if|while|until|!|time|env|command|builtin|exec|bash|sh|sudo|timeout( -\\S+)* \\S+)\\s+") | not;
        sub("^\\S+\\s+"; ""))
    | select(test("\\S") and (test("^([A-Za-z_]\\w*=\\S*|fi|done|then|do|else|esac)\\s*$") | not)) ];

def READS: "^(\\[|(cd|cat|head|tail|grep|rg|egrep|sed -n|ls|wc|jq|echo|printf|true|test|sort|uniq|cut|tr|awk|nl|diff|cmp|stat|file|pwd|date|which|type|set|export|exit|find(?!.*-(exec|delete))|git( -C \\S+)? (status|diff|log|show|rev-parse|branch$|blame|ls-files|grep|merge-base|describe|cat-file)|gh (issue|pr|run|repo) (view|list|diff|checks|status)|column|basename|dirname|realpath|sha256sum|md5sum|ps|for|case|read|return|(\\S*/)?pr-checks\\.sh --now)\\b)";
def reads: all(.[]; test(READS) and (test(">\\s*(?!/dev/null)\\S") | not));
def waits: any(.[]; test("^(sleep|wait|flock)\\b|docker-lock|^gh pr checks|^gh run (watch|view|list)"));

# What a command runs besides reading and printing, however its output is cut or kept; the whole command when a text that
# was left out may tell it from another one: two scripts given to the same interpreter are two commands
def core($cmd): if ($cmd | test("<<")) or any(.[]; test("\\bQ\\b")) then $cmd else [ .[] | select(test(READS) | not) | gsub("[0-9]?>>?\\s*\\S+"; "") | gsub("\\s+"; " ") | sub(" $"; "") ]
  | if . == [] then $cmd else join(" ; ") end end;
# Its short name for the status line: a program and its first word
def called:
  ([ .[] | select(test(READS) | not) ] + . | first // "command") | [ splits("\\s+") ]
  | (.[0] | split("/") | last) + (.[1] // "" | if test("^[a-z][a-z0-9:-]*$") then " " + . else "" end);
def short: gsub("[^ -~]"; "?") | .[0:24];

# ---- the steps that one command shows, in order ---------------------------------------------------------------------
def cycle_of($what): [ match("\\b" + $what + "-c([0-9])\\b"; "g").captures[0].string | tonumber ] | max;
def at($n; $name; $cycle): {step: $n, name: $name, cycle: $cycle};
def shown($cur; $out):
  .[]
  | if test("^\\S*review\\.sh ") then
      cycle_of("diff") as $d | cycle_of("plan") as $p
      | if $d then at(7; "review"; $d)
        elif test("plan-targeted|review\\.sh (targeted|settle)") then at(2; "plan-targeted"; null)
        elif $p then at(2; "plan"; $p)
        elif test("review\\.sh (noids|obligations) ") and $cur <= 3 then at(2; "plan"; null)
        else empty end
    elif test("^\\S*(run-plan|design-checks)\\.sh ") then select($cur <= 3) | at(2; "plan"; null)
    elif test("^git (switch (-c|-C|--create)|checkout (-b|-B)|switch (?!main\\b|master\\b|-)\\S)") then select($cur <= 3) | at(3; "branch"; null)
    elif test("^\\S*verified-diff\\.sh record ") then at(6; "verify"; null)
    elif test("^\\S*profile\\.sh verify\\b") then select($cur >= 3) | at(6; "verify"; null)
    elif test("^\\S*security-pass\\.sh (prepare|accept) ") then at(7; "review"; null)
    elif test("^git commit\\b") then select($cur >= 3) | at(8; "commit"; null)
    # Each form of the check belongs to one step. After a stop (10), the same session goes on from the check that stopped it
    elif test("^\\S*protected-paths\\.sh approved \\S+ --file ") then select($cur <= 3 or $cur == 10) | at(2; "plan"; null)
    elif test("^\\S*protected-paths\\.sh approved \\S+ --work-tree\\b") then select($cur >= 3) | at(7; "review"; null)
    elif test("^git (push|rebase)\\b|^gh pr create\\b|^\\S*protected-paths\\.sh ") then select($cur >= 3) | at(9; "push"; null)
    elif test("^\\S*pr-checks\\.sh (--opened |[0-9])") then at(10; "opened"; null)
    elif test("^\\S*declare-stop\\.sh ") then select($out | test("(^|\\n)declared: "))
      | at(10; "stopped"; null) + {reason: (capture("declare-stop\\.sh \\S+ (?<r>[a-z-]+)").r // null)}
    else empty end;

# Another step begins, or another cycle of it. A cycle never goes back within its step.
def begin($s; $when):
  .steps[-1] as $c
  | if $c.step == $s.step and ($c.name == $s.name or ($s.step == 2 and $s.name == "plan")) and ($s.cycle == null or ($c.cycle != null and $s.cycle <= $c.cycle)) then .
    else .steps = (.steps + [$s + {began: $when}])[-80:] | .now = $s.step | .fails = {} | .refused = {} | .live = null end;

# ---- the loops ------------------------------------------------------------------------------------------------------
def raise($kind; $n; $what):
  if $n < LIMITS[$kind] then .
  else .live = {kind: $kind, n: $n, what: ($what | short)}
    | (if $n == LIMITS[$kind] then .alerts[$kind].count += 1 else . end)
    | .alerts[$kind].repeats = ([.alerts[$kind].repeats // 0, $n] | max) end;
def calm($kind): if .live.kind? == $kind then .live = null else . end;

def REFUSED: "(Run guard: |Run bound reached: |run-guards: |run-bounds: )";
def denied: test("^PreToolUse:[^\\n]{0,300}?" + REFUSED);
def refused($out):
  ($out | capture("(?<r>" + REFUSED + "[\\s\\S]*)").r | gsub("`[^`]*`"; "") | gsub("[0-9a-f]{7,40}|[0-9]+"; "N")) as $why
  | ($why | mark) as $k | .refused[$k] += 1
  | raise("refusal"; .refused[$k]; $why | sub("^Run guard: "; "") | sub("^Run bound reached"; "bound") | capture("^(?<w>[^.(,]*)").w);

def moved($path; $sha):
  ($path | mark) as $p | .files[$p] as $was
  | .files = ((.files | del(.[$p])) + {($p): $sha} | keep(60))
  | if $was == null or $was == $sha then .
    else ([$p, $was, $sha] | join(" ") | mark) as $m | ((.moves[$m] // 0) + 1) as $n
      | .moves = ((.moves | del(.[$m])) + {($m): $n} | keep(150))
      | if $n >= LIMITS["back-and-forth"] then raise("back-and-forth"; $n; $path | split("/") | last) else calm("back-and-forth") end end;

# ---- one call -------------------------------------------------------------------------------------------------------
def call($c; $when; $sha; $dirty; $root):
  ($c.tool_response | text) as $out
  | if $out | denied then refused($out)
    else
      ($c.tool_name == "Bash") as $bash | ($c.tool_name | IN("Edit", "Write", "NotebookEdit")) as $edits
      | ($c.tool_input.command? // "") as $cmd | (if $bash then $cmd | segments else [] end) as $segs
      | ($c.tool_input.file_path? // $c.tool_input.notebook_path? // "") as $path
      | (($out | test("^(Exit code [1-9]|<tool_use_error>|Error: )"))
         or ($bash and ($cmd | test("\\$\\?|PIPESTATUS")) and ($out | test("(^|\\n)(exit|rc)( ?code)?[=: ] ?[1-9][0-9]*(\\n|$)")))) as $failed
      | reduce (.now as $cur | [ if $bash then $segs | shown($cur; $out)
          elif $c.tool_name == "Skill" and ($c.tool_input.skill? // "" | test("(^|:)code-review$")) then at(7; "review"; null)
          else empty end ][]) as $s (.; begin($s; $when))
      | if .now == 3 and ($dirty or ($edits and ($failed | not) and ($path | startswith($root + "/") and (startswith($root + "/.claude/logs/") | not))))
        then begin(at(4; "change"; null); $when) else . end
      | if $bash and ($segs | waits) then .
        else
          ([$c.tool_name, (if $bash then $segs | core($cmd) else $c.tool_input end)] | tojson | mark) as $k
          | (if $edits then $failed | not
             elif $bash then ($segs | reads | not) and .seen[$k] == null
             elif $c.tool_name == "Agent" then $c.tool_input.subagent_type? // "" | test("(^|:)(reviewer|security|Explore|Plan)$") | not
             else false end) as $changes
          | if $changes then .fails = {} | calm("failure") | .seen = (if $edits then {} else .seen + {($k): 1} | keep(100) end) else . end
          | if $failed then .fails[$k] += 1 | .fails |= keep(50)
              | raise("failure"; .fails[$k]; if $bash then $segs | called else $c.tool_name end)
            else (if .fails[$k] then del(.fails[$k]) | calm("failure") else . end)
              | (if $edits or ($bash and ($segs | reads | not)) then calm("refusal") else . end) end
          | if $edits and ($failed | not) and $sha != null then moved($path; $sha) else . end
        end
    end;

def batch($state; $when; $shas; $dirty; $root):
  reduce .tool_calls[] as $c ($state; call($c; $when; $shas[$c.tool_input.file_path? // $c.tool_input.notebook_path? // ""]; $dirty; $root));
