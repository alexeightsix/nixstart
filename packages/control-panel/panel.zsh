# Everything the audio panel does, as zsh functions. Compiled into the binary
# (include_str! in src/main.rs) and run with `zsh -c`, so the panel is one
# self-contained program: no aliases, no files in the checkout.
#
# Audio: bt (Blue Matrix), jbl (JBL Go 4), sp (laptop speakers), meet
# (headphone meeting mode), _audio_only (one bluetooth device at a time),
# _audio_bt_off, _audio_status. Video: _video_screen, _video_status.

# First PipeWire node id of media class $1 whose node.name contains $2.
_audio_node() {
  pw-dump 2>/dev/null | jq -r --arg class "$1" --arg want "$2" \
    'first(.[]
       | select(.info.props["media.class"] == $class
                and ((.info.props["node.name"] // "") | contains($want)))
       | .id) // empty'
}

# node.name of node $1 — the spelling target.object wants.
_audio_name() {
  pw-dump 2>/dev/null | jq -r --arg id "$1" \
    'first(.[] | select((.id | tostring) == $id) | .info.props["node.name"]) // empty'
}

# Point every stream of media class $1 at node $2, and print how many.
#
# `wpctl set-default` decides where the *next* stream goes and nothing more:
# the browser tab that has been playing since before the switch stays linked
# to the sink it started on, which is the whole of "I switched and the sound
# didn't move". What moves it is a target.object override on the stream's own
# node — what pavucontrol's "move to" and pactl's move-sink-input write — and
# WirePlumber relinks the instant it changes.
#
# Set and overwritten, never deleted. Deleting the key tears the existing link
# down without building a replacement: the stream goes quiet and stays quiet
# until the application restarts it. So every switch writes it rather than only
# the one that cares about stragglers — each switch replaces the other's
# override, which is what stops a pin made for the speakers from surviving
# into the headphones.
_audio_retarget() {
  local class=$1 target=$2
  local name id moved=0

  name=$(_audio_name "$target")
  if [ -z "$name" ]; then
    echo 0
    return 0
  fi

  for id in $(pw-dump 2>/dev/null | jq -r --arg class "$class" \
    '.[] | select(.info.props["media.class"] == $class) | .id'); do
    pw-metadata "$id" target.object "$name" >/dev/null 2>&1 && moved=$((moved + 1))
  done

  echo "$moved"
}

# First PipeWire node id whose node.name starts with $1. Bluez spells its nodes
# bluez_output.<MAC with underscores>[.N] — the suffix is not stable across
# profiles, so this matches on the prefix rather than the whole name.
_audio_bt_node() {
  pw-dump 2>/dev/null | jq -r --arg p "$1" \
    'first(.[] | select((.info.props["node.name"] // "") | startswith($p)) | .id) // empty'
}

# The two bluetooth devices the panel knows by name.
_AUDIO_HEADPHONES=BC:87:FA:BC:1A:4B # Blue Matrix
_AUDIO_SPEAKER=90:F2:60:F9:86:CC    # JBL Go 4, paired as "JBL 1"

# Switch the bluez card of device $1 to profile $2 (a2dp-sink,
# headset-head-unit, off) and wait until PipeWire reports it active, so the
# caller does not pick up the node of the profile being torn down.
_audio_bt_profile() {
  local mac=$1 want=$2 card i
  card=$(pw-dump 2>/dev/null | jq -r --arg mac "$mac" --arg want "$want" \
    'first(.[] | select(.type == "PipeWire:Interface:Device"
                        and .info.props["api.bluez5.address"] == $mac)
           | "\(.id) \(first(.info.params.EnumProfile[] | select(.name == $want) | .index))") // empty')
  [ -n "$card" ] || return 1
  wpctl set-profile ${=card} || return 1
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sleep 0.5
    [ "$(_audio_bt_active_profile "$mac")" = "$want" ] && return 0
  done
  return 1
}

# Active profile name of the bluez card of device $1, empty when there is none.
_audio_bt_active_profile() {
  pw-dump 2>/dev/null | jq -r --arg mac "$1" \
    'first(.[] | select(.type == "PipeWire:Interface:Device"
                        and .info.props["api.bluez5.address"] == $mac)
           | .info.params.Profile[0].name) // empty'
}

