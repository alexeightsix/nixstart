"""Controls the LG TV over the home network.

tv pair ADDRESS hdmi1   once, with the port this computer is on, if it is plugged
                  in: accept the prompt on the TV with its remote
tv on             turn it on
tv here           turn it on and show this computer, whichever port it is on
tv mac            the same, on the Mac
tv mirror         the same, with the monitor's picture on it (tv mac undoes it)
tv monitor        the Mac stops using it as a screen (tv mac undoes it)
tv off
tv hdmi2          turn it on and switch input (hdmi1 to hdmi4)
tv inputs         what is plugged in where

tv ps5            turn the TV on, show the PS5 (hdmi1) and wake it
tv ps5-on         wake the PS5 only
tv ps5-off        put the PS5 in rest mode
tv ps5-link       once, for these: sign in, then type the PS5's Link Device code

The address and pairing key are in ~/.config/tv.json, never in the repo.
"""
import asyncio, json, os, re, socket, subprocess, sys, time
from pathlib import Path

from aiowebostv import WebOsClient
from aiowebostv.exceptions import WebOsTvError

CONFIG = Path.home() / ".config/tv.json"
HDMI = re.compile("hdmi[1-4]")
PS5_KEY = Path.home() / ".config/playactor/credentials.json"  # from tv ps5-link
PS5 = "%s * HTTP/1.1\n%sdevice-discovery-protocol-version:00030010\n"


def load():
    if not CONFIG.exists():
        sys.exit("Not paired yet. Run: tv pair ADDRESS")
    return json.loads(CONFIG.read_text())


def save(data):
    CONFIG.parent.mkdir(exist_ok=True)
    with os.fdopen(os.open(CONFIG, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(data, f)


def edids():
    """What each screen plugged into this computer says about itself."""
    if sys.platform != "darwin":
        return [f.read_bytes() for f in Path("/sys/class/drm").glob("card*-*/edid")]
    out = subprocess.run(["/usr/sbin/ioreg", "-lw0"], capture_output=True, text=True).stdout
    return [bytes.fromhex(found[: len(found) // 2 * 2])
            for found in set(re.findall(r"00ffffffffffff00[0-9a-f]{240,}", out, re.I))]


def here_input():
    """The port this computer is on: the TV gives each port its own address."""
    for edid in edids():
        at = edid.find(b"\x03\x0c\x00", 128)
        if b"LG TV" in edid[:128] and 0 < at < len(edid) - 3 and 1 <= edid[at + 3] >> 4 <= 4:
            return f"HDMI_{edid[at + 3] >> 4}"
    return None


async def awake(cfg):
    """Connect, waking the TV if it is off."""
    for attempt in range(12):
        tv = WebOsClient(cfg["host"], cfg["key"], connect_timeout=5)
        try:
            await tv.connect()
            if tv.tv_state.is_on:
                return tv
        except (WebOsTvError, OSError, asyncio.TimeoutError):
            pass
        if attempt % 3 == 0:
            await tv.turn_on(cfg["macs"])
        await tv.disconnect()
        await asyncio.sleep(2)
    sys.exit("The TV did not wake up. On the TV, turn on Settings > General > "
             "External Devices > TV On With Mobile > Turn on via Wi-Fi.")


def wake_ps5(seconds=75):
    """Ask until it is awake: it misses the signal while it is going to sleep, and
    takes a while to answer after it."""
    ps5_id, key = next(iter(json.loads(PS5_KEY.read_text()).items()))
    wake = PS5 % ("WAKEUP", "client-type:vr\nauth-type:R\nmodel:w\napp-type:r\n"
                  f"user-credential:{key['user-credential']}\n")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        s.settimeout(1)
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            try:
                s.sendto((PS5 % ("SRCH", "")).encode(), ("255.255.255.255", 9302))
                answer, (address, _) = s.recvfrom(2048)
            except OSError:  # no answer, or no network yet
                time.sleep(1)
                continue
            if f"host-id:{ps5_id}".encode() not in answer:
                continue
            if b" 200 " in answer.split(b"\n")[0]:
                return
            s.sendto(wake.encode(), (address, 9302))
            time.sleep(1)
    sys.exit("The PS5 did not wake up. On it, turn on Settings > System > Power Saving > Features "
             "Available in Rest Mode > Stay Connected to the Internet, and Enable Turning On PS5 from Network.")


async def show(name):
    tv = await awake(load())
    await tv.set_input(name)
    await tv.disconnect()


async def main(args):
    cmd = args[0].lower() if args else ""
    if cmd == "pair" and (len(args) == 2 or len(args) == 3 and HDMI.fullmatch(args[2].lower())):
        tv = WebOsClient(args[1], connect_timeout=60)
        print("Accept the request on the TV with its remote...", flush=True)
        await tv.connect()
        save({"host": args[1], "key": tv.client_key, "macs": list(tv._mac_addresses.values()),
              "input": args[2].lower().replace("hdmi", "HDMI_") if len(args) == 3 else None})
        print("Paired.")
    elif cmd == "ps5-on":
        wake_ps5()
        return
    elif cmd == "ps5":
        if not PS5_KEY.exists():
            await show("HDMI_1")
            sys.exit("To wake the PS5 too, link it: tv ps5-link")
        # Both at once, and the PS5 even if the TV fails.
        waking = asyncio.create_task(asyncio.to_thread(wake_ps5))
        try:
            await show("HDMI_1")
        finally:
            await waking
        return
    elif cmd == "off":
        cfg = load()
        tv = WebOsClient(cfg["host"], cfg["key"], connect_timeout=5)
        await tv.connect()
        await tv.power_off()
    elif cmd in ("on", "here", "mac", "mirror", "inputs") or HDMI.fullmatch(cmd):
        cfg = load()
        here = cmd in ("here", "mac", "mirror")
        port = (here_input() or cfg.get("input")) if here else None
        if here and port in (None, "HDMI_1"):  # HDMI_1 is the PS5's
            sys.exit("Can't tell which TV port this computer is on.")
        tv = await awake(cfg)
        if cmd == "inputs":
            for i in tv.tv_state.inputs.values():
                here = "  <- showing" if i.get("appId") == tv.tv_state.current_app_id else ""
                print(i["id"], i.get("label", ""), "connected" if i.get("connected") else "empty", sep="  ", end=here + "\n")
        else:
            if cmd != "on":
                await tv.set_input(port or cmd.replace("hdmi", "HDMI_"))
    else:
        sys.exit(__doc__)
    await tv.disconnect()


try:
    asyncio.run(main(sys.argv[1:]))
except (WebOsTvError, OSError, asyncio.TimeoutError) as e:
    if sys.platform == "darwin" and "No route to host" in str(e):  # what a blocked app gets
        sys.exit("Can't reach the home network. Allow it for tv in System Settings > "
                 "Privacy & Security > Local Network.")
    sys.exit(f"TV: {type(e).__name__} {e}")
