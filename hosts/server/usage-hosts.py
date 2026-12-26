# Lists the Mac and every orb on the tailnet as remote_hosts in agentsview's config, which
# fetches their sessions over SSH. Restarts agentsview only when the list changed. The file
# also holds agentsview's own secrets, so nothing of it is printed.
import json, os, pathlib, subprocess, tomllib
import tomli_w

config = pathlib.Path.home() / ".agentsview/config.toml"
peers = json.loads(subprocess.check_output(["tailscale", "status", "--json"])).get("Peer") or {}
names = {p["DNSName"].split(".")[0] for p in peers.values()}
hosts = sorted(n for n in names if n == "studio" or n.startswith("orb-"))
want = [{"host": h, "transport": "ssh", "interval": "5m"} for h in hosts]

if not config.exists() or tomllib.loads(config.read_text()).get("remote_hosts", []) == want:
    raise SystemExit
systemctl = ["systemctl", "--user"]
subprocess.run([*systemctl, "stop", "agentsview"], check=True)
try:
    data = tomllib.loads(config.read_text())
    data["remote_hosts"] = want
    new = config.with_suffix(".new")
    with os.fdopen(os.open(new, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        f.write(tomli_w.dumps(data))
    new.replace(config)
finally:
    subprocess.run([*systemctl, "start", "agentsview"], check=True)
print("agentsview now fetches from:", ", ".join(hosts))
