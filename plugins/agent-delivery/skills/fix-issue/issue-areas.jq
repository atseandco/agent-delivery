# The model-free reading of issue-areas.sh: the two lines of a body, the overlap of two patterns, who waits for whom.

def form: "written \"- Code areas (forecast): `path`, `glob/**`, `path` (new)\" and \"- Shared resources (forecast): name, name\", each on one line, or \"none\"";

# Does this line begin as one of the two does, well written or not? The match, or null (protected-paths.jq reads it too)
def forecast: [match("^[ \t]*([-*+][ \t]+)?[*_]*(code areas?|shared resources?)[*_ ]*([(]forecast[)])?[*_ ]*:"; "i")] | first;

# The lines that begin as one of the two does, well written or not, outside code blocks: [{key, text, section}]
def stated:
  reduce (split("\n")[] | rtrimstr("\r")) as $l ({code: false, section: "", out: []};
    if $l | startswith("```") then .code |= not
    elif .code then .
    elif $l | test("^## ") then .section = ($l | sub("^## +"; "") | sub("[ \t]+$"; ""))
    else ($l | forecast) as $m
      | if $m == null then . else .section as $s
          | .out += [{key: ($m.captures[1].string | if test("^code"; "i") then "areas" else "resources" end), text: $l, section: $s}] end
    end) | .out;

def begin($k): if $k == "areas" then "- Code areas (forecast): " else "- Shared resources (forecast): " end;

def path_problem:
  if test("^/|^~") or (split("/") | any(. == ".." or . == "." or . == "")) then "`\(.)` is not a path from the root of the repository"
  elif test("[?{}\\\\]|^!") then "`\(.)` is not a glob of the profile: it knows only **, **/, /** and *"
  else empty end;

# A body -> {stated: true when it has at least one of the lines, areas: [{path, new}], resources: [name], problems: [text],
#            wrong: {areas, resources}: whether the problems are those of that line}
def parsed:
  (. // "" | stated) as $all
  | reduce ("areas", "resources") as $k ({stated: ($all | length > 0), areas: [], resources: [], problems: [], wrong: {}};
      (.problems | length) as $before
      | [$all[] | select(.key == $k)] as $mine
      | if ($mine | length) == 0 then .problems += ["no line \"\(begin($k))...\" in ## Scope"]
        elif ($mine | length) > 1 then .problems += ["the line \"\(begin($k))...\" is there twice"]
        elif $mine[0].section != "Scope" then .problems += ["the line \"\(begin($k))...\" is outside ## Scope"]
        elif $mine[0].text | startswith(begin($k)) | not then .problems += ["\"\($mine[0].text)\" is not \(form)"]
        else ($mine[0].text | ltrimstr(begin($k)) | sub("[ \t]+$"; "")) as $v
          | if $v == "none" then .
            elif $k == "areas" then
              if $v | test("^`[^`]+`( [(]new[)])?(, `[^`]+`( [(]new[)])?)*$") | not then .problems += ["\"\($mine[0].text)\" is not \(form)"]
              else .areas = ([$v | match("`([^`]+)`( [(]new[)])?"; "g") | {path: (.captures[0].string | if endswith("/") then . + "**" else . end), new: (.captures[1].string != null)}] | unique_by(.path))
                | .problems += [.areas[].path | path_problem] end
            elif $v | test("^[a-z0-9]+(-[a-z0-9]+)*(, [a-z0-9]+(-[a-z0-9]+)*)*$") | not then .problems += ["\"\($mine[0].text)\" is not \(form)"]
            else .resources = ($v | split(", ") | unique)
              | if (.resources | index("none")) != null then .problems += ["\"none\" stands beside a resource"] else . end
            end
        end
      | .wrong[$k] = ((.problems | length) > $before));

# ---- patterns, as profile.sh reads them: is there a path that both match? The path of a
# directory is also all that is below it: $dirs holds those paths.
def chars($a; $b): # two segments, as lists of characters, "*" being any run of them
  if ($a | length) == 0 then all($b[]; . == "*")
  elif ($b | length) == 0 then all($a[]; . == "*")
  elif $a[0] == "*" then chars($a[1:]; $b) or chars($a; $b[1:])
  elif $b[0] == "*" then chars($a; $b[1:]) or chars($a[1:]; $b)
  else $a[0] == $b[0] and chars($a[1:]; $b[1:]) end;
def segment($a; $b):
  if $a == $b then true
  elif ($a | contains("*") | not) and ($b | contains("*") | not) then false
  else chars($a | split(""); $b | split("")) end;
def segments($a; $b): # "**" is any number of segments
  if ($a | length) == 0 then all($b[]; . == "**")
  elif ($b | length) == 0 then all($a[]; . == "**")
  elif $a[0] == "**" then segments($a[1:]; $b) or segments($a; $b[1:])
  elif $b[0] == "**" then segments($a; $b[1:]) or segments($a[1:]; $b)
  else segment($a[0]; $b[0]) and segments($a[1:]; $b[1:]) end;
def forms($dirs): split("/") as $s
  | if $dirs[.] then $s, $s + ["**", "*"]
    elif $s[-1] == "**" then $s + ["*"]
    else $s end;
def meet($a; $b; $dirs): any(($a | forms($dirs)) as $x | ($b | forms($dirs)) as $y | segments($x; $y); .);
def covers($area; $resource; $dirs): any(($area | forms($dirs)) as $x | ($resource | forms({})) as $y | segments($x; $y); .);

# ---- dependencies: {<id>: [<id> it waits for]} -> the ids that $id waits for, directly or through others
def awaited($waits; $id):
  def go($seen; $next): if ($next | length) == 0 then $seen
    else ([$next[] | $waits[.] // [] | .[]] | unique | . - $seen) as $n | go($seen + $n; $n) end;
  go([]; [$id]);
