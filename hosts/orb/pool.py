"""Shares the Orbs' pool between them, from the Mac: every few seconds each running
machine's limits are set to what the others leave free. config.sh has the sizes.

CPU: all of them together get live_cpu cores while Ableton Live is open, cpu otherwise.
Memory: a machine that takes too much runs out by itself, instead of taking the others down.
launchd runs this: hosts/macmini/orb.nix. A lock keeps it to one at a time.
"""
import fcntl, json, math, os, re, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ORB = "/opt/homebrew/bin/orb"
EVERY = 5  # seconds
SPARE = 512  # MiB that no machine is offered
USAGE = (
    "cut -d' ' -f1 /proc/uptime; awk '/^usage_usec/{print $2}' /sys/fs/cgroup/cpu.stat;"
    " cat /sys/fs/cgroup/memory.current; awk '/^inactive_file/{print $2}' /sys/fs/cgroup/memory.stat"
)


def run(*args):
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return None
    return r.stdout if r.returncode == 0 else None


def settings():
    text = open(os.path.join(HERE, "config.sh")).read()
    return {k: int(v) for k, v in re.findall(r"^(\w+)=(\d+)", text, re.M)}


def limits(used, cores, memory):
    """used: {name: (cores in use, MiB in use)} -> {name: (cores, MiB or 0 for no limit)}"""
    out = {}
    busy = sum(c > 0.5 for c, _ in used.values())
    free = memory - SPARE - sum(m for _, m in used.values())
    for name, (c, m) in used.items():
        others = sum(x for n, (x, _) in used.items() if n != name)
        share = cores / max(1, busy + (c <= 0.5))  # an idle one gets its share when it wakes
        cpu = max(1, math.floor(max(share, cores - others) + 0.25))
        mem = 0 if len(used) == 1 else int(m + max(free, SPARE)) // 256 * 256
        out[name] = (min(cpu, cores), mem)
    return out


def main():
    lock = open(os.path.join(tempfile.gettempdir(), "orb-pool.lock"), "w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    last, current = {}, {}
    while True:
        time.sleep(EVERY)
        if (run(ORB, "status") or "").strip() != "Running":  # asking for the list would start it
            last, current = {}, {}
            continue
        want = settings()
        used, seen = {}, {}
        for m in json.loads(run(ORB, "list", "-f", "json") or "[]"):
            if m["state"] != "running":
                continue
            text = run(ORB, "-m", m["name"], "-u", "root", "-w", "/", "bash", "-c", USAGE)
            if not text or len(text.split()) != 4:
                continue
            up, cpu, mem, cache = map(float, text.split())
            key = m["id"]
            seen[key] = (up, cpu)
            up0, cpu0 = last.get(key, (0, 0))
            cores = (cpu - cpu0) / 1e6 / (up - up0) if key in last and up > up0 else 0
            used[m["name"]] = (cores, (mem - cache) / 2**20)
        last = seen
        live = run("/usr/bin/pgrep", "-x", "Live") is not None
        for name, new in limits(used, want["live_cpu" if live else "cpu"], want["memory"]).items():
            old = current.get(name, (None, None))
            if new[0] != old[0]:
                run(ORB, "config", "set", f"machine.{name}.cpu", str(new[0]))
            if old[1] is None or abs(new[1] - old[1]) > 256:
                run(ORB, "config", "set", f"machine.{name}.memory_mib", str(new[1]))
            else:
                new = (new[0], old[1])
            if new != old:
                print(name, f"{new[0]} cores,", f"{new[1]} MiB" if new[1] else "all memory", flush=True)
            current[name] = new
        current = {n: v for n, v in current.items() if n in used}


if __name__ == "__main__":
    main()
