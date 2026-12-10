focused=$(i3-msg -t get_workspaces \
  | jq -r 'first(.[] | select(.focused) | .output) // empty')

# Position of that output in Qt's screen order, and its geometry in root
# coordinates. Both come out of one query so they cannot disagree.
index=""; ox=""; oy=""; ow=""; oh=""
if [ -n "$focused" ]; then
  read -r index ox oy ow oh < <(
    i3-msg -t get_outputs \
      | jq -r --arg o "$focused" '
          [.[] | select(.active)]
            | sort_by([(.primary | not), .rect.x, .rect.y])
            | (map(.name) | index($o)) as $i
            | if $i == null then empty
              else .[$i].rect | "\($i) \(.x) \(.y) \(.width) \(.height)"
              end
        '
  )
fi

# Primary when focus does not resolve to an active output. Anything is
# better than omitting -n, which is what puts the chooser back.
index=${index:-0}

# `getmouselocation --shell` is X=/Y=/SCREEN=/WINDOW= lines. Read rather
# than eval'd: the point is two integers, not four shell assignments.
px=""; py=""
while IFS='=' read -r key value; do
  case "$key" in
    X) px=$value ;;
    Y) py=$value ;;
  esac
done < <(xdotool getmouselocation --shell)

if [ -n "$ow" ] && [ -n "$oh" ] && [ -n "$px" ] && [ -n "$py" ]; then
  if [ "$px" -lt "$ox" ] \
    || [ "$px" -ge "$(( ox + ow ))" ] \
    || [ "$py" -lt "$oy" ] \
    || [ "$py" -ge "$(( oy + oh ))" ]; then
    xdotool mousemove "$(( ox + ow / 2 ))" "$(( oy + oh / 2 ))"
  fi
fi

exec flameshot screen -n "$index" -e
