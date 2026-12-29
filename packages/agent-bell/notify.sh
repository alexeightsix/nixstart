# On the machine of the pane: PID ORB FOLDER TITLE ASKS SEPARATOR PLACE. Adds the folder and
# its branch, and prints the notification in the terminal of the process.
pid=$1 orb=$2 folder=$3 title=$4 asks=$5 sep=$6 place=$7
PATH=$PATH:/etc/profiles/per-user/$(id -un)/bin:/run/current-system/sw/bin
tty=$(ps -o tty= -p "$pid" | tr -d ' ')
case $tty in '' | \?*) echo "process $pid has no terminal"; exit 1 ;; esac

where='d=$1
for f in ~/.claude/sessions/*.json; do # in an orb, the Claude that waits knows best
  [ -n "$2" ] && grep -q "\"status\":\"waiting\"" "$f" 2>/dev/null &&
    d=$(sed -n "s/.*\"cwd\":\"\([^\"]*\)\".*/\1/p" "$f")
done
[ -n "$d" ] || exit 0
b=$(git -C "$d" branch --show-current 2>/dev/null)
case $d in "$HOME"*) d="~${d#"$HOME"}" ;; esac
printf "%s" "$d${b:+ ($b)}"'
if [ -n "$orb" ]; then
  at=$(orbs exec "$orb" sh -c "$where" -- "$folder" orb </dev/null 2>/dev/null)
else
  at=$(sh -c "$where" -- "$folder" "" </dev/null)
fi
at=$(printf %s "$at" | tr -d '\000-\037\177')
printf '\033]777;notify;%s;%s\033\\' "$title" "$asks$sep${at:+$at · }$place" >"/dev/$tty"
