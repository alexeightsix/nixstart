# Keeps only quota figures from `agy usage --json`, before anything is written to disk. A container
# survives only if a quota figure (remaining_fraction or used_fraction) is somewhere inside it, so
# account, plan and profile sections are dropped whole. Inside a surviving container, a value
# survives only under a key listed in `keep`. Anything that looks like an email address is blanked
# as a last guard.
def keep: ["name", "display_name", "label", "id", "bucket", "window", "type",
          "remaining_fraction", "used_fraction", "reset_time", "reset_in_seconds"];

def container: type == "object" or type == "array";
def hasq: [.. | objects | select(has("remaining_fraction") or has("used_fraction"))] | length > 0;

def shrink:
  if type == "object" then
    to_entries
    | map(select(if (.value | container) then (.value | hasq) else (.key | IN(keep[])) end)
          | .value |= shrink)
    | from_entries
  elif type == "array" then
    map(select(container and hasq) | shrink)
  else . end;

if ([.. | objects | select(has("remaining_fraction"))] | length) == 0
then error("no quota rows in the agy output")
else
  {
    fetched_at: (now | floor | todate),
    usage: (shrink | walk(if type == "string" then gsub("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+"; "") else . end))
  }
end
