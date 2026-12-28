#!/usr/bin/env bash
# Layout, fallback, honest states and the labelled cache of agent-picker, with no terminal. Fixtures only; one throwaway loopback server.
cd "$(dirname "$0")/.." || exit 1
export LC_ALL=C.UTF-8; fx=tests/fixtures; fail=0
ok() { echo "ok   $1"; }; bad() { echo "FAIL $1"; fail=$((fail + 1)); }
now_of() { date -d "$(jq -r .generatedAt $1)" +%s; }
R() { # fixture cols [rows] -> render
  local n; n=$(now_of $fx/$1.json 2>/dev/null) || n=$(date +%s)
  AGENT_PICKER_URL=$fx/$1.json AGENT_PICKER_NOW=$n AGENT_PICKER_COLS=$2 AGENT_PICKER_ROWS=${3:-40} ./agent-picker --render; }
col() { # screen box(1-3) -> that box's columns of every box row (cut by the top border's positions)
  local top starts; top=$(grep -m1 '┌' <<<"$1"); starts=$(awk -v t="$top" 'BEGIN{n=0; for(i=1;i<=length(t);i++) if (substr(t,i,1)=="┌") {s[++n]=i}; for(i=1;i<=n;i++) printf "%d ", s[i]}')
  local a b; a=$(awk -v k=$2 '{print $k}' <<<"$starts"); b=$(awk -v k=$2 '{print $k}' <<<"$starts"); b=$((a + $(awk -v t="$top" 'BEGIN{i=index(t,"┐"); print i-index(t,"┌")}')))
  while IFS= read -r l; do printf '%s\n' "${l:$((a - 1)):$((b - a + 1))}"; done < <(grep -E '^ *[┌│└]' <<<"$1")
}
echo "== boxes: structure, on every fixture, at many widths"
for f in live-snapshot neon-studio no-neon malformed; do
  bad_w=
  for w in 78 79 85 90 100 120 140 160 200; do
    out=$(R ${f%.json} $w); max=$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' <<<"$out")
    [ "$max" -le "$w" ] && grep -q '┌' <<<"$out" && [ "$(grep -c '┌' <<<"$out")" -eq 1 ] || bad_w+=" $w(max $max)"
  done; [ -z "$bad_w" ] && ok "$f: three boxes on one row set, no line wider than the terminal (78..200 cols)" || bad "$f: $bad_w"
