-- Decide which widgets to open for a directory, for scripts/widgets-open.sh.
--
--   rex do -s SESSION scripts/widgets-plan.lua root=REPO dir=DIR [file=PLAN.md]
--
-- Finds every widgets.json under dir (skipping .git, node_modules and the
-- like), resolves each declared widget against the flavors this server
-- offers and the files on disk, and drops widgets already open in the
-- session. With file=, it plans one planner pane for that file instead (a
-- bare PROJECT.md with no widgets.json). Prints one JSON line:
--   {"open":[{flavor,label,split,ratio,options,path,source}],
--    "skipped":[{path,flavor,label,block_id}], "problems":["..."], "plan_files":["..."]}
-- (an empty list may print as {}; widgets-open.sh treats that as []).
package.path = rex.args.root .. "/?.lua;" .. package.path
local P = require("scripts.lib.widgets_plan")

print(rex.json.encode(P.plan{ dir = rex.args.dir, file = rex.args.file, root = rex.args.root, rex = rex.args.rex }))
return nil
