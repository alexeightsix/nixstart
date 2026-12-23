# Claude Code from nixpkgs, with alsa-lib kept to claude itself.
#
# nixpkgs' wrapper prepends alsa-lib to LD_LIBRARY_PATH (for voice input) and
# exports it, so every process claude starts inherits it. That breaks any child
# built on an older glibc than the one alsa-lib is linked against: a project
# dev shell on an older nixpkgs, such as blockwire's on nixos-26.05 (glibc
# 2.42), runs its Chromium, which loads alsa-lib and dies with
# "GLIBC_2.43 not found".
#
# This is upstream's wrapper with two changes: it saves the caller's
# LD_LIBRARY_PATH and LD_PRELOAD, and it preloads restore-env.c into claude,
# which puts them back once ld.so has read them. claude still gets alsa-lib;
# its children get the caller's environment. PATH is left as upstream sets it:
# ripgrep, bubblewrap and the rest are there for claude's children.
#
# The binary is still upstream's .claude-wrapped, by its store path, so
# nothing is fetched or rebuilt, and the version is the nixpkgs one.
{
  runCommandCC,
  claude-code,
}:

runCommandCC "claude-code-${claude-code.version}"
  {
    inherit (claude-code) version meta;
    passthru.unwrapped = claude-code;
  }
  ''
    mkdir -p $out/bin $out/lib
    preload=$out/lib/claude-restore-env.so
    $CC -shared -fPIC -O2 -Wall -Werror -o $preload ${./restore-env.c}

    upstream=${claude-code}/bin/claude
    exec_line=$(grep -n '^exec -a "$0" "${claude-code}/bin/.claude-wrapped"' $upstream | cut -d: -f1)
    if [ -z "$exec_line" ] || ! grep -q '^export LD_LIBRARY_PATH$' $upstream; then
      echo "claude-code: upstream wrapper changed shape; update packages/claude-code" >&2
      exit 1
    fi

    {
      head -n 1 $upstream
      cat <<'EOF'
    unset NIXSTART_CLAUDE_CALLER_LD_LIBRARY_PATH NIXSTART_CLAUDE_CALLER_LD_PRELOAD NIXSTART_CLAUDE_RESTORE_ENV
    if [ -n "''${LD_LIBRARY_PATH+set}" ]; then export NIXSTART_CLAUDE_CALLER_LD_LIBRARY_PATH="$LD_LIBRARY_PATH"; fi
    if [ -n "''${LD_PRELOAD+set}" ]; then export NIXSTART_CLAUDE_CALLER_LD_PRELOAD="$LD_PRELOAD"; fi
    EOF
      sed -n "2,$((exec_line - 1))p" $upstream
      echo "export LD_PRELOAD=$preload\''${LD_PRELOAD:+:\$LD_PRELOAD}"
      echo "export NIXSTART_CLAUDE_RESTORE_ENV=1"
      sed -n "''${exec_line},\$p" $upstream
    } > $out/bin/claude
    chmod 555 $out/bin/claude
    bash -n $out/bin/claude
  ''
