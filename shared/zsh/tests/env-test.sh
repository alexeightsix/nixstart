#!/usr/bin/env bash
# Tests for shared/zsh/env.zsh: when the shared Claude login (CLAUDE_CODE_OAUTH_TOKEN
# from ~/Creds/env) is exported. Run: bash shared/zsh/tests/env-test.sh
set -u
env_zsh=$(cd "$(dirname "$0")/.." && pwd)/env.zsh
failures=0

# exported HOME_SETUP: prints the token as a fresh zsh sees it after env.zsh.
exported() {
  local home
  home=$(mktemp -d)
  mkdir -p "$home/Creds" "$home/.claude"
  printf 'CLAUDE_CODE_OAUTH_TOKEN=shared-token\n' >"$home/Creds/env"
  [ -n "$1" ] && printf '%s' "$1" >"$home/.claude/.credentials.json"
  env -i HOME="$home" OSTYPE=linux-gnu zsh -fc "source '$env_zsh'; print -r -- \${CLAUDE_CODE_OAUTH_TOKEN-}"
  rm -rf "$home"
}

check() {
  local name=$1 want=$2 got=$3
  if [ "$got" = "$want" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: want '$want', got '$got'"
    failures=$((failures + 1))
  fi
}

check "no credentials file: shared login is used" shared-token "$(exported '')"
check "only MCP logins (mcpOAuth): shared login is still used" shared-token \
  "$(exported '{"mcpOAuth":{"linear|abc":{"serverName":"linear"}}}')"
check "a Claude login of its own: shared login is skipped" "" \
  "$(exported '{"claudeAiOauth":{"accessToken":"x"},"mcpOAuth":{}}')"

[ "$failures" -eq 0 ]