# Disconnect the bluetooth device at $1 ($2 names it) and bring everything that
# was playing over to whichever output WirePlumber falls back to. Without the
# retarget, a stream pinned to the device by `bt` or `jbl` would be left
# pointing at a sink that no longer exists.
_audio_bt_off() {
  local mac=$1 label=$2 node sink i moved
  node=${mac//:/_}
  bluetoothctl disconnect "$mac" >/dev/null 2>&1
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sink=$(wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null | sed -n 's/^ *id \([0-9]*\),.*/\1/p')
    if [ -n "$sink" ] && ! wpctl inspect "$sink" 2>/dev/null | grep -q "bluez_output.$node"; then
      break
    fi
    sleep 0.5
  done
  moved=$(_audio_retarget Stream/Output/Audio "$sink")
  echo "$label off — $moved streams moved to $(wpctl inspect "$sink" 2>/dev/null | sed -n 's/.*node\.description = "\(.*\)"/\1/p')"
}

# Run a connect command (bt, jbl, meet on, ...) that leaves bluetooth device $1
# playing, then drop the other device, so only one is ever on. The new one is
# connected first and the old one dropped after, so the sound never has a gap.
# Prints the command's own last line, which is what the panel shows.
_audio_only() {
  local keep=$1 msg mac name
  shift
  if ! msg=$("$@" 2>&1); then
    echo "$msg" >&2
    return 1
  fi
  for mac name in $_AUDIO_HEADPHONES "Blue Matrix" $_AUDIO_SPEAKER "JBL"; do
    [ "$mac" = "$keep" ] && continue
    bluetoothctl info "$mac" 2>/dev/null | grep -q 'Connected: yes' \
      && _audio_bt_off "$mac" "$name" >/dev/null
  done
  echo "${msg##*$'\n'}"
}

# Output node of a device: headphones, speaker or laptop. Empty when it is not
# there (a bluetooth device that is off has no node).
_audio_out_node() {
  case $1 in
    headphones) _audio_node Audio/Sink "bluez_output.${_AUDIO_HEADPHONES//:/_}" ;;
    speaker) _audio_node Audio/Sink "bluez_output.${_AUDIO_SPEAKER//:/_}" ;;
    laptop) _audio_node Audio/Sink Speaker ;;
  esac
}

# Volume of a device's output in percent, on wpctl's (cubic, perceptual)
# scale; empty when the device has no output right now.
_audio_volume() {
  local id
  id=$(_audio_out_node "$1")
  [ -n "$id" ] || return 0
  wpctl get-volume "$id" 2>/dev/null | awk '{ printf "%d", $2 * 100 + 0.5 }'
}

# _audio_set_volume headphones|speaker|laptop PERCENT
_audio_set_volume() {
  local id
  id=$(_audio_out_node "$1")
  [ -n "$id" ] || { echo "No output for $1 right now" >&2; return 1; }
  wpctl set-volume "$id" "$2%" && echo "Volume $2%"
}

# _audio_mute sound|mic on|off: mute or unmute the current output, or the
# current mic.
_audio_mute() {
  local target
  case $1 in
    sound) target=@DEFAULT_AUDIO_SINK@ ;;
    mic) target=@DEFAULT_AUDIO_SOURCE@ ;;
    *) echo "usage: _audio_mute sound|mic on|off" >&2; return 2 ;;
  esac
  case $2 in
    on) wpctl set-mute "$target" 1 && echo "${(C)1} muted" ;;
    off) wpctl set-mute "$target" 0 && echo "${(C)1} on" ;;
    *) echo "usage: _audio_mute sound|mic on|off" >&2; return 2 ;;
  esac
}

# The laptop's own mic: on makes it the one in use, off mutes it and goes back
# to the headphones' when meeting mode has it on.
_audio_laptop_mic() {
  local id other
  id=$(_audio_node Audio/Source sof_sdw)
  [ -n "$id" ] || { echo "The laptop's mic is not there" >&2; return 1; }
  case $1 in
    on)
      wpctl set-mute "$id" 0 && wpctl set-default "$id" || return 1
      _audio_retarget Stream/Input/Audio "$id" >/dev/null
      echo "Laptop mic on"
      ;;
    off)
      wpctl set-mute "$id" 1 || return 1
      other=$(_audio_node Audio/Source bluez_input)
      if [ -n "$other" ]; then
        wpctl set-default "$other"
        _audio_retarget Stream/Input/Audio "$other" >/dev/null
      fi
      echo "Laptop mic off"
      ;;
    *) echo "usage: _audio_laptop_mic on|off" >&2; return 2 ;;
  esac
}

