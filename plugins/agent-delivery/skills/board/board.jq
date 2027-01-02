# Where each open work item of a repository stands, from the snapshot that board.sh takes. No model, no
# network: the same snapshot always gives the same rows. board.sh's header says what the stations and the
# groups are.
#
# In: {repository, default, head, profile, issues, main: [{name, conclusion, url}] | null when unread,
#      pulls: [{number, title, body, draft, base, labels, checks: {total, open, failed} | null when unread}],
#      blockers: {"<n>" or "<owner>/<name>#<n>": [{ref, state}] | null when unread},
#      documents: [{bp, file, issue, status}], stale: [bp whose process changed after its contract],
#      designs: {"<n>": {mode, contract, stuck: {why, next} | null, foundation: {url, waits: [{kind, what, issue}]} | null, unanswered, missing, pull: {number, url} | null, processes}}, what design-bp's own script says,
#        contract: {state, id, unanswered, missing, blocked: <URL of a report that nothing settles> | null, pull} | null,
#      attempts: {"<n>": {total, limit, last}}}
# Out: {repository, head, rows: [{kind, number, title, station, group, why, next, priority, rank}], totals,
#       closing: {"<n>": [the pull requests whose merge closes issue n]}}

def names: [.labels[]?.name, .type.name?, (.issue_field_values[]? | .single_select_option.name?)] | map(strings);
def sub_total: .sub_issues_summary.total // 0;
def sub_open: sub_total - (.sub_issues_summary.completed // 0);
# GitHub links no issue from a keyword in an HTML comment, such as the example of a template.
# The syntax is that of https://docs.github.com/en/issues/tracking-your-work-with-issues/using-issues/linking-a-pull-request-to-an-issue
def closes($repo): [(.body // "") | gsub("<!--[\\s\\S]*?(?:-->|$)"; "") | scan("(?i)\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?[ \\t]+([\\w.-]+/[\\w.-]+)?#([0-9]+)\\b")
  | select(.[0] == null or (.[0] | ascii_downcase) == ($repo | ascii_downcase)) | .[1] | tonumber] | unique;

. as $s
| ($s.profile.board // {}) as $b
| ($s.profile.business_process != null) as $has_bp
# GitHub closes an issue by a keyword only from a pull request into the default branch.
| (reduce ($s.pulls[] | select(.base == $s.default) | {number, issue: closes($s.repository)[]}) as $c ({}; .[$c.issue | tostring] += [$c.number])) as $closing
| def row($k; $st; $g; $why; $next): {kind: $k, number, title, station: $st, group: $g, why: $why, next: $next,
    priority: (names as $n | [($b.priorities // [])[] | select(. as $v | $n | index($v))] | first // null)}
    | .rank = (.priority as $v | if $v then ($b.priorities | index($v)) else 99 end);
  def complete($id): $id != null and all("process.md", "acceptance.md", "contract.md"; . as $f | any($s.documents[]; .bp == $id and .file == $f and .status == "validated"));
  def marked($m): $m != null and (names | index($m)) != null;
  def refs: [.[]? | select(.state != "closed") | .ref];
  # The parent, as a key of blockers: a number in this repository, "<owner>/<name>#<n>" in another.
  def parent: (.parent_issue_url // "") | (capture("/repos/(?<r>[^/]+/[^/]+)/issues/(?<n>[0-9]+)$") // null)
    | if . == null then null elif (.r | ascii_downcase) == ($s.repository | ascii_downcase) then .n else "\(.r)#\(.n)" end;

  # The issue whose design, or contract, has the maintainer's requests to answer on this pull request.
  def revised_by: .number as $n | [$s.designs | to_entries[] | select((.value | .mode == "revise" and .pull.number? == $n)
    or (.value.contract | .state? == "revise" and .pull.number? == $n)) | .key][0];
  # The issue whose design, or contract, has this pull request, or that it closes, and waits for a foundation.
  def unfounded_by: .number as $n | [$s.designs | to_entries[] | select((.value | .foundation? != null) and ((.value | .pull.number? == $n or .contract.pull.number? == $n) or (.key as $k | $closing[$k] // [] | index($n)))) | .key][0];
  # An issue that design-bp opened for a process of a split, wherever it stands: its mark, by a login of the profile.
  def split_child: (.user.login? | . != null and IN($s.profile.logins.agent?, $s.profile.logins.maintainer?))
    and ((.body // "") | gsub("\r"; "") | [scan("(?m)^<!-- design-bp: (.*) -->$")[0]] | last // "null" | (fromjson? // null) | .split_from? != null);

  def pull:
    if .draft then row("pull"; "07 Quality"; "yours"; "a draft that waits for your arbitration"; "read its first lines, then decide")
    elif .checks == null then row("pull"; "07 Quality"; "unknown"; "its checks could not be read with this identity"; "look at them on the pull request")
    elif .checks.failed > 0 then row("pull"; "07 Quality"; "yours"; "\(.checks.failed) check(s) failed, and the run that opened it has ended"; "read the failure: run the check again, or have it corrected on the branch before the merge")
    elif .checks.open > 0 then row("pull"; "07 Quality"; "moving"; "its checks are still running"; "wait")
    elif .checks.total == 0 then row("pull"; "07 Quality"; "yours"; "no check has reported: a commit just pushed, or nothing runs on it"; "look at it")
    elif unfounded_by then row("pull"; "07 Quality"; "blocked"; "the design of #\(unfounded_by) waits for a foundation"; "nothing yet")
    elif revised_by then row("pull"; "07 Quality"; "blocked"; "what you asked on it is still to be done"; "nothing yet: /agent-delivery:design-bp \(revised_by) revises it")
    else row("pull"; "07 Quality"; "yours"; "every check has ended, none failed"; "read, approve and merge") end;

  def container: row("issue"; "06 Engineering"; "container"; "\(sub_open) of \(sub_total) sub-issues open"; "nothing: its sub-issues carry the work");
  def to_close: row("issue"; "09 Validation"; "yours"; "every sub-issue is closed"; "check its proof, then close it");
  def by_hand($st): row("issue"; $st; "yours"; "marked \"\($b.by_hand)\": no agent can do it"; "do what its Scope says");
  def design($g; $why): row("issue"; "04 Design"; $g; $why; "/agent-delivery:design-bp \(.number)");
  def deliver($id): if sub_open > 0 then container elif sub_total > 0 then to_close
    else row("issue"; "05 Planning"; "ready"; "the three documents of \($id) are validated, no issue derived"; "/deliver-bp \($id)") end;
  def approve($d; $what): row("issue"; "04 Design"; "yours"; "\($what) needs your approval of \($d.missing | join(", "))"; "approve these paths on the issue");
  # What waits for the maintainer in a design, or in the contract that follows it.
  def asked($d; $what):
    if ($d.unanswered | length) > 0 then row("issue"; "04 Design"; "yours"; "\($d.unanswered | length) question(s) of \($what) wait for your answer"; "answer: \($d.unanswered[0])")
    elif $d.pull then ([$s.pulls[] | select(.number == $d.pull.number) | pull][0]) as $p   # as ready as its own row says, no more
      | if $p == null then row("issue"; "04 Design"; "unknown"; "the pull request of \($what) was not among the open ones"; "look at \($d.pull.url)")
        elif $p.next == "read, approve and merge" then row("issue"; "04 Design"; "yours"; "the pull request of \($what) waits for you"; "read and merge \($d.pull.url)")
        else row("issue"; "04 Design"; $p.group; "the pull request of \($what): \($p.why)"; "\($p.next): \($d.pull.url)") end
    elif $d.blocked then row("issue"; "04 Design"; "yours"; "a report says that \($what) cannot be written"; "settle it in a comment on the issue: \($d.blocked)")
    elif ($d.missing | length) > 0 then approve($d; $what)
    else design("yours"; "\($what) waits for a word of yours") end;

  # A foundation that is missing, as the record on the issue says it: its issue is awaited, or, without one, the maintainer.
  def foundation($f; $blk): ([$f.waits[].issue | numbers | "#\(.)"]) as $own | ($blk - $own) as $others
    | ("waits for a foundation: \([$f.waits[] | "\(.kind), \(if (.issue | type) == "number" then "#\(.issue)" else .what end)"] | join("; "))"
        + if ($others | length) > 0 then "; and for \($others | join(", "))" else "" end) as $why
    | if ($own | length) == ($f.waits | length) then row("issue"; "04 Design"; "blocked"; $why; "nothing yet") else row("issue"; "04 Design"; "yours"; $why; "settle it, \"Foundations: \" and your own words: \($f.url)") end;

  # A feature: design-bp's own script says where it stands. Its title may name a process, "BP-nnn", which counts while no design of
  # its own is under way: a change of validated documents names them too.
  def feature($blk):
    ((.title | capture("\\b(?<id>BP-[0-9]{3})\\b").id?) // null) as $id | complete($id) as $whole
    | ($s.designs[.number | tostring] // null) as $d
    | ($d != null and ($d.stuck | not) and ($d.mode == "explore" or ($d.mode == "done" and $d.contract == null))) as $idle
    | def unread: row("issue"; "04 Design"; "unknown"; "where its design stands could not be read"; "run the board again");
      if $d.foundation? then foundation($d.foundation; $blk)
      elif $whole and sub_total > 0 and $d == null then unread
      elif $whole and sub_total > 0 and $idle then deliver($id)
      elif ($blk | length) > 0 then row("issue"; (if $whole then "05 Planning" else "04 Design" end); "blocked"; "waits for \($blk | join(", "))"; "nothing yet")
      elif marked($b.by_hand) then by_hand(if $whole then "05 Planning" else "04 Design" end)
      elif $d == null then unread
      elif $whole and $idle and any($s.stale[]; . == $id) then design("ready"; "the process of \($id) changed after its contract")
      elif $whole and $idle then deliver($id)
      elif $d.stuck then row("issue"; "04 Design"; "yours"; $d.stuck.why; $d.stuck.next)
      elif $d.mode == "waiting" then asked($d; "its design")
      elif $d.mode == "explore" and ($d.processes | length) > 1 then row("issue"; "04 Design"; "yours"; "\($d.processes | join(", ")) all name this issue"; "say which one it is about")
      elif $d.mode == "explore" then design("ready"; "no design has started")
      elif $d.mode != "done" and ($d.missing | length) > 0 then approve($d; "its design")
      elif $d.mode != "done" then design("ready"; "its documents are to \($d.mode)")
      elif $d.contract == null then design("ready"; "its two documents are validated")
      # design-bp holds this contract for validated: the issue that changed the process is where it is brought up to date.
      elif $d.contract.state == "validated" and sub_total == 0 and any($s.stale[]; . == $d.contract.id) then
        row("issue"; "04 Design"; "yours"; "the process of \($d.contract.id) changed after its contract"; "bring the contract up to date from the issue that changed the process")
      elif $d.contract.state == "validated" then deliver($d.contract.id)
      elif $d.contract.state == "waiting" then asked($d.contract; "the contract of \($d.contract.id)")
      else design("ready"; "the contract of \($d.contract.id) is to \($d.contract.state)") end;

  def issue:
    . as $i | parent as $p
    | ($s.blockers[.number | tostring] | refs) as $blk
    | (if $p then $s.blockers[$p] | refs else [] end) as $pblk
    | ($p != null and ($s.blockers | has($p)) and $s.blockers[$p] == null) as $unread
    | ($s.attempts[.number | tostring] // null) as $a
    | [($b.headings // [])[] | . as $h | select(($i.body // "") | split("\n") | map(sub("[ \t\r]+$"; "")) | index("## " + $h) | not)] as $missing
    | if $has_bp and $p == null and marked($b.feature) then feature($blk)
      elif $has_bp and split_child then
        if $unread then row("issue"; "04 Design"; "unknown"; "what blocks its parent \($p) could not be read"; "look at \($p)") else feature($blk + $pblk | unique) end
      elif sub_open > 0 then container
      elif ($blk | length) > 0 then row("issue"; "06 Engineering"; "blocked"; "waits for \($blk | join(", "))"; "nothing yet")
      elif sub_total > 0 then to_close
      elif $unread then row("issue"; "06 Engineering"; "unknown"; "what blocks its parent \($p) could not be read"; "look at \($p)")
      elif ($pblk | length) > 0 then row("issue"; "06 Engineering"; "blocked"; "its parent \(if $p | contains("#") then $p else "#" + $p end) waits for \($pblk | join(", "))"; "nothing yet")
      elif marked($b.by_hand) then by_hand("06 Engineering")
      elif ($missing | length) > 0 then row("issue"; "05 Planning"; "yours"; "not ready: no \($missing | map("\"## \(.)\"") | join(", "))"; "complete the issue")
      elif $a == null then row("issue"; "06 Engineering"; "unknown"; "its earlier attempts could not be read"; "run the board again")
      elif $a.total >= $a.limit then row("issue"; "06 Engineering"; "yours"; "\($a.total) attempts out of \($a.limit), last stop: \($a.last // "none declared")"; "settle the cause, then comment \"Run attempts granted: <n>\"")
      else row("issue"; "06 Engineering"; "ready"; "no open blocker" + (if $a.last then ", last run stopped: \($a.last)" else "" end); "/agent-delivery:fix-issue \(.number)") end;

  def main($g; $t; $why; $next): {kind: "main", number: null, title: $t, station: "08 Delivery", group: $g, why: $why, next: $next, priority: null, rank: -1};
  [ (if $s.main == null then main("unknown"; "workflows of \($s.default)"; "they could not be read with this identity"; "look at the Actions page")
     else $s.main[] | main("yours"; .name; "\(.conclusion) on \($s.head[0:7])"; "open \(.url)") end),
    ($s.pulls[] | pull),
    ($s.issues[] | select(.number as $n | $closing | has($n | tostring) | not) | issue) ]
  | sort_by([.rank, .number // 0]) as $rows
  | {repository: $s.repository, head: $s.head, rows: $rows, closing: $closing,
     totals: (reduce $rows[] as $r ({}; .[$r.group] += 1))}
