# What an issue's comments say of a Business Process's design (issue #12), without inference.
# Input: the comments, as GitHub gives them, in order. Arguments: $agent, $maintainer.
# Output: {foundations, split, former, contests, contested, series, questions, situations, proposed, bp, answers, said,
# words, opens, open, approval, trace, named, origins}.
#
# An answer is read from the maintainer's comments that follow the question, the last one counts:
#   "Q1 a"           an option, whatever its case; "Q1: a", "**Q1** a" and "Q1 option a" too
#   "Q1 a, but ..."  the option, with the words that follow it
#   "Q1: words"      the maintainer's own words
# Anything else leaves the question unanswered, with the reason: an option that does not exist, no
# word, words without the colon, a question back. So does a range, "Q1-Q4 a": it answers none of the
# questions it names, and each is to be answered one by one. "Paths: yes", and nothing more, approves
# the paths.
#
# A proposed choice (issue #21) stands while the maintainer says nothing of it, and when they agree: "P2 ok",
# "P2: oui". "P2: words" puts their words in its place. Anything else they say of it leaves it waiting for
# their answer, with the reason: a refusal without words, no word, words without the colon, a question back,
# a range, its number in a sentence. In doubt it waits: a refusal is never passed over in silence.
#
# "split" is the last record of a split, with its data; "former" the URL of one of the first form, which
# asked Q0 and is not read any more. "contests" are the maintainer's comments that begin with "Split:",
# before the first decision file; "contested" says that one came after the split.
#
# "named" are the issues that the records of a split name, the last one first, each with its process; "origins"
# the issues whose split was said, here, to hold the process that this issue carries (issue #26), the last
# one first: a comment of a trusted login, on an issue that existed before the split.
#
# "contract" is what was posted for the software contract (issue #19), once the documents are validated: the
# requests, each with its questions, numbered after those of the decision file; the technical questions, T1, T2
# ..., those listed under "Left to the contract" first, then those that a request raised; the last word on the
# paths, which covers the paths named before it, by the decision file, contract.md included when it names it, or
# by a request; the last report that the contract cannot be written, with the comment that settles it; the
# last design record posted after the decision file, with the outcome of each of its choices; the last trace.
#
# "foundations" is the last record of what is missing before the feature can be designed, with the first later comment of the
# maintainer that settles it: a line of theirs begins with "Foundations:", and their own words follow, up to an empty line or another
# answer (Q1, P1, Paths, Split), and hold no question.
#
# "words" are what the maintainer wrote on the issue after the first decision file, one entry for each
# comment, a quoted line replaced by U+0001 so that nothing reads across it: a source, word for word.
# "open" is the last question left once both series were used, and the first comment that settles it:
# one with words of its own, besides quoted lines and the approval of the paths, that asks nothing back.

