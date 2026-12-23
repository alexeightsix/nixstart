#!/bin/sh
# Install agent-widgets for your account:
#
#   1. Rex: links this repo to ~/.config/rex/agentwidgets and adds
#      require("agentwidgets.plugins") to ~/.config/rex/init.lua, then reloads Rex.
#   2. Agents: adds Claude Code hooks (SessionStart: scripts/widgets-brief.sh;
#      PostToolUse on Read: scripts/project-hook.sh, the plan session log) and
#      links skills/* into ~/.claude/skills (and ~/.agents/skills if it
#      exists), so Claude Code and other agents learn the widgets and how to
#      build them.
#
#   scripts/install.sh              # both
#   scripts/install.sh --skills     # only the skills
#   scripts/install.sh --rex        # only Rex
#   scripts/install.sh --uninstall  # undo both
#
# Everything is a symlink to this checkout of nixstart, so `git pull` there
# updates it. Run it again at any time; it changes nothing that is already in
# place.
set -eu
. "$(dirname "$0")/lib.sh"

do_rex=1 do_skills=1 uninstall=0
for arg in "$@"; do
  case "$arg" in
    --skills) do_rex=0 ;;
    --rex) do_skills=0 ;;
    --uninstall) uninstall=1 ;;
    -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

REX_CONFIG_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/rex
LINE='require("agentwidgets.plugins")  -- agent-widgets (scripts/install.sh)'

# link TARGET LINK: make LINK a symlink to TARGET, refusing to replace anything else.
link() {
  if [ -L "$2" ] && [ "$(readlink "$2")" = "$1" ]; then
    echo "ok       $2"
  elif [ -e "$2" ] || [ -L "$2" ]; then
    echo "skipped  $2 already exists and isn't a link to this repo" >&2
  else
    mkdir -p "$(dirname "$2")"
    ln -s "$1" "$2"
    echo "linked   $2 -> $1"
  fi
}

unlink_ours() {
  if [ -L "$2" ] && [ "$(readlink "$2")" = "$1" ]; then
    rm "$2"
    echo "removed  $2"
  fi
}

skill_dirs() {
  echo "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills"
  [ -d "$HOME/.agents/skills" ] && echo "$HOME/.agents/skills"
  return 0
}

if [ $do_skills -eq 1 ]; then
  for dest in $(skill_dirs); do
    for skill in "$ROOT"/skills/*/; do
      skill=${skill%/}
      if [ $uninstall -eq 1 ]; then unlink_ours "$skill" "$dest/$(basename "$skill")"
      else link "$skill" "$dest/$(basename "$skill")"; fi
    done
  done

  # Claude Code hooks:
  # - SessionStart: scripts/widgets-brief.sh briefs every session in Rex on the
  #   widgets its server offers, and (through scripts/project-hook.sh) logs
  #   the session beside the repo's plan files and tells it to keep them updated.
  # - PostToolUse on Read: logs the first read of a plan file per session.
  settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"

  # claude_hook EVENT MATCHER COMMAND NAME: add (or with --uninstall remove) one hook.
  claude_hook() {
    if [ $uninstall -eq 1 ]; then
      if [ -f "$settings" ] && jq -e --arg e "$1" --arg c "$3" '[.hooks[$e][]?.hooks[]?.command] | index($c)' "$settings" >/dev/null; then
        jq --arg e "$1" --arg c "$3" '
          .hooks[$e] |= (map(.hooks |= map(select(.command != $c))) | map(select(.hooks | length > 0)))
          | if .hooks[$e] == [] then del(.hooks[$e]) else . end
          | if .hooks == {} then del(.hooks) else . end' "$settings" > "$settings.tmp" && mv "$settings.tmp" "$settings"
        echo "removed  $4 hook from $settings"
      fi
      return
    fi
    [ -f "$settings" ] || { mkdir -p "$(dirname "$settings")"; echo '{}' > "$settings"; }
    if jq -e --arg e "$1" --arg c "$3" '[.hooks[$e][]?.hooks[]?.command] | index($c)' "$settings" >/dev/null; then
      echo "ok       $4 hook in $settings"
    else
      jq --arg e "$1" --arg m "$2" --arg c "$3" '
        .hooks[$e] += [(if $m == "" then {} else {matcher: $m} end) + {hooks: [{type: "command", command: $c, timeout: 10}]}]' \
        "$settings" > "$settings.tmp" && mv "$settings.tmp" "$settings"
      echo "added    $4 hook to $settings"
    fi
  }

  if ! command -v jq >/dev/null 2>&1; then
    echo "skipped  Claude Code hooks: jq not found" >&2
  else
    claude_hook SessionStart "" "$ROOT/scripts/widgets-brief.sh" "widgets brief"
    claude_hook PostToolUse Read "$ROOT/scripts/project-hook.sh read --agent claude" "plan read log"
  fi
fi

if [ $do_rex -eq 1 ]; then
  init="$REX_CONFIG_DIR/init.lua"
  if [ $uninstall -eq 1 ]; then
    unlink_ours "$ROOT" "$REX_CONFIG_DIR/agentwidgets"
    if [ -f "$init" ] && grep -qF "$LINE" "$init"; then
      grep -vF "$LINE" "$init" > "$init.tmp" && mv "$init.tmp" "$init"
      echo "removed  the agent-widgets line from $init"
    fi
  else
    link "$ROOT" "$REX_CONFIG_DIR/agentwidgets"
    if [ -f "$init" ] && grep -qF "$LINE" "$init"; then
      echo "ok       $init"
    else
      mkdir -p "$REX_CONFIG_DIR"
      printf '\n%s\n' "$LINE" >> "$init"
      echo "added    $LINE  to $init"
    fi
  fi
  if command -v "$REX" >/dev/null 2>&1; then
    "$REX" config check >/dev/null && echo "ok       rex config check"
    if "$REX" config reload >/dev/null 2>&1; then
      echo "ok       rex config reload"
    else
      echo "note     rex config reload failed; run it once the Rex server is up" >&2
    fi
    if [ $uninstall -eq 0 ]; then
      # The plugins register a moment after `config reload` returns, so give
      # them a few seconds before deciding the server has none.
      tries=0
      until "$REX" block types 2>/dev/null | grep -q agentwidgets || [ $tries -ge 10 ]; do
        tries=$((tries + 1))
        sleep 0.5
      done
      if "$REX" block types 2>/dev/null | grep -q agentwidgets; then
        echo "ok       widgets are available: $("$REX" block types 2>/dev/null | grep -o 'com\.agentwidgets\.[a-z0-9_.]*' | sort -u | tr '\n' ' ')"
      else
        server=$("$REX" server status 2>/dev/null | sed -n 's/^version: //p')
        echo "note     the Rex server (${server:-not running}) offers no widgets yet. They need Rex 1.1.0-preview.2 or newer;" >&2
        echo "         older servers skip them without errors." >&2
      fi
    fi
  fi
fi
