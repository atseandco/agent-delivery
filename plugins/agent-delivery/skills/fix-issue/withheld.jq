# What a text says of the points withheld (withheld.sh check). Input: the points, an array. $text: the
# text; $changed: the paths the branch changes; $session: this session, "" when unknown; $code: true for
# the added lines of a diff, where only a title or a place says anything, since main holds its code already.
# Output: one line per hit, which names the kind and the point, never the words.
def entities: gsub("&lt;"; "<") | gsub("&gt;"; ">") | gsub("&quot;"; "") | gsub("&amp;"; "&");
def lines: gsub("\r"; "") | gsub("\\\\[nrt]"; "\n") | split("\n");
# Case, white space, mark-up, quotes, escapes and the signs that begin a line are left out on both sides
def plain: entities | lines | map(sub("^[ \t>+|*#-]+"; "")) | join(" ") | ascii_downcase
  | gsub("[`*\"'\\\\]"; "") | gsub("\\s+"; " ") | sub("^ "; "") | sub("[ .]+$"; "");
def literal: gsub("(?<c>[^A-Za-z0-9_/ ])"; "\\\(.c)");
def says($all; $min): plain | select(length >= $min) as $w | $all | contains($w);
($text | plain) as $all | ($text | entities | gsub("[`*\"'\\\\]"; "") | gsub("\\s+"; " ")) as $raw
| .[] | .id as $id | .session as $by
| (if any(.titles[]?; says($all; 1)) then "a title of \($id)" else empty end),
  (if $code then empty
   elif any(.quotes[]? | (., lines[]); says($all; 15)) then "a quote of \($id)" else empty end),
  (if $code then empty
   elif any(.words[]?; says($all; 40)) then "a sentence of \($id)" else empty end),
  (if any(.places[]?;
      (capture("^(?<p>.+?):(?<a>[0-9]+)(-(?<b>[0-9]+))?$") // {p: ., a: null, b: null}) as $at
      | ($at.p | sub("^\\./"; "")) as $path | ($at.a // "0" | tonumber) as $from | ($at.b // $at.a // "0" | tonumber) as $to
      | (($from > 0) and any($raw | match("(^|[^A-Za-z0-9_.-])" + ($path | split("/") | last | literal) + "(:|#L|,? \\(?(at )?lines? )(?<a>[0-9]+)((-|–| to )L?(?<b>[0-9]+))?"; "gi")
            | (.captures | map({key: (.name // ""), value: .string}) | from_entries);
            (.a | tonumber) <= $to and ((.b // .a) | tonumber) >= $from))
        # The file alone says where to look, unless the diff names it or another run found the point
        or (($code | not) and ($session == "" or $by == "" or $by == $session) and ($changed | index($path) == null)
            and ($raw | test("(^|[^A-Za-z0-9_./-]|[^A-Za-z0-9_.-]\\./)" + ($path | literal) + "($|[^A-Za-z0-9_./-]|\\.($|[^A-Za-z0-9]))")))
    ) then "a place of \($id)" else empty end)