def lines: gsub("\r"; "") | split("\n");
def data: (lines | map(select(test("^<!-- design-bp: .* -->$"))) | last // error("a comment of this skill lost its last line"))
  | capture("^<!-- design-bp: (?<j>.*) -->$").j | fromjson;
def trim: gsub("^[[:space:],;.()–—-]+|[[:space:],;.()–—-]+$"; "");

# The comment cut where an answer begins: at the start of a line, after a stop when what follows reads
# as an answer, or right after an answer that is one letter.
#
# Before that, a range is marked: U+0002 what joins its two ends U+0003, so that its second end is never
# read as a question of its own. It is cut wherever something that reads as an answer follows it.
def letter: "[[:space:]]+(?:option[[:space:]]+)?[A-Za-z](?!\\p{L})";
def ranges:
  "[-‐‑‒–—−]" as $dash
  | "[[:space:]]+(?:à|a\u0300|to|through|thru|until|till|jusqu['’]?(?:à|a\u0300|a))[[:space:]]+" as $word
  | "\\b(?<a>Q[0-9]+)" as $first
  | def mark($sep; $end): gsub($first + "(?<s>" + $sep + ")(?<b>" + $end + ")"; .a + "\u0002" + .s + "\u0003" + .b; "gi");
    mark("[[:space:]]*(?:[-‐‑‒–—−~→>]+|[.]{2,}|…)[[:space:]]*|" + $word; "Q[0-9]+(?![0-9\\p{L}])")
  | mark("[[:space:]]*[=:][[:space:]]*"; "Q[0-9]+(?=[[:space:]]+[A-Za-z][[:space:]]*(?:[,;.]|$))")
  | mark($dash; "[0-9]+(?![0-9\\p{L}]|[.,][0-9])")
  | mark($word; "[0-9]+(?=[[:space:]]*[=:]|" + letter + ")")
  | mark("[[:space:]]*" + $dash + "[[:space:]]*"; "[0-9]+(?=[[:space:]]*[=:]|[[:space:]]+[A-Za-z][[:space:]]*(?:[,;.]|$))");
def agrees: "(?:ok|oui|yes|d['’]accord)(?!\\p{L})";
def refuses: "(?:non|no|nope|(?:je[[:space:]]+(?:ne[[:space:]]+)?suis[[:space:]]+)?pas[[:space:]]+d['’]accord|(?:je[[:space:]]+|i[[:space:]]+)?refuse|(?:i[[:space:]]+)?disagree|refused|refusée?)(?!\\p{L})";
# The proposed choices that a text names, both ends of a range and what is between them
def named: [match("\\b(?<!/)P([0-9]+)(?:[[:space:]]*(?:[-‐‑‒–—−→]|[.]{2,}|…|à|to|through|jusqu['’]à)[[:space:]]*P([0-9]+)|[-‐‑‒–—−]([0-9]+))?(?![0-9\\p{L}])"; "gi")
    | [.captures[].string | select(. != null) | tonumber | [., 99] | min] | range(min; max + 1) | "P\(.)"] | unique;
# Those that an answer names besides its own subject. In an answer in own words, "as in P2" is a comparison;
# what follows a stop, or stands on another line, is not.
def besides: . as $e
  | (if (.key != "Paths") and (.rest | test(if $e.key | startswith("P") then "^[[:space:]]*:" else "^[[:space:]]*[:=.)–—-]" end))
        and (.rest | test("^[[:space:]]*[:=.)–—-]+[[:space:]]*(?:option[[:space:]]+)?[A-Za-z](?!\\p{L})") | not)
     then .rest | split("\n") | ((.[0] | (capture("^.*?[,;.?!][[:space:]]*(?<t>P[0-9].*)$"; "i") // {t: ""}).t), .[1:][])
     else .key + .rest end) | named[] | select(. != $e.key) | {key: ., named: true, rest: ""};
def cut:
  "\u0001" as $c
  | "\u0002[^\u0003]*\u0003Q?[0-9]+" as $to
  | ("(?<a>\u0001Q[0-9]+(?:" + $to + ")?[[:space:]]*[=:.)-]?[[:space:]]*(?:option[[:space:]]+)?[A-Za-z])[[:space:]]+(?:(?:and|et|&)[[:space:]]+)?\u0001?(?<q>Q[0-9]+(?![0-9\\p{L}])|P[0-9]+(?![0-9\\p{L}])|paths[[:space:]]*[=:]|paths?[[:space:]]*[=:]?[[:space:]]*(?:yes|ok|no)(?!\\p{L}))") as $spaced
  | lines | map(select(test("^[[:space:]]*>") | not) | gsub("[*`\u0001-\u0003]"; "") | ranges
      | sub("^(?<p>[[:space:]]*(?:[-+•][[:space:]]+|[0-9]+[.)][[:space:]]+)?)(?<q>[Qq][0-9]+)(?![0-9\\p{L}])"; .p + $c + .q)
      | sub("^(?<p>[[:space:]]*(?:[-+•][[:space:]]+)?)(?<q>[Pp]aths?[[:space:]]*[:=]|[Pp]aths?[[:space:]]+(?:yes|ok|no)(?!\\p{L}))"; .p + $c + .q)
      | sub("^(?<p>[[:space:]]*(?:[-+•][[:space:]]+|[0-9]+[.)][[:space:]]+)?)(?<q>[Pp][0-9]+)(?![0-9\\p{L}])"; .p + $c + .q)
      | gsub("(?<s>[,;.?!][[:space:]]*)(?<q>Q[0-9]+\u0002)"; .s + $c + .q; "i")
      | gsub("(?<!\u0001)\\b(?<q>Q[0-9]+" + $to + ")(?=[[:space:]]*[=:]|" + letter + ")"; $c + .q; "i"))
  | join("\n")
  | gsub("(?<s>[,;.?!][[:space:]]*)(?<q>[Qq][0-9]+)(?=[[:space:]]*[:=.)–—-]|[[:space:]]+(?:option[[:space:]]+)?[A-Za-z](?!\\p{L}))"; .s + $c + .q)
  | gsub("(?<s>(?:[,;.?!]|\\b(?:" + agrees + "|et|and|&))[[:space:]]*)(?<q>P[0-9]+)(?=[[:space:]]*(?::|[?]|$|[=–—-]?[[:space:]]*(?:" + agrees + "|" + refuses + ")))"; .s + $c + .q; "i")
  | gsub("(?<s>[,;.][[:space:]]*)(?<q>[Pp]aths?[[:space:]]*[:=])"; .s + $c + .q)
  | until(test($spaced; "i") | not; sub($spaced; .a + ", " + $c + .q; "i"))
  | split($c)
  | (.[0] // "" | {key: "", rest: .} | [besides]) as $before
  | $before + (.[1:] | map(capture("^(?<key>[QqPp][0-9]+|[Pp]aths?)(?<rest>[\\s\\S]*)$") | .key |= (ascii_upcase | if startswith("PATH") then "Paths" else . end)
      | . as $e | (if .rest | startswith("\u0002") then
          .key as $a | (.rest | capture("^\u0002[^\u0003]*\u0003[Qq]?(?<b>[0-9]+)").b) as $b
          | ([($a[1:] | tonumber), ($b | tonumber)] | map([., 99] | min) | sort) as $ends   # no file holds 99 questions
          | range($ends[0]; $ends[1] + 1) | {key: "Q\(.)", range: "\($a)-Q\($b)", rest: ""}
        else .rest |= gsub("[\u0002\u0003]"; "") end), ($e | besides)));
def words: lines | map(if test("^[[:space:]]*>") then "\u0001" else . end) | join("\n");
def settles: gsub("\u0001"; "") | lines | map(select(test("^[[:space:]*`+•-]*paths?[[:space:]]*[:=]"; "i") | not)) | join("\n") | trim
  | test("[\\p{L}\\p{N}]") and (endswith("?") | not);
# After "Foundations:", the maintainer's own words on what is missing
def founds: gsub("\u0001"; "") | lines | (map(test("^[[:space:]*_]*foundations?[*_]*[[:space:]]*:"; "i")) | index(true)) as $at
  | $at != null and (.[$at:] | (.[1:] | map(test("^[[:space:]]*$|^[[:space:]*_+•-]*(?:[QP][0-9]|paths?[[:space:]]*[*_]*[:=]|split[[:space:]]*[*_]*:)"; "i")) | index(true)) as $end
    | .[:(if $end == null then length else $end + 1 end)] | join("\n") | sub("^[^:]*:"; "") | test("[\\p{L}\\p{N}]") and (contains("?") | not));

def interpret($letters):
  . as $rest
  | (capture("^[[:space:]]*[:=.)–—-]*[[:space:]]*(?:option[[:space:]]+)?(?<l>[A-Za-z])(?<more>[[:space:]]*$|[[:space:]]*[\n.,;:()][\\s\\S]*$|[[:space:]]+[–—-][\\s\\S]*$)") // null) as $m
  | if $m != null then
      ($m.l | ascii_downcase) as $l | ($m.more | trim) as $text
      | if ($letters | index($l)) == null then {reason: "there is no option \($l)"}
        elif $text | endswith("?") then {reason: "it asks a question back"}
        else {option: $l, text: (if $text == "" then null else $text end)} end
    elif $rest | test("^[[:space:]]*(?:[:=)]|[.–—-])") then
      ($rest | sub("^[[:space:]]*[:=.)–—-]+"; "") | trim) as $text
      | if $text | test("[\\p{L}\\p{N}]") | not then {reason: "it holds no word"}
        elif $text | endswith("?") then {reason: "it asks a question back"}
        else {option: null, text: $text} end
    else {reason: "it is neither an option nor \"Qn: your own words\""} end;

# What the maintainer says of a proposed choice: null when they agree, {text} when they write another, else
# {reason}: the choice then waits for their answer.
def own: "^[[:space:]:=.)–—-]*" as $start | "[[:space:].,;!]*" as $stop
  | ("(?:(?:merci|thanks|thank you)" + $stop + ")?(?:(?:et|and|&)[[:space:]]*)?$") as $end
  | if .named then {reason: "it is named without an answer of its own: \"Pn ok\", or \"Pn: your own words\""}
    else .rest | (sub("^[[:space:]]*:"; "") | trim) as $text
      | if test($start + "(?:" + agrees + $stop + ")+" + $end; "i") then null
        elif test($start + agrees + "[ \t.,;!]*\n"; "i") then {reason: "it agrees, then says something else: \"Pn: your own words\", whole"}
        elif $text | endswith("?") then {reason: "it asks a question back"}
        elif test($start + "(?:" + refuses + $stop + ")+" + $end; "i") then {reason: "it refuses the choice, and does not say what to write instead: \"Pn: your own words\""}
        elif $text | test("[\\p{L}\\p{N}]") | not then {reason: "it holds no word"}
        elif test("^[[:space:]]*:") | not then {reason: "it is neither an agreement nor \"Pn: your own words\""}
        else {text: $text} end end;

[to_entries[] | {i: .key, id: .value.id, url: .value.html_url, login: (.value.user.login // ""), body: (.value.body // "")}
  | .ours = (.body | lines[0] | test("^(?:BP (?:foundations|decisions|split|open|trace|revision|origin|contract|contract trace|blocked): |Design record(?:: | details$))"))] as $c
| [$c[] | select(.ours and (.login == $agent or .login == $maintainer))] as $posts
| [$c[] | select(.login == $maintainer and (.ours | not))] as $said
| def posted($kind): [$posts[] | select(.body | startswith("BP \($kind): ")) | . + {data: (.body | data)}];
  posted("split") as $allsplits | [$allsplits[] | select(.data.processes)] as $splits | posted("decisions") as $series | posted("trace") as $traces | posted("open") as $opens
| ($said | map(.i as $i | .url as $u | .body | cut[] | . + {i: $i, url: $u})) as $spoken
| ($said | map(select(.i > ($series[0].i // infinite)) | {i, url, text: (.body | words)})) as $words
| [$said[] | select(.i < ($series[0].i // infinite))
   | (.body | capture("^[[:space:]*_]*split[*_]*[[:space:]]*:[*_]*(?<w>[\\s\\S]*)$"; "i") | .w | words | gsub("\u0001"; "") | gsub("[[:space:]]+"; " ") | trim) as $w
   | select($w | test("[\\p{L}\\p{N}]")) | {i, url, text: $w}] as $contests
| def answer($id; $letters; $after): ([$spoken[] | select(.key == $id and .i > $after)] | last) as $a
    | if $a == null then null elif $a.range then {reason: "\($a.range) is a range, which answers nothing: answer one by one", url: $a.url} else ($a.rest | interpret($letters)) + {url: $a.url} end;
  {
    foundations: (posted("foundations") | last // null | if . == null then . else . as $f
      | {id: .data.id, url, missing: .data.missing, settled: ([$said[] | select(.i > $f.i and (.body | words | founds))][0].url // null)} end),
    split: ($splits[-1] // null | if . then {id, url, body, data} else . end),
    named: ([$splits[] | .data.processes[] | select(.issue != null) | {number: .issue, process: {title, actor, trigger, outcome, changes}}] | reverse | unique_by(.number)),
    origins: (posted("origin") | map(.data.split_from) | reverse),
    former: ([$allsplits[] | select(.data.processes | not)] | last // null | if . then .url else . end),
    contests: $contests,
    contested: (($contests | length) > 0 and $contests[-1].i > ($splits[-1].i // -1)),
    series: [$series[] | {url, body}],
    questions: [$series[] | .url as $u | .i as $i | .data.questions[] | . + {url: $u, i: $i}],
    situations: [$series[].data.situations[]],
    proposed: [$series[] | .url as $u | .i as $i | .data.proposed // [] | .[] | . + {url: $u} | .id as $id
      | .change = ([$spoken[] | select(.key == $id and .i > $i)] | last | if . == null then null else . as $s | own | if . == null then null else . + {url: $s.url} end end)],
    bp: (if ($series | length) == 0 then null else $series[-1].data | {id: .bp, kind, branch, paths} end),
    answers: ([$series[] | .i as $i | .data.questions[] | {key: .id, value: answer(.id; .options; $i)} | select(.value != null)] | from_entries),
    said: [$said[] | select(.i > ($series[0].i // $allsplits[0].i // -1)) | {url, body}],
    words: $words,
    opens: [$opens[] | {url, body}],
    open: (if ($opens | length) == 0 then null else $opens[-1] as $o
      | {url: $o.url, question: $o.data.question, settled: ([$words[] | select(.i > $o.i and (.text | settles))][0].url // null)} end),
    # The last word on the paths, and the paths the files named before it
    approval: (([$spoken[] | select(.key == "Paths" and .i > ($series[0].i // infinite))] | last) as $a
      | if $a == null then null else {url: $a.url, i: $a.i,
          yes: ($a.rest | lines[0] | gsub("^[[:space:]:=]+|[[:space:].!]+$"; "") | ascii_downcase | IN("yes", "ok", "oui", "approved")),
          paths: [$series[] | select(.i < $a.i) | .data.paths[]] | unique} end),
    trace: (if ($traces | length) == 0 then null else $traces[-1] | {url, files: .data.files} end)
  }
| posted("contract") as $asks | posted("blocked") as $blocks
| ([$asks[] | .url as $u | .i as $i | .data.questions[] | . + {url: $u, i: $i}]) as $asked
| .answers += ([$asked[] | {key: .id, value: answer(.id; .options; .i)} | select(.value != null)] | from_entries)
| .contract = {
    named: ([$series[] | .data.contract // empty] | last),
    requests: [$asks[] | {url, body, data}],
    questions: $asked,
    technical: ([$series[] | .body | lines | . as $l | (index("## Left to the contract")) as $at | select($at != null)
        | $l[$at + 1:] | .[:(map(startswith("## ") or startswith("<!-- ")) | index(true)) // length] | .[] | select(startswith("- ")) | .[2:]]
      + [$asks[].data.raised[]] | to_entries | map({id: "T\(.key + 1)", text: .value})),
    settled: ([$asks[].data.settled[]] | reduce .[] as $s ([]; map(select(.id != $s.id)) + [$s])),
    approval: (([$spoken[] | select(.key == "Paths" and .i > ($series[0].i // $asks[0].i // infinite))] | last) as $a
      | if $a == null then null else {url: $a.url,
          yes: ($a.rest | lines[0] | gsub("^[[:space:]:=]+|[[:space:].!]+$"; "") | ascii_downcase | IN("yes", "ok", "oui", "approved")),
          paths: ([$series[] | select(.i < $a.i) | .data.paths[], (.data.contract // empty)] + [$asks[] | select(.i < $a.i) | .data.paths[]] | unique)} end),
    blocked: (if ($blocks | length) == 0 then null else $blocks[-1] as $b
      | {url: $b.url, body: $b.body, documents: $b.data.documents, settled: ([$said[] | select(.i > $b.i and (.body | words | settles))][0].url // null)} end),
    design: ([$posts[] | select((.body | startswith("Design record: ")) and .i > ($series[-1].i // -1))] | last // null
      | if . == null then . else {url, body, choices: [.body | lines[] | capture("^### (?<id>D[0-9]+)[.] (?<title>.*): (?<outcome>signed|open|maintainer(?: [(][a-z_]+[)])?)$")]} end),
    trace: (posted("contract trace") | last // null | if . == null then . else {url, files: .data.files} end)
  }