# What the audio panel shows, one "key value" per line:
#   headphones on|off   speaker on|off   output headphones|speaker|laptop|other
#   meeting on|off   output_name <what is playing>   muted yes|no
#   mic none|on|muted   mic_name <the mic in use>
#   laptop_mic none|on|off (on: in use and not muted)   laptop_volume N
# and for each of headphones and speaker, from bluez: <key>_mac, <key>_alias
# (the name it is listed under), <key>_name (the name the device reports),
# <key>_vendor (from its Bluetooth company ID, when known) and <key>_battery
# (percent, only when the device reports one), <key>_volume (percent, only
# while it has an output).
_audio_status() {
  local key mac info vendor battery sink
  for key mac in headphones $_AUDIO_HEADPHONES speaker $_AUDIO_SPEAKER; do
    info=$(bluetoothctl info "$mac" 2>/dev/null)
    [[ $info == *"Connected: yes"* ]] && echo "$key on" || echo "$key off"
    echo "${key}_mac $mac"
    echo "${key}_alias $(sed -n 's/^[[:space:]]*Alias: //p' <<<"$info")"
    echo "${key}_name $(sed -n 's/^[[:space:]]*Name: //p' <<<"$info")"
    # Bluetooth SIG company IDs; only the makers of devices here.
    vendor=$(sed -n 's/^[[:space:]]*Modalias: bluetooth:v\([0-9A-F]\{4\}\).*/\1/p' <<<"$info")
    case $vendor in
      009E) echo "${key}_vendor Bose" ;;
      0057) echo "${key}_vendor Harman" ;;
    esac
    battery=$(sed -n 's/^[[:space:]]*Battery Percentage: .*(\([0-9]*\))/\1/p' <<<"$info")
    [ -n "$battery" ] && echo "${key}_battery $battery"
  done
  sink=$(wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null | sed -n 's/.*node\.name = "\(.*\)"/\1/p')
  case "$sink" in
    bluez_output.${_AUDIO_HEADPHONES//:/_}*) echo "output headphones" ;;
    bluez_output.${_AUDIO_SPEAKER//:/_}*) echo "output speaker" ;;
    *Speaker*) echo "output laptop" ;;
    *) echo "output other" ;;
  esac
  [ "$(_audio_bt_active_profile "$_AUDIO_HEADPHONES")" = headset-head-unit ] \
    && echo "meeting on" || echo "meeting off"

  local vol
  for key in headphones speaker laptop; do
    vol=$(_audio_volume $key)
    [ -n "$vol" ] && echo "${key}_volume $vol"
  done

  # Mute state of the current output, and of the mic when there is one.
  echo "output_name $(wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null | sed -n 's/.*node\.description = "\(.*\)"/\1/p')"
  [[ $(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null) == *MUTED* ]] && echo "muted yes" || echo "muted no"
  if [[ $(wpctl inspect @DEFAULT_AUDIO_SOURCE@ 2>/dev/null) == *'media.class = "Audio/Source"'* ]]; then
    [[ $(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null) == *MUTED* ]] && echo "mic muted" || echo "mic on"
    case $(wpctl inspect @DEFAULT_AUDIO_SOURCE@ 2>/dev/null | sed -n 's/.*node\.name = "\(.*\)"/\1/p') in
      *sof_sdw*) echo "mic_name the laptop mic" ;;
      bluez_input*) echo "mic_name the headphone mic" ;;
      *) echo "mic_name $(wpctl inspect @DEFAULT_AUDIO_SOURCE@ 2>/dev/null | sed -n 's/.*node\.description = "\(.*\)"/\1/p')" ;;
    esac
  else
    echo "mic none"
  fi
  local own
  own=$(_audio_node Audio/Source sof_sdw)
  if [ -z "$own" ]; then
    echo "laptop_mic none"
  elif [[ $(wpctl get-volume "$own" 2>/dev/null) != *MUTED* \
    && $(wpctl inspect @DEFAULT_AUDIO_SOURCE@ 2>/dev/null) == "id $own,"* ]]; then
    echo "laptop_mic on"
  else
    echo "laptop_mic off"
  fi
}

