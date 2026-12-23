# What a split of a feature may not be, without a model (issue #21). A split is {processes, goal,
# left_out, questions}: split.schema.json gives its form. Included by split.sh.

def blank: (. // "" | tostring | test("[^[:space:]]")) | not;
def one: tostring | gsub("[[:space:]]+"; " ") | sub("^ "; "") | sub(" $"; "");
# Two texts that differ by capitals, spaces or punctuation only are the same.
def norm: tostring | ascii_downcase | gsub("[^\\p{L}\\p{N}]+"; " ") | sub("^ "; "") | sub(" $"; "");
def three: [.actor, .trigger, .outcome] | map(norm);
def count_of($n; $one; $many): "\($n) \(if $n == 1 then $one else $many end)";

# problems($needs; $held): one line for each thing at fault, nothing when the split is accepted.
# $needs: [{id, maintainer}]; $held: the identifiers of the existing processes.
def problems($needs; $held):
  .processes as $p | ($p | length) as $n | [$needs[].id] as $ids
  | (if $n == 0 then "no process" else empty end),
    ($p | to_entries[] | "process \(.key + 1)" as $at | (.key + 1) as $k | .value
      | (("title", "actor", "trigger", "outcome") as $f | select(.[$f] | blank) | "\($at): no \($f)"),
        (.needs[] | select(IN($ids[]) | not) | "\($at): there is no need \(.)"),
        (.changes | select(. != null and (IN($held[]) | not)) | "\($at): \(.) is not an existing process"),
        (.depends_on[]
          | if .process == $k then "\($at): depends on itself"
            elif .process < 1 or .process > $n then "\($at): depends on \(.process), which is not in the list"
            elif .why | blank then "\($at): depends on \(.process), without why" else empty end)),
    ([$p | to_entries[] | {n: (.key + 1), three: (.value | three)}] | group_by(.three)[] | select(length > 1)
      | "processes \(map(.n) | join(" and ")) have the same actor, trigger and outcome"),
    ([$p | to_entries[] | {n: (.key + 1), title: (.value.title | norm)}] | group_by(.title)[] | select(length > 1)
      | "processes \(map(.n) | join(" and ")) have the same title"),
    ([$p[].needs[]] as $carried | [.left_out[].need] as $out
      | (($ids - $carried - $out)[] | "\(.) is carried by no process, and is not left out with a reason"),
        ($out[] | select(IN($ids[]) | not) | "left out: there is no need \(.)"),
        ($out | unique[] | select(IN($carried[])) | "\(.) is both carried and left out")),
    (.left_out[] | select(.reason | blank) | "\(.need) is left out without a reason"),
    (.left_out[].need as $o | $needs[] | select(.id == $o and .maintainer) | "\($o) is what the maintainer asks of the split: it cannot be left out"),
    (if .goal < 1 or .goal > $n then "goal: \(.goal) is not a process of the list" else empty end),
    (.questions[] | select((.question | blank) or .process < 1 or .process > $n) | "question \"\(.question | one)\": it is empty, or concerns no process of the list"),
    # What is left once every process that waits for nothing, or that nothing waits for, is taken out
    ([$p | to_entries[] | {n: (.key + 1), on: ([.value.depends_on[].process] - [.key + 1])}]
      | until(. as $g | [$g[].n] as $left | [$g[].on[]] as $needed | all($g[]; (.on - (.on - $left) | length) > 0 and (.n | IN($needed[])));
          . as $g | [$g[].n] as $left | [$g[].on[]] as $needed | map(select((.on - (.on - $left) | length) > 0 and (.n | IN($needed[])))))
      | select(length > 0) | "processes \(map(.n) | join(", ")) depend on each other in a cycle");

# The issue already opened for this process: the same existing process, else the same title or the same three
def same_process($q): (.changes != null and .changes == $q.changes)
  or (.changes == $q.changes and ((.title | norm) == ($q.title | norm) or three == ($q | three)));

# The process to go on with, among those whose number is in $left: one that depends on no other of them,
# the one that most of them depend on, then the order of the list. null when none is left.
def next_of($left): .processes as $p
  | [$left[] | . as $k | select([$p[$k - 1].depends_on[].process] - ([$p[$k - 1].depends_on[].process] - $left) | length == 0)
     | {k: $k, by: ([$left[] | select([$p[. - 1].depends_on[].process] | index($k))] | length)}]
  | sort_by(-.by, .k) | .[0].k // null;
