# Keep agents from taking the server down.
#
# On 2026-12-30 one Claude session ran about ten subagents at once, each with its own
# Chrome. One of their processes reached 16G, then the 30G ran out, swap thrashed
# for 35 minutes and the machine had to be reset. Five layers stop that now:
#
#   1. Each Rex pane (a session and every subagent and command under it) gets at most
#      16G. Rex makes a cgroup per pane and is delegated the memory controller, but it
#      sets no limits itself, so rex-pane-limits writes them into each new pane.
#   2. app.slice, where Rex and every Chrome run (Chrome makes its own scope there,
#      outside the pane), gets at most 26G and 22 of the 24 cores. sshd, tailscale,
#      docker and the rest of the system keep the remainder.
#   3. Each subagent of a Claude session gets its own slice, 4G and 4 cores by default:
#      a hook (packages/agent-isolate) runs its Bash commands in app-agent-<id>.slice.
#   4. earlyoom kills the biggest process when memory is nearly gone, before swap
#      thrashes.
#   5. sshd and tailscaled keep memory that is never reclaimed, so there is a way in.
#
# `capped` runs one command with its own limits, for builds, test suites, browsers and
# simulations: the same cgroup limits `docker run --memory --cpus` sets, without an image.
{ pkgs, lib, ... }:
let
  pane = {
    high = "14G"; # reclaimed hard above this
    max = "16G"; # the pane's largest process is killed above this
    swap = "1G";
  };
  capped = pkgs.writeShellApplication {
    name = "capped";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      # capped [-m MEM] [-c CORES] COMMAND...   (defaults: 6G, 4 cores)
      mem=6G
      cores=4
      while getopts m:c: opt; do
        case $opt in
          m) mem=$OPTARG ;;
          c) cores=$OPTARG ;;
          *) echo "usage: capped [-m MEM] [-c CORES] COMMAND..." >&2; exit 2 ;;
        esac
      done
      shift $((OPTIND - 1))
      [ $# -gt 0 ] || { echo "usage: capped [-m MEM] [-c CORES] COMMAND..." >&2; exit 2; }
      exec systemd-run --user --scope --quiet --collect \
        -p MemoryMax="$mem" -p MemorySwapMax=0 -p CPUQuota="$((cores * 100))%" -- "$@"
    '';
  };
  # Gives each Claude Code subagent its own cgroup slice (see the script).
  agent-isolate = pkgs.writeShellApplication {
    name = "agent-isolate";
    runtimeInputs = [ pkgs.jq pkgs.systemd ];
    text = builtins.readFile ../../packages/agent-isolate/agent-isolate.sh;
  };
in
{
  environment.systemPackages = [ capped ];

  environment.etc."claude-code/managed-settings.d/60-agent-isolate.json".text = builtins.toJSON {
    hooks.PreToolUse = [
      {
        matcher = "Bash";
        hooks = [ { type = "command"; command = lib.getExe agent-isolate; } ];
      }
    ];
  };

  systemd.user.slices.app.sliceConfig = {
    MemoryHigh = "24G";
    MemoryMax = "26G";
    MemorySwapMax = "2G";
    CPUQuota = "2200%";
  };

  # The way in. A slice has to reserve what its services do, or theirs has no effect.
  # No OOMScoreAdjust on tailscaled: Tailscale SSH sessions, and all they start, would
  # inherit it. earlyoom avoids both below.
  systemd.slices.system.sliceConfig.MemoryMin = "512M";
  systemd.services.tailscaled.serviceConfig.MemoryMin = "256M";
  systemd.services.sshd.serviceConfig.MemoryMin = "64M";

  # Writes the limits into every Rex pane's cgroup, including ones made later.
  systemd.user.services.rex-pane-limits = {
    description = "Memory limits for each Rex pane";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "server";
    serviceConfig = {
      Restart = "always";
      RestartSec = "5s";
    };
    script = ''
      base=/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/app.slice/rex.service
      while true; do
        for d in "$base"/terminal-*; do
          [ -f "$d/memory.max" ] || continue
          [ "$(cat "$d/memory.max")" = max ] || continue
          echo ${pane.high} > "$d/memory.high"
          echo ${pane.max} > "$d/memory.max"
          echo ${pane.swap} > "$d/memory.swap.max"
        done 2>/dev/null
        sleep 3
      done
    '';
  };

  services.earlyoom = {
    enable = true;
    freeMemThreshold = 4; # percent of RAM left
    freeSwapThreshold = 20;
    extraArgs = [
      "--prefer"
      "^(chrome|chromium|MainThread|node|bun|deno|python3.*|cargo|rustc|ld|vitest)$"
      "--avoid"
      "^(rex|sshd|tailscaled|systemd.*|dockerd|containerd|postgres|\\.claude-wrapped|zsh)$"
    ];
  };
}