# Connect the bluetooth audio device at $1 and make it the default output (and
# input, on a profile that has one). $2 is the name every message calls it; $3
# is the "it didn't answer" hint, which is the one line that is really per
# device — a headset lives in a case, a speaker is just out of range.
#
# `bt` and `jbl` are the same sequence past the address, and the retry loops
# are the bulk of it, so the sequence lives here and each is the three facts
# that differ. The panel shows the last line of output, so the result goes
# there, on stdout.
_audio_bt_connect() {
  local mac=$1 label=$2 hint=$3
  local node i sink source
  local moved=0
  node=${mac//:/_}

  # Only reach for sudo when the radio or the service is actually down.
  if [ "$(rfkill list bluetooth -o SOFT -n 2>/dev/null | tr -d ' ')" = blocked ]; then
    sudo rfkill unblock bluetooth || return 1
  fi
  systemctl is-active --quiet bluetooth || sudo systemctl start bluetooth || return 1

  bluetoothctl power on >/dev/null

  # Connect, retrying while the device wakes up.
  if ! bluetoothctl info "$mac" 2>/dev/null | grep -q 'Connected: yes'; then
    for i in 1 2 3 4 5; do
      bluetoothctl connect "$mac" >/dev/null 2>&1 && break
      if [ "$i" = 5 ]; then
        echo "$label didn't connect — $hint" >&2
        return 1
      fi
      sleep 2
    done
  fi

  # PipeWire publishes the bluez nodes a beat after the audio profile lands.
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sink=$(_audio_bt_node "bluez_output.$node")
    [ -n "$sink" ] && break
    sleep 1
  done

  # Connected with the profile "off" (typically after waking from sleep): the
  # card exists but has no node. Pick A2DP on it rather than asking for a toggle.
  if [ -z "$sink" ] && _audio_bt_profile "$mac" a2dp-sink; then
    sink=$(_audio_bt_node "bluez_output.$node")
  fi

  if [ -z "$sink" ]; then
    echo "Linked, but no audio profile — toggle $label off and on" >&2
    return 1
  fi
  wpctl set-default "$sink"

  # What is already playing, which the default does not reach — see
  # _audio_retarget. Here and not only in `sp` because the two directions have
  # to be symmetric: `sp` pins the streams to the speakers on its way out, and
  # a pin that nothing overwrites would leave a freshly connected device with
  # the next sound and nothing that is already running.
  moved=$(_audio_retarget Stream/Output/Audio "$sink")

  # The mic node only exists on a headset profile; A2DP — and every speaker —
  # is output-only. WirePlumber spells the usable one with the MAC's colons
  # (bluez_input.BC:87:…); the underscored bluez_input node beside it is its
  # internal capture, Audio/Source/Internal, which set-default refuses.
  source=$(_audio_node Audio/Source "bluez_input.$mac")
  [ -n "$source" ] || source=$(_audio_node Audio/Source "bluez_input.$node")
  if [ -n "$source" ]; then
    wpctl set-default "$source"
    _audio_retarget Stream/Input/Audio "$source" >/dev/null
    echo "$label connected — default output and input, $moved streams moved"
  else
    echo "$label connected — default output (no mic on this profile), $moved streams moved"
  fi
}

# Connect the Blue Matrix headphones and make them the default output.
bt() {
  _audio_bt_connect $_AUDIO_HEADPHONES "Blue Matrix" \
    "powered on and out of its case?"
}

# Connect the JBL speaker and make it the default output. A speaker has no
# mic, so the default source is left alone and a call keeps its mic.
jbl() {
  _audio_bt_connect $_AUDIO_SPEAKER "JBL Go 4" \
    "powered on and in range?"
}

# Laptop speakers: bluetooth off, the built-in speakers and mic made default.
sp() {
  # Declared once: re-running `local` on a set variable echoes it unless
  # TYPESET_SILENT is on.
  local dev sink radio unmuted
  local moved=0

  # The radio first, so the bluez nodes are gone before anything is pointed at
  # the speakers. The other way round, PipeWire rescues the orphaned streams
  # itself the moment their sink disappears — and "wherever WirePlumber put
  # them" is not the same answer as the one below.
  #
  # `power off` disconnects on its own; the explicit disconnect ahead of it is
  # for the headphones' sake, which otherwise sit waiting on a link that ended
  # underneath them. No sudo anywhere: `bt` needs it to unblock a soft-blocked
  # radio or start the service, turning a running one off is just this session
  # talking to bluetoothd.
  if bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
    for dev in $(bluetoothctl devices Connected 2>/dev/null | cut -d' ' -f2); do
      bluetoothctl disconnect "$dev" >/dev/null 2>&1
    done
    bluetoothctl power off >/dev/null 2>&1
    radio="bluetooth off"
  else
    radio="bluetooth already off"
  fi

  # "Speaker" is the card profile's own name for the internal pair — it is
  # what `wpctl status` prints — and matching on it is what rules out the
  # three HDMI sinks sharing that card as well as anything bluez publishes.
  sink=$(_audio_node Audio/Sink Speaker)
  if [ -z "$sink" ]; then
    echo "No internal speaker sink — SOF firmware missing? (dmesg | grep -i sof)" >&2
    return 1
  fi

  wpctl set-default "$sink"

  # Muted speakers are the other way to have no sound coming out of the
  # speakers, so clearing it belongs to the mode. The volume is left where it
  # was: mute is a state this is here to undo, volume is a preference.
  case "$(wpctl get-volume "$sink" 2>/dev/null)" in
    *MUTED*) unmuted=", unmuted" ;;
    *) unmuted="" ;;
  esac
  wpctl set-mute "$sink" 0

  # The headphones' mic went away with the radio; WirePlumber falls back to the
  # laptop's, muted or not as it was left.

  # The streams that were already running, which the default does not reach.
  moved=$(_audio_retarget Stream/Output/Audio "$sink")

  echo "Laptop speakers — $radio$unmuted, $moved playing streams moved"
}

