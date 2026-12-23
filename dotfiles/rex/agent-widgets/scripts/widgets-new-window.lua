-- Open one widget as a new window (tab) of the session, for
-- scripts/widgets-open.sh when the session has no window to split.
--   rex do -s SESSION scripts/widgets-new-window.lua flavor=F options=JSON [label=L]
-- Prints the new block ID.
-- rex.args already decodes a JSON object; a string is decoded here.
local options = rex.args.options or {}
if type(options) == "string" then options = rex.json.decode(options) end
local layout = { flavor = rex.args.flavor, options = options }
if rex.args.label and rex.args.label ~= "" then layout.label = tostring(rex.args.label) end
local w, err = rex.session.new_window{ focus = false, layout = rex.layout.block(layout) }
if not w then error("couldn't open a window: " .. tostring(err), 0) end
print(w.block_ids[1])
return nil
