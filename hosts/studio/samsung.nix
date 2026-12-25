# The server's Samsung SSD (hosts/server/samsung.nix), mounted in Finder as
# /Volumes/samsung: at login, then every 5 minutes if it has dropped (sleep,
# the server restarting, Tailscale reconnecting). It does nothing while the
# server is unreachable.
#
# Once, by hand: Finder > Go > Connect to Server (⌘K), smb://server@server/samsung,
# log in as `server` with its Samba password and tick "Remember this password
# in my keychain". The agent mounts it with that saved login after that.
{ pkgs, ... }:
let
  mountSamsung = pkgs.writeShellScript "mount-samsung" ''
    mount | grep -q 'server/samsung on ' && exit 0
    /usr/bin/nc -z -G 3 server 445 2>/dev/null || exit 0
    /usr/bin/osascript -e 'try' \
      -e 'mount volume "smb://server@server/samsung"' \
      -e 'end try'
  '';
in
{
  launchd.user.agents.mount-samsung.serviceConfig = {
    ProgramArguments = [ "${mountSamsung}" ];
    RunAtLoad = true;
    StartInterval = 300;
    StandardErrorPath = "/tmp/mount-samsung.log";
  };
}
