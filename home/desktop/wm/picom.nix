# picom.
{
  ...
}:
{
  xdg.configFile."picom/picom.conf".text = ''
    vsync = true;
    backend = "glx";

    # Frosted glass behind the drawer (packages/drawer), which draws a
    # translucent background; nothing else is blurred.
    blur-method = "dual_kawase";
    blur-strength = 7;
    blur-background = false;
    rules = (
      { match = "class_g = 'drawer'"; blur-background = true; }
      # Its notification banners (src/drawer/notice.rs).
      { match = "class_g = 'drawer-notice'"; blur-background = true; shadow = false; }
    );
  '';
}