# Meeting mode for the headphones: `meet on` is the headset profile with its
# mic, which becomes the one in use; `meet off` is A2DP (High Fidelity), which
# has no mic.
meet() {
  local want
  case "${1:-on}" in
    on) want=headset-head-unit ;;
    off) want=a2dp-sink ;;
    *) echo "usage: meet [on|off]" >&2; return 2 ;;
  esac

  if ! bluetoothctl info "$_AUDIO_HEADPHONES" 2>/dev/null | grep -q 'Connected: yes'; then
    bt >/dev/null || return 1
  fi
  if ! _audio_bt_profile "$_AUDIO_HEADPHONES" "$want"; then
    echo "Blue Matrix didn't switch to $want" >&2
    return 1
  fi

  # The output and, on the headset profile, the input as defaults, with what
  # is already playing or recording moved over.
  bt
}

# --- Video: the laptop's own screen while an external monitor is connected ---
#
# display-dock (home/desktop/display/dock.nix) lays the screens out, and keeps
# the laptop panel off while this flag exists; its watcher re-runs it on every
# hotplug, so an xrandr call of our own would be undone. This only flips the
# flag and has it re-apply. Runtime dir, so a reboot always starts lit.
# PANEL_INTERNAL_OUTPUT (eDP-1 and so on) comes from the wrapper; without it
# there is no dock setup and the panel hides its Video section.
_video_flag="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/display-panel-off"

# Name of the connected external output, empty when there is none. Parsed on
# the second field: "disconnected" contains "connected".
_video_external() {
  xrandr --query 2>/dev/null | awk -v panel="$PANEL_INTERNAL_OUTPUT" '
    /^[^ ]/   { out = ($2 == "connected" && $1 != panel) ? $1 : ""; next }
    out != "" { print out; out = "" }'
}

# "external <name>|none" and "screen on|off", for the panel.
_video_status() {
  [ -n "$PANEL_INTERNAL_OUTPUT" ] || return 0
  local ext
  ext=$(_video_external)
  echo "external ${ext:-none}"
  [ -e "$_video_flag" ] && echo "screen off" || echo "screen on"
}

# Laptop screen on or off ($1). Only while docked: with no other screen,
# turning it off would leave nothing lit.
_video_screen() {
  if [ -z "$(_video_external)" ]; then
    echo "No external monitor — keeping the laptop screen on" >&2
    return 1
  fi
  case $1 in
    off) touch "$_video_flag" ;;
    on) rm -f "$_video_flag" ;;
    *) echo "usage: _video_screen on|off" >&2; return 2 ;;
  esac
  display-dock || return 1
  echo "Laptop screen $1"
}

# --- Sticky window ---
#
# One window kept on the laptop screen whatever workspace you switch to — a
# video, say. i3 does the keeping: a floating window with `sticky enable`
# stays on its screen across workspaces. It is marked "sticky" so it can be
# found again and let go; letting go tiles it back where it is.

