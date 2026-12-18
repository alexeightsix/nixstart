# The drawer's settings (packages/drawer, src/settings.rs).
#
# Linked, not seeded: the drawer only reads this file, at every start and
# reload, and what it sets wins over what the drawer saved, so this is the
# source of truth. Changes made in its settings page last until the next
# start; copy them here to keep them. Any setting can be left out to keep
# the saved value. `drawer api --settings` prints the file's JSON Schema.
{ ... }:
{
  xdg.configFile."drawer/settings.json".text = builtins.toJSON {
    # Percent of the workspace, 25 to 100.
    width = 82;
    # px, 12 to 24.
    text_size = 16;
    # The background: transparent at `opacity` percent (25 to 95), or opaque.
    transparent = false;
    opacity = 85;
    # The tab bar's edge: top, right, bottom or left; a side bar can fold to marks.
    tab_side = "left";
    tabs_collapsed = false;
    # The todo sidebar: on the left or right, folded or not.
    todo_left = false;
    todo_collapsed = false;
    # px, 180 to 480; its inner edge drags too.
    todo_width = 240;
    # Skills loaded into each new chat's base prompt.
    skills = [
      "drawer"
      "drawer-changes"
    ];
    # The key that mentions another chat in the prompt: > # % & ^ or +.
    agent_key = ">";
    # The voice's language: replies are read in it, spoken commands heard in
    # it (en, fr or it). Dictation hears any language.
    language = "en";
    # Spoken commands: said at the end of a dictation, they run instead of
    # being typed. `run` is a `drawer ctl` action, or "$ " and a shell command.
    # Settings › Voice turns each off, or off for an hour.
    voice_hooks = [
      {
        words = "send now";
        run = "send";
        language = "en";
      }
      {
        words = "clear text";
        run = ''set_prompt ""'';
        language = "en";
      }
    ];
    # The filter chips' order, by message kind.
    filter_order = [
      "agent"
      "thought"
      "user"
      "question"
      "tool"
      "error"
      "changes"
    ];
  };
}
