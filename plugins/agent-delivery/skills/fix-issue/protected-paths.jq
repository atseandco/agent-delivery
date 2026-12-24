# What the maintainer has opened on an issue (protected-paths.sh approved, issue #35). Input: the pages of GitHub's answer.
# $paths: the protected paths to look for; $maintainer: the profile's login.
include "issue-areas";

# GitHub's GraphQL names an App by its slug; its REST API and the profile add "[bot]", which tells it from a person
def login: if . == null then "an unknown login" elif .__typename == "Bot" then .login + "[bot]" else .login end;

# ---- the text that counts: neither a hidden comment, nor a code block, nor a quoted line ------------------------------
def told:
  reduce (gsub("<!--[\\s\\S]*?-->"; "") | split("\n")[]) as $l ({fence: null, out: []};
    ([$l | capture("^[ \t]*(?<f>`{3,}|~{3,})(?<rest>.*)$")] | first) as $m
    | .fence as $open
    | if $open != null then
        if $m != null and ($m.f | startswith($open)) and ($m.rest | test("[^ \t]") | not) then .fence = null else . end
      elif $m != null and ($m.rest | contains("`") | not) then .fence = $m.f
      elif $l | test("^[ \t]*>") then .
      else .out += [$l] end) | .out;
# The lines under "## Scope", up to the next heading of that level
def scope:
  reduce told[] as $l ({in: false, out: []};
    if $l | test("^ {0,3}##?([ \t]|$)") then .in = ($l | test("^ {0,3}##[ \t]+Scope[ \t#]*$"))
    elif .in then .out += [$l] else . end) | .out;
# Without the two forecast lines, nor what goes on from them: a forecast is no permission
def indent: length - (sub("^[ \t]+"; "") | length);
def unforecast:
  reduce .[] as $l ({at: null, blank: false, out: []};
    ($l | test("[^ \t]") | not) as $blank
    | if $l | forecast != null then .at = ($l | indent)
      elif .at == null then .out += [$l]
      elif $blank or ($l | indent) > .at or ((.blank | not) and ($l | test("^[ \t]*([-*+]|[0-9]+[.)]|#+)[ \t]") | not)) then .
      else .at = null | .out += [$l] end
    | .blank = $blank) | .out;

# ---- does a named text, the input, open $path? ------------------------------------------------------------------------
# A file, a directory ("x/" or "x/**"), and in either a <placeholder> for characters of one name. Every other sign stands for
# itself, "*" included. A text that has no letter nor digit besides its placeholders ("**", "/", "<dir>/<file>") opens nothing.
def opens($path):
  sub("/\\*\\*$"; "/")
  | (if endswith("/") then "[^/]" else "\\z" end) as $end
  | (gsub("<[^<>/]+>"; "") | test("[\\p{L}\\p{N}]")) as $says
  | (gsub("(?<c>[\\\\.^$*+?(){}\\[\\]|])"; "\\\(.c)") | gsub("<[^<>/]+>"; "[^/]+")) as $re
  | $says and ($path | test("\\A" + $re + $end));
def names: [.[] | scan("`([^`]+)`")[0]];

# ---- the answer ---------------------------------------------------------------------------------------------------------
def whole: # every page is there, and each field that is read
  type == "array" and length > 0
  and all(.[]; .data.repository.issue | type == "object" and has("author") and has("editor") and has("lastEditedAt") and (.url | type) == "string"
        and (.comments.nodes | type) == "array" and (.comments.pageInfo.hasNextPage | type) == "boolean"
        and all(.comments.nodes[]; type == "object" and has("author") and has("editor") and has("lastEditedAt") and (.url | type) == "string" and (.body | type) == "string"))
  and (.[-1].data.repository.issue.comments.pageInfo.hasNextPage | not);

if whole | not then error("incomplete") else
  .[0].data.repository.issue as $issue
  | [ ($issue | select(.author | login == $maintainer) | . + {how: "scope", names: (.body // "" | gsub("\r"; "") | scope | unforecast | names)}),
      (.[].data.repository.issue.comments.nodes[] | select(.author | login == $maintainer) | .body |= gsub("\r"; "")
        | select(.body | test("\\A(Approved|Approval|Maintainer approval)")) | . + {how: "comment", names: (.body | told | names)}) ]
  | map(. + {sure: (.lastEditedAt == null or (.editor | login) == $maintainer)}) as $all
  | [ $paths[] as $p | [ $all[] | select(any(.names[]; opens($p))) ] as $by | {path: $p, by: ([ $by[] | select(.sure) ] | first), doubt: $by} ] as $found
  | [ $found[] | select(.by == null) ] as $closed
  | if $closed != [] then
      { open: false, text: ([ ($closed[] | "not open: \(.path)"),
          ([ $closed[].doubt[] | "left aside: \(.url), last edited by \(.editor | login), not by the maintainer" ] | unique[]),
          "", "The comment that the maintainer can post on the issue, as it is:", "",
          "Approved (ADR-ORG-009 §4). This issue may change these protected paths:", ($closed[] | "- `\(.path)`") ] | join("\n")) }
    else
      ([ $found[].by | select(.how == "comment") | .url ] | reduce .[] as $u ([]; if index([$u]) then . else . + [$u] end)) as $urls
      | [ (if any($found[]; .by.how == "scope") then "created by the maintainer" else empty end),
          (if $urls == [] then empty else "approved in the maintainer's comment\(if ($urls | length) > 1 then "s" else "" end) \($urls | join(" and "))" end) ] as $how
      | { open: true, text: ([ ($found[] | "open: \(.path) \(.by.url)"), "how: \($how | join(", and "))" ] | join("\n")) }
    end
end