# The open windows, one "window ID<TAB>CLASS<TAB>TITLE" line each (the panel
# itself left out), and "sticky ID" for the one that is sticky now.
_sticky_status() {
  [ -n "$PANEL_INTERNAL_OUTPUT" ] || return 0
  i3-msg -t get_tree 2>/dev/null | jq -r '
    [recurse(.nodes[]?, .floating_nodes[]?) | select(.window != null)]
    | (.[] | select(.window_properties.class != "control-panel" and .window_properties.class != "i3bar")
           | "window \(.id)\t\(.window_properties.class // "?")\t\(.name // "")"),
      (.[] | select((.marks // []) | index("sticky")) | "sticky \(.id)")'
}

# _sticky_set ID: make window ID the sticky one on the laptop screen, filling
# it; any window that was sticky before is let go first.
_sticky_set() {
  local id=$1 rect
  _sticky_clear >/dev/null
  rect=$(i3-msg -t get_outputs | jq -r --arg o "$PANEL_INTERNAL_OUTPUT" \
    'first(.[] | select(.name == $o and .active) | .rect | "\(.x) \(.y) \(.width) \(.height)") // empty')
  [ -n "$rect" ] || { echo "The laptop screen is off — turn it on first" >&2; return 1; }
  read -r x y w h <<<"$rect"
  i3-msg -q "[con_id=$id] mark --add sticky, floating enable, sticky enable, move container to output $PANEL_INTERNAL_OUTPUT, resize set $w px $h px, move position $x px $y px" \
    || { echo "That window is gone" >&2; return 1; }
  echo "Sticky on the laptop screen: $(i3-msg -t get_tree | jq -r --argjson id "$id" 'first(recurse(.nodes[]?, .floating_nodes[]?) | select(.id == $id) | .window_properties.class) // "window"')"
}

# Let the sticky window go: tiled again, on whatever workspace it is on.
_sticky_clear() {
  i3-msg -q '[con_mark="^sticky$"] sticky disable, floating disable, unmark sticky' 2>/dev/null
  echo "No sticky window"
}

# --- Wallpaper ---
#
# The pick and how it is drawn live in home/desktop/display/wallpaper.nix:
# wallpaper-apply keeps the choice in the state dir (so it sticks), sets it,
# and redraws the weather on top in that wallpaper's colours from
# wallpapers/colors.json.
_wallpaper_status() {
  command -v wallpaper-apply >/dev/null || return 0
  echo "wallpaper $(wallpaper-apply --current)"
}

_wallpaper_set() {
  wallpaper-apply --set "$1"
}

# --- System: rebuild NixOS from the checkout, or roll back ---
#
# The same steps as scripts/apply/apply.sh, minus its terminal output: build as
# this user (root never touches the checkout), then only the switch runs as
# root. Always asks for the password: `sudo -k -A` forgets any cached sudo and
# asks through PANEL_ASKPASS (a graphical prompt), and it runs systemd-run,
# which the NOPASSWD rule for nixos-rebuild does not cover. systemd-run makes
# the switch a system unit, so it finishes even if activation restarts X and
# takes this window with it. PANEL_REPO is the checkout, from the wrapper.
_system_root() {
  SUDO_ASKPASS=$PANEL_ASKPASS sudo -k -A -- systemd-run --quiet --wait --collect \
    --unit="control-panel-system-$(date +%s)" \
    -p Environment=PATH=/run/current-system/sw/bin \
    /bin/sh -c "$1" 2>&1 | tail -n 5
  return ${pipestatus[1]}
}

# What apply.sh does after a switch: pick up the new user units and restart
# what caches store paths.
_system_after() {
  systemctl --user daemon-reload || true
  systemctl --user restart weather-wallpaper.service 2>/dev/null || true
  systemctl --user start display-dock.service display-dock-watch.service 2>/dev/null || true
  systemctl --user try-restart vicinae.service 2>/dev/null || true
  i3-msg restart >/dev/null 2>&1 || true
}

# Build the system from the checkout as this user and print its store path.
_system_build() {
  local repo=$PANEL_REPO out untracked
  # Flakes only see files git knows about. Intent-to-add makes new files
  # visible without staging their contents or anything else.
  untracked=(${(f)"$(git -C "$repo" ls-files --others --exclude-standard)"})
  (( ${#untracked} )) && git -C "$repo" add --intent-to-add -- "${untracked[@]/#/$repo/}"
  out=$(nix build --no-link --print-out-paths \
    "$repo#nixosConfigurations.laptop.config.system.build.toplevel" 2>&1) || {
    echo "Build failed: ${out##*$'\n'}" >&2
    return 1
  }
  echo "$out"
}

# _system_rebuild <switch|test|boot> <update 0|1> <clean 0|1>, the panel's
# sub-toggles, which are the shell aliases' choices (home/shell/aliases.nix):
#   switch   live and the boot default         (rebuild)
#   test     live, boot menu untouched          (rebuild-test)
#   boot     next boot only                     (apply.sh's default)
#   update   move every flake input first       (update, sync-nix)
#   clean    delete generations over 30 days    (sync-nix's last step)
# There is one system, nixosConfigurations.laptop, with home-manager inside
# it, so "the system" is both halves.
_system_rebuild() {
  local mode=$1 update=$2 clean=$3 repo=$PANEL_REPO built root=""
  [ -d "$repo" ] || { echo "No checkout at $repo" >&2; return 1; }
  case $mode in switch|test|boot) ;; *) echo "bad mode: $mode" >&2; return 2 ;; esac

  if [ "$update" = 1 ]; then
    nix flake update --flake "$repo" >/dev/null 2>&1 \
      || { echo "Updating the flake inputs failed" >&2; return 1; }
  fi
  built=$(_system_build) || return 1

  if [ "$built" != "$(readlink -f /run/current-system)" ]; then
    case $mode in
      switch | boot) root="nix-env -p /nix/var/nix/profiles/system --set '$built' && '$built/bin/switch-to-configuration' $mode" ;;
      test) root="'$built/bin/switch-to-configuration' test" ;;
    esac
  fi
  if [ "$clean" = 1 ]; then
    root="${root:+$root && }nix-collect-garbage --delete-older-than 30d >/dev/null"
  fi
  if [ -z "$root" ]; then
    echo "Already running this configuration — nothing to apply"
    return 0
  fi

  _system_root "$root" \
    || { echo "Not applied (password cancelled, or the switch failed)" >&2; return 1; }
  [ "$mode" = boot ] || _system_after
  case $mode in
    switch) echo "Rebuilt — now on generation $(_system_generation)" ;;
    test) echo "Rebuilt for this session — the boot menu is unchanged" ;;
    boot) echo "Built — it applies on the next boot" ;;
  esac
}

