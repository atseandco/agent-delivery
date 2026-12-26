# Where each open work item of a repository stands, from the snapshot that board.sh takes. No model, no
# network: the same snapshot always gives the same rows. board.sh's header says what the stations and the
# groups are.
#
# In: {repository, profile, head, issues, pulls, blockers: {"<n>": [{ref, state}]}, documents: [{bp, file,
#      issue, status}], attempts: {"<n>": {total, limit, last}}, main: [{name, conclusion, url}]}
# Out: {repository, head, rows: [{kind, number, title, station, group, why, next, priority, rank}], totals}

def names: [.labels[]?.name, .type.name?, (.issue_field_values[]? | .single_select_option.name?)] | map(strings);
def sub_open: (.sub_issues_summary.total // 0) - (.sub_issues_summary.completed // 0);
def parent: (.parent_issue_url // "") | capture("/(?<n>[0-9]+)$").n? // null | if . then tonumber else null end;
def closes: [(.body // "") | scan("(?i)\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?) #([0-9]+)\\b")[0] | tonumber] | unique;

. as $s
| ($s.profile.board // {}) as $b
| ($s.profile.business_process != null) as $has_bp
| ($s.issues | map({key: (.number | tostring), value: .}) | from_entries) as $open
| [$s.pulls[] | closes[]] as $taken
| def row($k; $st; $g; $why; $next): {kind: $k, number, title, station: $st, group: $g, why: $why, next: $next,
    priority: (names as $n | [($b.priorities // [])[] | select(. as $v | $n | index($v))] | first // null)}
    | .rank = (.priority as $v | if $v then ($b.priorities | index($v)) else 99 end);
  def docs($id): [$s.documents[] | select(.bp == $id)];
  def valid($d; $f): any($d[]; .file == $f and .status == "validated");
  def open_blockers($n): [($s.blockers[$n | tostring] // [])[] | select(.state != "closed") | .ref];
  def marked($m): $m != null and (names | index($m)) != null;

  def pull:
    if .draft then row("pull"; "07 Quality"; "yours"; "a draft that waits for your arbitration"; "read its first lines, then decide")
    elif .checks.failed > 0 then row("pull"; "07 Quality"; "moving"; "\(.checks.failed) check(s) failed"; "the run that opened it corrects it")
    elif .checks.pending > 0 then row("pull"; "07 Quality"; "moving"; "\(.checks.pending) check(s) still running"; "wait")
    elif .checks.passed == 0 then row("pull"; "07 Quality"; "moving"; "no check has reported yet"; "wait")
    else row("pull"; "07 Quality"; "yours"; "every check passed"; "read, approve and merge") end;

  # A process in the title, "BP-nnn", ties an issue to its documents; so does "issue: <n>" in their header.
  def process: . as $i | ((.title | capture("\\b(?<id>BP-[0-9]{3})\\b").id?) // ([$s.documents[] | select(.issue == $i.number) | .bp] | first));

  def issue:
    . as $i | process as $id | docs($id) as $d
    | open_blockers(.number) as $blk
    | parent as $p | (if $p then open_blockers($p) else [] end) as $pblk
    | ($has_bp and $p == null and marked($b.feature)) as $feature
    | ($s.attempts[.number | tostring] // null) as $a
    | [($b.headings // [])[] | . as $h | select(($i.body // "") | split("\n") | map(sub("[ \t\r]+$"; "")) | index("## " + $h) | not)] as $missing
    | if $feature and (valid($d; "contract.md")) then
        if sub_open > 0 then row("issue"; "06 Engineering"; "container"; "\(sub_open) of \(.sub_issues_summary.total) sub-issues open"; "nothing: its sub-issues carry the work")
        elif (.sub_issues_summary.total // 0) == 0 then row("issue"; "05 Planning"; "ready"; "the three documents of \($id) are validated, no issue derived"; "/deliver-bp \($id)")
        else row("issue"; "09 Validation"; "yours"; "every sub-issue is closed"; "check its proof, then close it") end
      elif $feature and ($blk | length) > 0 then row("issue"; "04 Design"; "blocked"; "waits for \($blk | join(", "))"; "nothing yet")
      elif $feature then
        row("issue"; "04 Design"; "ready";
          (if ($d | length) == 0 then "a feature with no validated document"
           else "its documents are not all validated: \([$d[] | "\(.file) \(.status)"] | join(", "))" end);
          "/agent-delivery:design-bp \(.number)")
      elif sub_open > 0 then row("issue"; "06 Engineering"; "container"; "\(sub_open) of \(.sub_issues_summary.total) sub-issues open"; "nothing: its sub-issues carry the work")
      elif ($blk | length) > 0 then row("issue"; "06 Engineering"; "blocked"; "waits for \($blk | join(", "))"; "nothing yet")
      elif (.sub_issues_summary.total // 0) > 0 then row("issue"; "09 Validation"; "yours"; "every sub-issue is closed"; "check its proof, then close it")
      elif ($pblk | length) > 0 then row("issue"; "06 Engineering"; "blocked"; "its parent #\($p) waits for \($pblk | join(", "))"; "nothing yet")
      elif marked($b.by_hand) then row("issue"; "06 Engineering"; "yours"; "marked \"\($b.by_hand)\": no agent can do it"; "do what its Scope says")
      elif ($missing | length) > 0 then row("issue"; "05 Planning"; "yours"; "not ready: no \($missing | map("\"## \(.)\"") | join(", "))"; "complete the issue")
      elif $a == null then row("issue"; "06 Engineering"; "unknown"; "its earlier attempts could not be read"; "run the board again")
      elif $a.total >= $a.limit then row("issue"; "06 Engineering"; "yours"; "\($a.total) attempts out of \($a.limit), last stop: \($a.last // "none declared")"; "settle the cause, then comment \"Run attempts granted: <n>\"")
      else row("issue"; "06 Engineering"; "ready"; "no open blocker" + (if $a.last then ", last run stopped: \($a.last)" else "" end); "/agent-delivery:fix-issue \(.number)") end;

  [ ($s.main[] | {kind: "main", number: null, title: .name, station: "08 Delivery", group: "yours", why: "\(.conclusion) on \($s.head[0:7])", next: "open \(.url)", priority: null, rank: -1}),
    ($s.pulls[] | pull),
    ($s.issues[] | select(.number as $n | $taken | index($n) | not) | issue) ]
  | sort_by([.rank, .number // 0]) as $rows
  | {repository: $s.repository, head: $s.head, rows: $rows,
     totals: (reduce $rows[] as $r ({}; .[$r.group] += 1))}
