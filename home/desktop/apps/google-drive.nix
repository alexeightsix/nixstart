# Google Drive (the gsenterprise.io work account), streamed read-only with
# rclone inside the Spotlight workspace:
#
#   ~/dev/spotlight/drive/My Drive
#   ~/dev/spotlight/drive/Shared with me
#
# The workspace repo ignores drive/ locally (.git/info/exclude), so git,
# ripgrep and editors don't crawl Drive over the network.
#
# Google makes no Drive client for Linux. rclone mounts Drive as folders:
# nothing is synced down, files are fetched when opened (kept in a capped
# local cache). Docs and Sheets open as .docx and .xlsx exports.
#
# Read-only twice over: the login only asks Google for read access
# (scope drive.readonly), and the mounts are --read-only.
#
# One-time setup, by hand (it opens a browser to log in to Google):
#
#   rclone config
#     n) new remote, name: gdrive, storage: drive
#     client_id / client_secret: leave blank
#     scope: 2 (drive.readonly)
#     log in as alatour@gsenterprise.io
#   systemctl --user start google-drive-my-drive google-drive-shared
#
# Until then the services are skipped (no rclone.conf), so login doesn't fail.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  root = "${config.home.homeDirectory}/dev/spotlight/drive";
  rcloneConfig = "${config.xdg.configHome}/rclone/rclone.conf";

  mount = folder: extraFlags: {
    Unit = {
      Description = "Google Drive: ${folder} (rclone, read-only)";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
      ConditionPathExists = rcloneConfig;
    };
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "notify";
      # fusermount3 is a setuid wrapper on NixOS, outside the store.
      Environment = [ "PATH=/run/wrappers/bin" ];
      ExecStartPre = ''${pkgs.coreutils}/bin/mkdir -p "${root}/${folder}"'';
      ExecStart = lib.concatStringsSep " " (
        [
          "${pkgs.rclone}/bin/rclone mount gdrive:"
          ''"${root}/${folder}"''
          "--read-only"
          "--vfs-cache-mode full"
          "--vfs-cache-max-size 5G"
        ]
        ++ extraFlags
      );
      ExecStop = ''/run/wrappers/bin/fusermount3 -u "${root}/${folder}"'';
      Restart = "on-failure";
      RestartSec = 10;
    };
  };
in
{
  home.packages = [ pkgs.rclone ];

  systemd.user.services.google-drive-my-drive = mount "My Drive" [ ];
  systemd.user.services.google-drive-shared = mount "Shared with me" [ "--drive-shared-with-me" ];
}
