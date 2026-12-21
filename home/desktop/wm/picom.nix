# picom.
{
  ...
}:
{
  xdg.configFile."picom/picom.conf".text = ''
    vsync = true;
    backend = "glx";

    # Frosted glass behind the control panel's drawer, which draws a
    # translucent background; nothing else is blurred.
    blur-method = "dual_kawase";
    blur-strength = 7;
    blur-background = false;
    rules = (
      # The control panel's drawer mode (packages/control-panel).
      { match = "class_g = 'control-panel'"; blur-background = true; }
    );
  '';
}