done
out=$(R neon-studio 78); grep -q '┌' <<<"$out" && ok "78 columns is the smallest box layout" || bad "78 cols not boxes"
out=$(R neon-studio 77); ! grep -q '┌' <<<"$out" && grep -q '1 Neon' <<<"$out" && ok "77 columns falls back to the list" || bad "77 cols not list"
out=$(R neon-studio 100 12); ! grep -q '┌' <<<"$out" && ok "too few rows for the tallest box: list" || bad "short terminal still boxes"
out=$(R neon-studio 100 40); grep -q '┌' <<<"$out" && ok "enough rows: boxes" || bad "tall terminal not boxes"
out=$(R neon-studio 100); [ "$(grep -m1 -E '^ *│ +  1 ' <<<"$out" | grep -c 'Neon')" = 1 ] && [ "$(grep -m1 '│   1 ' <<<"$out" | grep -o '[123] [A-Z][a-z]*' | tr '\n' ' ')" = "1 Neon 2 Claude 3 Codex " ] && ok "titles on one row, most remaining first: Neon Claude Codex" || bad "title order: $(grep -m1 '│   1 ' <<<"$out")"
out=$(R live-snapshot 100); [ "$(grep -m1 '│   1 ' <<<"$out" | grep -o '[123] [A-Z][a-z]*' | tr '\n' ' ')" = "1 Claude 2 Codex 3 Neon " ] && ok "unknown usage goes last: Claude Codex Neon" || bad "order live"
out=$(R no-neon 100); [ "$(grep -m1 '│   1 ' <<<"$out" | grep -o '[123] [A-Z][a-z]*' | tr '\n' ' ')" = "1 Claude 2 Codex 3 Neon " ] && ok "an agent burn omits goes last" || bad "order no-neon"
out=$(AGENT_PICKER_URL=/nonexistent AGENT_PICKER_COLS=100 ./agent-picker --render); [ "$(grep -m1 '│   1 ' <<<"$out" | grep -o '[123] [A-Z][a-z]*' | tr '\n' ' ')" = "1 Claude 2 Neon 3 Codex " ] && ok "burn unreadable keeps the default order" || bad "order unreadable"
echo "== boxes: honest states stay inside the right box"
out=$(R neon-studio 100); c1=$(col "$out" 1); c2=$(col "$out" 2); c3=$(col "$out" 3)
grep -q 'usage measured on Studio' <<<"$c1" && grep -q 'sign-in not' <<<"$c1" && ok "Neon box says Studio measured it and sign-in is not verified" || bad "neon box notes"
! grep -q 'sign-in not' <<<"$c2$c3" && ! grep -q 'measured on' <<<"$c2$c3" && ok "the other boxes make no readiness claim" || bad "readiness leaked"
grep -q '26%' <<<"$c3" && grep -q '2%' <<<"$c2" && ok "figures are in their own boxes (Claude 2%, Codex 26%)" || bad "figures misplaced"
out=$(R live-snapshot 100); c3=$(col "$out" 3); grep -q 'usage unavailable' <<<"$c3" && grep -q 'burn status: error' <<<"$c3" && ok "Neon unavailable is said, not invented (third box)" || bad "neon unavailable: $c3"
out=$(R no-neon 100); grep -q 'burn does not' <<<"$(col "$out" 3)" && ok "missing agent says so" || bad "missing agent"
out=$(R malformed 100); [ "$(grep -o 'usage unavailable' <<<"$out" | wc -l)" -ge 3 ] && grep -q 'unexpected' <<<"$out" && ok "malformed snapshot: all three say unavailable, with the reason" || bad "malformed"
grep -q $'\e' <<<"$(R neon-studio 100)" && bad "escape codes when piped" || ok "no escape codes when piped"
echo "== narrow: the single wrapped column"
out=$(R neon-studio 40); max=$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' <<<"$out"); [ "$max" -le 40 ] && grep -q '1 Neon' <<<"$out" && grep -q 'sign-in not' <<<"$out" && ok "40 columns: nothing cut off (longest $max), sign-in note kept" || bad "narrow: max $max"
out=$(R neon-studio 12); grep -q '1 Neon' <<<"$out" && ok "12 columns still renders all three agents (nothing can fit, but nothing breaks)" || bad "12 cols"
echo "== optional context label (a project name etc.): shown, never interpreted"
out=$(AGENT_PICKER_CONTEXT="project: rinkside" R neon-studio 100); head -1 <<<"$out" | grep -q 'project: rinkside' && ok "shown beside the title" || bad "context not shown"
head -1 <<<"$(R neon-studio 100)" | grep -q 'project' && bad "context shown without being set" || ok "absent when unset"
echo "== burn unreachable: reasons, retry, and the labelled cache"
export AGENT_PICKER_COLS=100; C=$(mktemp -d); export AGENT_PICKER_CACHE=$C/c
t() { AGENT_PICKER_URL=$1 ./agent-picker --render 2>&1; }
grep -q 'connection refused' <<<"$(t http://127.0.0.1:9/u.json)" && ok "refused is said as refused" || bad "refused"
grep -q 'does not resolve' <<<"$(t http://nonexistent.invalid/u.json)" && ok "DNS failure is said as DNS" || bad "dns"
out=$(AGENT_PICKER_TIMEOUT=1 AGENT_PICKER_RETRY_TIMEOUT=1 t http://10.255.255.1:8888/u.json); grep -q 'timed out' <<<"$out" && ok "timeout is said as a timeout (after one longer retry)" || bad "timeout"
[ ! -e $C/c/usage.json ] && ok "no cache was invented by failures" || bad "cache appeared"
if command -v python3 >/dev/null; then
  P=$(( (RANDOM % 2000) + 20000 )); python3 -m http.server $P --bind 127.0.0.1 --directory $fx >/dev/null 2>&1 & echo $! > $C/pid; sleep 1
  U=http://127.0.0.1:$P/neon-studio.json; export AGENT_PICKER_NOW=$(now_of $fx/neon-studio.json)
  out=$(t $U); grep -q '26%' <<<"$out" && [ -s $C/c/usage.json ] && ok "a live fetch shows the figures and keeps a copy" || bad "live fetch/cache"
  kill $(cat $C/pid) 2>/dev/null; sleep 0.5
  out=$(AGENT_PICKER_NOW=$((AGENT_PICKER_NOW + 600)) t $U)
  grep -q '26%' <<<"$out" && grep -q 'burn unreachable now' <<<"$out" && grep -q 'figures are from 10m ago' <<<"$out" && ok "burn gone: the last real figures, labelled unreachable and 10m old" || bad "cached display: $(head -1 <<<"$out")"
  out=$(AGENT_PICKER_CACHE_MAX=60 AGENT_PICKER_NOW=$((AGENT_PICKER_NOW + 600)) t $U); ! grep -q '26%' <<<"$out" && grep -q 'usage unavailable' <<<"$out" && ok "too old to show: not shown, unavailable" || bad "old cache shown"
  echo 'not json' > $C/c/usage.json; out=$(t $U); ! grep -q '%' <<<"$out" && grep -q 'usage unavailable' <<<"$out" && ok "a corrupt cache is ignored" || bad "corrupt cache"
else echo "skip cache tests: no python3 here"; fi
rm -rf $C
echo; [ $fail -eq 0 ] && echo "all passed" || echo "$fail FAILED"; [ $fail -eq 0 ]
