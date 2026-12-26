# Opens the tabs and panes that a rex.yaml describes, in the style of a Docker Compose file.
# What is open already stays as it is, so run it again to get back what was closed.
#
#   rex-up [-f FILE] [SERVICE...]     opens them all, or only those and what they depend on
#   rex-up [-f FILE] --dry-run        prints the rex commands
#
# FILE is ./rex.yaml, else ~/.config/rex/rex.yaml:
#
#   name: work                  # the Rex session; default: the name of the file's folder
#   services:
#     agent:                    # a tab
#       command: agentvim claude
#       working_dir: ~/dev/app
#     logs:                     # a pane beside another
#       command: docker compose logs -f
#       depends_on: [agent]
#       split: below            # right, left, above or below the first of depends_on
#       size: 30                # percent
#     server:
#       host: server            # on another machine: a label of `rex hosts`
#       command: [htop, -d, "10"]
#       environment: { TERM_THEME: dark }
file='' dry='' only=()
die() { echo "rex-up: $*" >&2; exit 1; }
while [[ $# -gt 0 ]]; do
  case $1 in
  -f | --file) file=${2:?-f needs a file}; shift ;;
  -n | --dry-run) dry=1 ;;
  -h | --help) echo "usage: rex-up [-f FILE] [--dry-run] [SERVICE...]"; exit 0 ;;
  -*) die "no option $1" ;;
  *) only+=("$1") ;;
  esac
  shift
done
if [[ -z $file ]]; then
  file=rex.yaml
  [[ -f $file ]] || file=${XDG_CONFIG_HOME:-$HOME/.config}/rex/rex.yaml
fi
[[ -f $file ]] || die "there is no $file"
folder=$(cd "$(dirname "$file")" && pwd)

# Checked and put in order as one step, so a mistake opens nothing.
plan=$(yq -o=json '.' "$file" | jq -c --arg folder "$folder" --arg home "$HOME" '
  def bad(m): error("\(m)");
  def list: if . == null then [] elif type == "array" then . elif type == "object" then keys_unsorted else [.] end;
  def known(names; where): (keys_unsorted - names) as $x
    | if $x == [] then . else bad("\(where): unknown key \($x[0])") end;
  known(["name", "services", "version"]; "top level")
  | (.name // ($folder | split("/") | last)) as $name
  | (.services // {}) as $all
  | if ($all | length) == 0 then bad("services is empty") else . end
  | ($ARGS.positional - ($all | keys)) as $missing
  | if $missing != [] then bad("no service \($missing[0])") else . end
  | ($all | with_entries(.key as $k | .value |= ((. // {})
      | known(["command", "working_dir", "environment", "depends_on", "host", "split", "size"]; $k)
      | .depends_on |= list
      | ((.depends_on - ($all | keys)) as $m | if $m != [] then bad("\($k): depends_on names no service: \($m[0])") else . end)
      | if .split and (.depends_on == []) then bad("\($k): split needs depends_on, the pane to split") else . end
      | if .split and ([.split] - ["right", "left", "above", "below"] != []) then bad("\($k): split is right, left, above or below") else . end
      ))) as $s
  # Those before that they depend on.
  | def visit($k; $path): if any(.[]; . == $k) then . elif any($path[]; . == $k) then bad("\($k) depends on itself")
      else reduce $s[$k].depends_on[] as $d (.; visit($d; $path + [$k])) + [$k] end;
  (reduce (if ($ARGS.positional | length) > 0 then $ARGS.positional else ($s | keys_unsorted) end)[] as $k ([]; visit($k; []))) as $order
  | { name: $name, services: [ $order[] as $k | $s[$k] | .host as $host | {
      name: $k, host, split, on: .depends_on[0],
      size: (.size // 50 | tostring | rtrimstr("%")),
      # A folder of another machine is for that machine to find.
      cwd: (.working_dir // (if .host then null else $folder end)
        | if . == null then null
          elif $host then (if . == "~" or startswith("~/") then null else . end)
          elif . == "~" or startswith("~/") then $home + .[1:]
          elif startswith("/") then . else "\($folder)/\(.)" end),
      env: (.environment // {} | if type == "array" then . else to_entries | map("\(.key)=\(.value)") end),
      # As Compose does it: a list is run as it is; a line goes through a shell.
      argv: ((.command | if . == null then [] elif type == "array" then map(tostring) else ["sh", "-c", .] end) as $run
        | (.working_dir // "") as $dir
        # Only a shell over there knows its home.
        | if $host and ($dir | startswith("~/")) then
            ["sh", "-c", "cd ~/\($dir[2:] | @sh) && exec \"$@\"", "sh"]
              + (if $run == [] then ["sh", "-c", "exec \"$SHELL\" -l"] else $run end)
          else $run end) } ] }
' --args -- "${only[@]}" 2>&1) || die "$file: ${plan#jq: error (at <stdin>:*): }"

name=$(jq -r .name <<<"$plan")
session=$(rex session list --json | jq -r --arg n "$name" '[.sessions[] | select(.label == $n)][0].session_id // ""')
declare -A block=()
if [[ -n $session ]]; then
  while IFS=$'\t' read -r label id; do block[$label]=$id; done < <(
    rex api call session.list_blocks "$(jq -n --arg s "$session" '{session_id: $s}')" |
      jq -r '(.blocks // .)[] | [.label, .block_id // .id] | @tsv')
fi

failed=0
while read -r s; do
  field() { jq -r "$1 // \"\"" <<<"$s"; }
  service=$(field .name) host=$(field .host) split=$(field .split) cwd=$(field .cwd)
  if [[ -n ${block[$service]:-} ]]; then
    echo "$service: open"
    continue
  fi
  options=(--json)
  [[ -z $host ]] || options+=(--host "$host")
  [[ -z $cwd ]] || options+=(--cwd "$cwd")
  while read -r e; do [[ -z $e ]] || options+=(--env "$e"); done < <(jq -r '.env[]' <<<"$s")
  argv=()
  while IFS= read -r -d '' a; do argv+=("$a"); done < <(jq -j '.argv[] | ., "\u0000"' <<<"$s")
  if [[ -n $split ]]; then
    on=$(field .on)
    [[ -n ${block[$on]:-} || -n $dry ]] || { echo "$service: $on isn't open" >&2; failed=1; continue; }
    command=(rex split -s "${session:-NEW}" -b "${block[$on]:-$on}" --split "$split" --ratio "$(field .size)" --label "$service" --focus=false)
  elif [[ -z $session ]]; then
    command=(rex new "$name" --window "$service")
  else
    command=(rex window new "$service" -s "$session" --focus=false)
  fi
  command+=("${options[@]}")
  [[ ${#argv[@]} -eq 0 ]] || command+=(-- "${argv[@]}")
  if [[ -n $dry ]]; then
    printf '%q ' "${command[@]}"; echo
    [[ -n $session ]] || session=NEW
    continue
  fi
  if ! made=$("${command[@]}" 2>&1); then
    echo "$service: $made" >&2
    failed=1
    continue
  fi
  session=${session:-$(jq -r .session_id <<<"$made")}
  id=$(jq -r '(.block_ids // .initial_windows[0].block_ids)[0]' <<<"$made")
  block[$service]=$id
  # Panes are found again by their label, which a tab's block doesn't get by itself.
  [[ -n $split ]] || rex api call session.set_block_label \
    "$(jq -n --arg s "$session" --arg b "$id" --arg l "$service" '{session_id: $s, block_id: $b, label: $l}')" >/dev/null || failed=1
  echo "$service: opened"
done < <(jq -c '.services[]' <<<"$plan")
exit $failed
