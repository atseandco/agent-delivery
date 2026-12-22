# What an issue's comments say of a Business Process's design (issue #12), without inference.
# Input: the comments, as GitHub gives them, in order. Arguments: $agent, $maintainer.
# Output: {split, series, questions, situations, bp, answers, said, trace}.
#
# An answer is read from the maintainer's comments that follow the question, the last one counts:
#   "Q1 a"           an option, whatever its case; "Q1: a", "**Q1** a" and "Q1 option a" too
#   "Q1 a, but ..."  the option, with the words that follow it
#   "Q1: words"      the maintainer's own words
# Anything else leaves the question unanswered, with the reason: an option that does not exist, no
# word, words without the colon, a question back. "Paths: yes", and nothing more, approves the paths.

def lines: gsub("\r"; "") | split("\n");
def data: (lines | map(select(test("^<!-- design-bp: .* -->$"))) | last // error("a comment of this skill lost its last line"))
  | capture("^<!-- design-bp: (?<j>.*) -->$").j | fromjson;
def trim: gsub("^[[:space:],;.()–—-]+|[[:space:],;.()–—-]+$"; "");

# The comment cut where an answer begins: at the start of a line, after a stop when what follows reads
# as an answer, or right after an answer that is one letter.
def cut:
  "\u0001" as $c
  | lines | map(select(test("^[[:space:]]*>") | not) | gsub("[*`]"; "")
      | sub("^(?<p>[[:space:]]*(?:[-+•][[:space:]]+|[0-9]+[.)][[:space:]]+)?)(?<q>[Qq][0-9]+)(?![0-9\\p{L}])"; .p + $c + .q)
      | sub("^(?<p>[[:space:]]*(?:[-+•][[:space:]]+)?)(?<q>[Pp]aths?[[:space:]]*[:=]|[Pp]aths?[[:space:]]+(?:yes|ok|no)(?!\\p{L}))"; .p + $c + .q))
  | join("\n")
  | gsub("(?<s>[,;.?!][[:space:]]*)(?<q>[Qq][0-9]+)(?=[[:space:]]*[:=.)–—-]|[[:space:]]+(?:option[[:space:]]+)?[A-Za-z](?!\\p{L}))"; .s + $c + .q)
  | gsub("(?<s>[,;.][[:space:]]*)(?<q>[Pp]aths?[[:space:]]*[:=])"; .s + $c + .q)
  | until(test("\u0001[Qq][0-9]+[[:space:]]*[:=.)-]?[[:space:]]*(?:option[[:space:]]+)?[A-Za-z][[:space:]]+(?:(?:and|et|&)[[:space:]]+)?[Qq][0-9]+(?![0-9\\p{L}])") | not;
      sub("(?<a>\u0001[Qq][0-9]+[[:space:]]*[:=.)-]?[[:space:]]*(?:option[[:space:]]+)?[A-Za-z])[[:space:]]+(?:(?:and|et|&)[[:space:]]+)?(?<q>[Qq][0-9]+)(?![0-9\\p{L}])"; .a + ", " + $c + .q))
  | split($c)[1:]
  | map(capture("^(?<key>[Qq][0-9]+|[Pp]aths?)(?<rest>[\\s\\S]*)$") | .key |= (ascii_upcase | if startswith("PATH") then "Paths" else . end));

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

[to_entries[] | {i: .key, id: .value.id, url: .value.html_url, login: (.value.user.login // ""), body: (.value.body // "")}
  | .ours = (.body | lines[0] | test("^BP (decisions|split|trace|revision): "))] as $c
| [$c[] | select(.ours and (.login == $agent or .login == $maintainer))] as $posts
| [$c[] | select(.login == $maintainer and (.ours | not))] as $said
| def posted($kind): [$posts[] | select(.body | startswith("BP \($kind): ")) | . + {data: (.body | data)}];
  posted("split") as $splits | posted("decisions") as $series | posted("trace") as $traces
| ($said | map(.i as $i | .url as $u | .body | cut[] | . + {i: $i, url: $u})) as $spoken
| def answer($id; $letters; $after): ([$spoken[] | select(.key == $id and .i > $after)] | last) as $a
    | if $a == null then null else ($a.rest | interpret($letters)) + {url: $a.url} end;
  {
    split: (if ($splits | length) == 0 then null else $splits[-1] | {url, body, title: "the split", answer: answer("Q0"; ["a", "b"]; .i)} end),
    series: [$series[] | {url, body}],
    questions: [$series[] | .url as $u | .i as $i | .data.questions[] | . + {url: $u, i: $i}],
    situations: [$series[].data.situations[]],
    bp: (if ($series | length) == 0 then null else $series[-1].data | {id: .bp, kind, branch, paths} end),
    answers: ([$series[] | .i as $i | .data.questions[] | {key: .id, value: answer(.id; .options; $i)} | select(.value != null)] | from_entries),
    said: [$said[] | select(.i > ($series[0].i // $splits[0].i // -1)) | {url, body}],
    # The last word on the paths, and the paths the files named before it
    approval: (([$spoken[] | select(.key == "Paths" and .i > ($series[0].i // infinite))] | last) as $a
      | if $a == null then null else {url: $a.url, i: $a.i,
          yes: ($a.rest | lines[0] | gsub("^[[:space:]:=]+|[[:space:].!]+$"; "") | ascii_downcase | IN("yes", "ok", "oui", "approved")),
          paths: [$series[] | select(.i < $a.i) | .data.paths[]] | unique} end),
    trace: (if ($traces | length) == 0 then null else $traces[-1] | {url, files: .data.files} end)
  }
