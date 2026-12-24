# What a text says of the points withheld (withheld.sh check). Input: the points, an array. $text: the
# text; $changed: the paths the branch changes; $session: this session, "" when unknown; $code: true for
# the added lines of a diff, where only a title or a place says anything, since main holds its code already.
# Output: one line per hit, which names the kind and the point, never the words.
#
# The time grows with the size of the text, and no faster: gsub, a global match and join each cost the square
# of it over a long text. So the text is only split and glued, and a regex reads one line or a few words.
def glue($by): if length <= 64 then join($by) else [range(0; length; 64) as $i | .[$i:$i + 64] | join($by)] | glue($by) end;
def swap($old; $new): split($old) | glue($new);
def entities: swap("&lt;"; "<") | swap("&gt;"; ">") | swap("&quot;"; "") | swap("&amp;"; "&");
def lines: swap("\r"; "") | swap("\\n"; "\n") | swap("\\r"; "\n") | swap("\\t"; "\n") | split("\n");
def unmarked: reduce ("`", "*", "\"", "'", "\\") as $c (.; swap($c; ""));
# Every character that \s matches, each run of them as one space
def spaced: reduce ([9, 10, 11, 12, 13, 133, 160, 5760, range(8192; 8203), 8232, 8233, 8239, 8287, 12288][] | [.] | implode) as $c (.; swap($c; " "))
  | (if startswith(" ") then " " else "" end) as $first | (if endswith(" ") then " " else "" end) as $last
  | split(" ") | map(select(. != "")) | $first + glue(" ") + $last;
# Case, white space, mark-up, quotes, escapes and the signs that begin a line are left out on both sides
def flat: entities | lines | map(sub("^[ \t>+|*#-]+"; "")) | glue(" ") | ascii_downcase
  | unmarked | spaced;
def plain: flat | ltrimstr(" ") | sub("[ .]+$"; ""); # what is looked for: it neither begins nor ends with a space
def literal: gsub("(?<c>[^A-Za-z0-9_/ ])"; "\\\(.c)");
# The few words around each mention of a file's name (the input), with those that may give its line: at most five
# after it. The longest run of ASCII signs of the name finds it, in any case.
def near($words): (split(" ") | length - 1) as $spaces | ([scan("[!-~]+")] | max_by(length) // "" | ascii_downcase) as $part
  | range(0; $words | length) | select($words[.] | ascii_downcase | contains($part))
  | $words[([. - $spaces, 0] | max):. + $spaces + 6] | join(" ");
def says($all; $min): plain | select(length >= $min) as $w | $all | contains($w);
($text | flat) as $all | ($text | entities | unmarked | spaced) as $raw | ($raw | split(" ")) as $all_words
| .[] | .id as $id | .session as $by
| (if any(.titles[]?; says($all; 1)) then "a title of \($id)" else empty end),
  (if $code then empty
   elif any(.quotes[]? | (., lines[]); says($all; 15)) then "a quote of \($id)" else empty end),
  (if $code then empty
   elif any(.words[]?; says($all; 40)) then "a sentence of \($id)" else empty end),
  (if any(.places[]?;
      (capture("^(?<p>.+?):(?<a>[0-9]+)(-(?<b>[0-9]+))?$") // {p: ., a: null, b: null}) as $at
      | ($at.p | sub("^\\./"; "")) as $path | ($at.a // "0" | tonumber) as $from | ($at.b // $at.a // "0" | tonumber) as $to
      | (($from > 0) and any($path | split("/") | last | near($all_words) | match("(^|[^A-Za-z0-9_.-])" + ($path | split("/") | last | literal) + "(:|#L|,? \\(?(at )?lines? )(?<a>[0-9]+)((-|–| to )L?(?<b>[0-9]+))?"; "gi")
            | (.captures | map({key: (.name // ""), value: .string}) | from_entries);
            (.a | tonumber) <= $to and ((.b // .a) | tonumber) >= $from))
        # The file alone says where to look, unless the diff names it or another run found the point
        or (($code | not) and ($session == "" or $by == "" or $by == $session) and ($changed | index($path) == null)
            and ($raw | test("(^|[^A-Za-z0-9_./-]|[^A-Za-z0-9_.-]\\./)" + ($path | literal) + "($|[^A-Za-z0-9_./-]|\\.($|[^A-Za-z0-9]))")))
    ) then "a place of \($id)" else empty end)
