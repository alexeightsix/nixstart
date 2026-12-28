# The RAM lighting follows the dark in Montreal: off while the sun is up, white
# that fades in through dusk (sun 0° to 12° below the horizon) and is at full
# brightness once it is properly dark, then fades out again before sunrise.
#
# The sun's elevation is worked out here from the clock (NOAA's low-precision
# formulas, about 0.1° off), so nothing depends on the network or a weather API.
# A timer re-runs it every 5 minutes; a step of 5 minutes is about 1/12 of the
# dusk fade at this latitude, so it shifts in small steps.
#
# The hardware: two Kingston Fury DDR5 DIMMs in slots 2 and 4 (DIMMA2, DIMMB2).
# Their lighting controllers answer at 0x61 and 0x63 on the CPU's SMBus (PIIX4
# port 0), beside their SPD5118 hubs at 0x51 and 0x53. Bus numbers move between
# kernels — the old desktop unit's /dev/i2c-10 is a GPU display bus here — so
# the script finds the bus by adapter name and by those two SPD hubs, and
# writes nothing if it cannot.
#
# fury-renegade-rgb writes only to the addresses it is given (0x61 and 0x63
# for -2 -4); even its noop writes, so nothing here probes.
{
  lib,
  pkgs,
  ...
}:
let
  fury = pkgs.callPackage ../../packages/fury-renegade-rgb { };

  ram-rgb = pkgs.writers.writePython3Bin "ram-rgb" { flakeIgnore = [ "E501" ]; } ''
    import datetime
    import math
    import os
    import subprocess
    import sys

    LAT, LON = 45.5017, -73.5673  # Montreal
    FULL_DARK = -12.0  # sun elevation (degrees) at which the lights are full
    FURY = "${lib.getExe fury}"
    ADAPTER = "SMBus PIIX4 adapter port 0"
    STATE = "/run/ram-rgb"


    def sun_elevation(t):
        n = t.timestamp() / 86400 + 2440587.5 - 2451545.0
        mean_long = (280.460 + 0.9856474 * n) % 360
        g = math.radians((357.528 + 0.9856003 * n) % 360)
        lam = math.radians(mean_long + 1.915 * math.sin(g) + 0.020 * math.sin(2 * g))
        eps = math.radians(23.439 - 0.0000004 * n)
        ra = math.atan2(math.cos(eps) * math.sin(lam), math.cos(lam))
        dec = math.asin(math.sin(eps) * math.sin(lam))
        gmst = (18.697374558 + 24.06570982441908 * n) % 24
        ha = math.radians(gmst * 15 + LON) - ra
        lat = math.radians(LAT)
        return math.degrees(math.asin(
            math.sin(lat) * math.sin(dec) + math.cos(lat) * math.cos(dec) * math.cos(ha)))


    def brightness(elev):
        if elev >= 0:
            return 0
        if elev <= FULL_DARK:
            return 100
        return round(100 * elev / FULL_DARK)


    def find_bus():
        found = []
        for name in os.listdir("/sys/bus/i2c/devices"):
            if not name.startswith("i2c-"):
                continue
            n = name[4:]
            try:
                with open(f"/sys/bus/i2c/devices/{name}/name") as f:
                    adapter = f.read().strip()
            except OSError:
                continue
            spd = all(os.path.exists(f"/sys/bus/i2c/devices/{n}-{a}") for a in ("0051", "0053"))
            if adapter.startswith(ADAPTER) and spd:
                found.append(f"/dev/i2c-{n}")
        return found[0] if len(found) == 1 else None


    def fury(bus, *args):
        subprocess.run([FURY, "-b", bus, "-2", "-4", *args], check=True)


    def main():
        elev = sun_elevation(datetime.datetime.now(datetime.timezone.utc))
        level = brightness(elev)
        bus = find_bus()
        if bus is None:
            sys.exit("ram-rgb: the RAM SMBus (PIIX4 port 0 with SPD hubs at 0x51 and 0x53) was not found; writing nothing")
        os.makedirs(STATE, exist_ok=True)
        # Once per boot: solid white, every colour channel full.
        if not os.path.exists(f"{STATE}/white"):
            fury(bus, "colour-brightness", "-r", "100", "-g", "100", "-b", "100")
            fury(bus, "pattern", "-s", "solid", "-r", "255", "-g", "255", "-b", "255")
            open(f"{STATE}/white", "w").close()
        try:
            with open(f"{STATE}/level") as f:
                last = int(f.read())
        except (OSError, ValueError):
            last = None
        if level != last:
            fury(bus, "brightness", "--value", str(level))
            with open(f"{STATE}/level", "w") as f:
                f.write(str(level))
        print(f"ram-rgb: sun {elev:.1f} degrees, brightness {level} on {bus}")


    main()
  '';
in
{
  # /dev/i2c-* for the tool. Not hardware.i2c.enable: no one needs an i2c group.
  boot.kernelModules = [ "i2c-dev" ];

  environment.systemPackages = [ ram-rgb ];

  systemd.services.ram-rgb = {
    description = "RAM lighting: white, following the dark in Montreal";
    after = [ "systemd-modules-load.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe ram-rgb;
    };
  };

  systemd.timers.ram-rgb = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnCalendar = "*:0/5";
      AccuracySec = "30s";
    };
  };
}