# Number of the system profile's current generation.
_system_generation() {
  readlink /nix/var/nix/profiles/system | grep -o '[0-9]\+'
}

# "generation N" and "previous M" (the one Roll back goes to) for the panel.
_system_status() {
  [ -n "$PANEL_REPO" ] || return 0
  local current prev
  current=$(_system_generation)
  prev=$(ls /nix/var/nix/profiles/ | sed -n 's/^system-\([0-9]*\)-link$/\1/p' \
    | sort -n | awk -v c="$current" '$1 < c { p = $1 } END { print p }')
  echo "generation $current"
  echo "previous ${prev:-none}"

}

_system_rollback() {
  _system_root "nix-env -p /nix/var/nix/profiles/system --rollback && /nix/var/nix/profiles/system/bin/switch-to-configuration switch" \
    || { echo "Not rolled back (password cancelled, or the switch failed)" >&2; return 1; }
  _system_after
  echo "Rolled back — now on generation $(_system_generation)"
}

# "uptime SECONDS", "booted <date>", and the battery's health: how much it
# holds now against what it held new, in percent, and its charge cycles.
_machine_status() {
  echo "uptime $(cut -d. -f1 /proc/uptime)"
  echo "booted $(date -d "$(uptime -s)" '+%a %-d %b %H:%M')"
  local bat=/sys/class/power_supply/BAT0 full design
  full=$(cat $bat/energy_full 2>/dev/null || cat $bat/charge_full 2>/dev/null)
  design=$(cat $bat/energy_full_design 2>/dev/null || cat $bat/charge_full_design 2>/dev/null)
  if [ -n "$full" ] && [ -n "$design" ] && [ "$design" -gt 0 ]; then
    echo "battery_health $(( (full * 100 + design / 2) / design ))"
  fi
  [ -r $bat/cycle_count ] && echo "battery_cycles $(cat $bat/cycle_count)"
  # Free and total bytes: the system drive, and /boot, which fills up with
  # kernels and stops a rebuild from installing when it does.
  local free size
  read -r free size < <(df -B1 --output=avail,size / 2>/dev/null | tail -n1)
  [ -n "$size" ] && echo "disk_root $free $size"
  read -r free size < <(df -B1 --output=avail,size /boot 2>/dev/null | tail -n1)
  [ -n "$size" ] && echo "disk_boot $free $size"
  return 0
}

