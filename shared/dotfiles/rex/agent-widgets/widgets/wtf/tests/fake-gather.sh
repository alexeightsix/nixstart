#!/bin/sh
# A stand-in for bin/wtf-gather in tests: same arguments and files, no network.
#   fake-gather.sh list|overview CACHE      copies the fixture list/overview
#   fake-gather.sh ticket CACHE ID          copies fixtures/cache/ACME-142 as ID
# ACME-999 fails at the Linear step, like a ticket Linear doesn't have.
# ACME-133 takes 3 seconds. ACME-555 writes a status file that isn't JSON and
# exits; ACME-556 writes an empty one and exits. Every start appends the job
# name to CACHE/spawns.log.
# Each job reports "running" for about a second first, so tests see progress.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
fx="$here/../fixtures/cache"
cmd=$1 cache=$2 id=${3:-}
mkdir -p "$cache/status"
case $cmd in
  ticket) job="ticket-$id" ;;
  *) job=$cmd ;;
esac
echo "$job" >>"$cache/spawns.log"
st() {
  printf '{"state":"%s","step":"%s","message":"%s","steps":%s,"pid":%s,"started":"2026-12-23T14:00:00Z","finished":null}\n' \
    "$1" "$2" "$3" "$4" $$ >"$cache/status/$job.json.tmp"
  mv "$cache/status/$job.json.tmp" "$cache/status/$job.json"
}
case $cmd in
  list)
    st running linear "listing tickets" '[{"name":"linear","state":"running","note":""}]'
    sleep 1
    cp "$fx/tickets.json" "$cache/tickets.json"
    st done linear "12 tickets" '[{"name":"linear","state":"done","note":"12 tickets"}]' ;;
  overview)
    sleep 0.3
    cp "$fx/overview.json" "$cache/overview.json"
    st done overview ready '[]' ;;
  ticket)
    if [ "$id" = ACME-556 ]; then : >"$cache/status/$job.json"; exit 0; fi
    st running linear "reading $id from Linear" '[{"name":"linear","state":"running","note":""},{"name":"github","state":"waiting","note":""},{"name":"fathom","state":"waiting","note":""},{"name":"brief","state":"waiting","note":""}]'
    if [ "$id" = ACME-555 ]; then sleep 1.5; printf '{"state":' >"$cache/status/$job.json"; exit 0; fi
    if [ "$id" = ACME-133 ]; then sleep 3; else sleep 1; fi
    if [ "$id" = ACME-999 ]; then
      st error linear "Linear didn't return $id" '[{"name":"linear","state":"error","note":"Linear did not return it"}]'
      exit 1
    fi
    mkdir -p "$cache/$id"
    for f in ticket.json github.json meetings.json brief.md brief.json; do
      sed "s/ACME-142/$id/g" "$fx/ACME-142/$f" >"$cache/$id/$f"
    done
    st done brief ready '[{"name":"linear","state":"done","note":"2 comments"},{"name":"github","state":"done","note":"1 PRs"},{"name":"fathom","state":"done","note":"2 meetings"},{"name":"brief","state":"done","note":"sonnet"}]' ;;
esac
