# A user service that starts and stops with the desktop session. Takes the unit
# and fills in the session parts.
lib:
lib.recursiveUpdate {
  Unit = {
    PartOf = [ "graphical-session.target" ];
    After = [ "graphical-session.target" ];
  };
  Install.WantedBy = [ "graphical-session.target" ];
}