# --- System: easy boot (no LUKS passphrase, no greeter password) ---
#
# See easy-boot.nix in this directory for what it does and what it costs. The
# Nix side is the flag file next to it; this flips the flag, builds, and does
# what cannot live in Nix — the LUKS key slot — in one root step behind one
# password prompt. The order is the safe one each way: on enrolls the key
# before the boot entry that relies on it; off revokes the key only once the
# boot entry without it is in place. If the build fails or the password is
# cancelled, the flag is put back, so it always says what the machine does.
# Both apply from the next startup; the running session is left alone.
_easy_flag() { echo "$PANEL_REPO/packages/control-panel/easy-boot-flag.nix"; }
_easy_on() { grep -qE 'easyBoot\.enable = true;' "$(_easy_flag)"; }
_easy_set() { sed -i -E "s/(easyBoot\.enable = )(true|false);/\1$1;/" "$(_easy_flag)"; }

# "easyboot on|off" for the panel.
_easy_status() {
  [ -f "$(_easy_flag)" ] || return 0
  _easy_on && echo "easyboot on" || echo "easyboot off"
}

_easy_boot() {
  local want=$1 was built root pf=""
  local key=/etc/secrets/initrd/cryptroot.key
  local passfile="${XDG_CONFIG_HOME:-$HOME/.config}/easy-boot/passphrase"
  # The partition under the open mapping; its UUID lives only in
  # hardware-configuration.nix.
  local dev='$(cryptsetup status cryptroot | awk '"'"'$1 == "device:" { print $2 }'"'"')'
  local works="cryptsetup open --test-passphrase --key-file $key \"\$dev\" 2>/dev/null"

  case $want in on | off) ;; *) echo "usage: _easy_boot on|off" >&2; return 2 ;; esac
  [ -f "$(_easy_flag)" ] || { echo "No $(_easy_flag)" >&2; return 1; }
  _easy_on && was=true || was=false

  _easy_set $([ "$want" = on ] && echo true || echo false)
  if ! built=$(_system_build); then
    _easy_set $was
    return 1
  fi

  local boot="nix-env -p /nix/var/nix/profiles/system --set '$built' && '$built/bin/switch-to-configuration' boot"
  if [ "$want" = on ]; then
    # The existing passphrase authorises adding the key. From the saved file
    # when there is one; otherwise asked for here, kept in the runtime dir
    # (this user's, mode 600) only for the root step. printf, not cat: a
    # trailing newline would become part of the passphrase.
    if [ ! -r "$passfile" ]; then
      pf="${XDG_RUNTIME_DIR:-/tmp}/control-panel-luks-$$"
      (umask 077; "$PANEL_ASKPASS" "Disk encryption passphrase" > "$pf") || {
        rm -f "$pf"; _easy_set $was; echo "Cancelled" >&2; return 1
      }
      passfile=$pf
    fi
    root="dev=$dev; [ -b \"\$dev\" ] || exit 1
      install -d -m 700 /etc/secrets/initrd
      [ -f $key ] || (umask 077; head -c 64 /dev/urandom > $key)
      $works || printf '%s' \"\$(cat '$passfile')\" | cryptsetup luksAddKey --key-file=- \"\$dev\" $key
      $works && $boot"
  else
    root="dev=$dev; [ -b \"\$dev\" ] || exit 1
      $boot && { ! $works || cryptsetup luksRemoveKey \"\$dev\" $key; } && rm -f $key"
  fi

  if ! _system_root "$root"; then
    [ -n "$pf" ] && rm -f "$pf"
    _easy_set $was
    echo "Disk encryption not changed (password cancelled, or a step failed)" >&2
    return 1
  fi
  [ -n "$pf" ] && rm -f "$pf"
  if [ "$want" = on ]; then
    echo "Disk encryption off from the next startup — no disk passphrase, no login password"
  else
    echo "Disk encryption on from the next startup — passphrase and login password again"
  fi
}
