# agentsview (kenn-io/agentsview): browses, searches and costs the sessions of
# every coding agent on the machine, with a web UI. Upstream serves it on
# 127.0.0.1:8080; here it is 8090 (home/dev/agents.nix, hosts/server/usage-tools.nix),
# because something else holds 8080 on the server.
#
# Upstream's prebuilt Linux binary, not a buildGoModule source build, because
# the web UI would be missing. The Go binary embeds the compiled frontend from
# internal/web/dist (`//go:embed all:dist all:fallback`), which the source
# tree does not contain: it is produced by `bun --bun vp build` from
# frontend/bun.lock. nixpkgs has no fetcher for bun lockfiles. A Go-only build
# compiles fine but serves only the tracked "backend-only" fallback page. The
# release binary is built by upstream's CI with the frontend embedded.
#
# It is a cgo binary (mattn/go-sqlite3, statically bundled) that links only
# glibc, so autoPatchelf pointing it at this system's loader is all it needs.
#
# To update: the version, and the sha256 GitHub lists for the linux_amd64
# tarball:
#   gh release view v<v> -R kenn-io/agentsview --json assets \
#     -q '.assets[] | select(.name|endswith("linux_amd64.tar.gz")) | .digest'
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "agentsview";
  version = "0.53.0";

  src = fetchurl {
    url = "https://github.com/kenn-io/agentsview/releases/download/v${finalAttrs.version}/agentsview_${finalAttrs.version}_linux_amd64.tar.gz";
    hash = "sha256:875b6d56302733ed0360ab4a1bf08f61bd3133423f61fd713331d77e977bffc6";
  };

  sourceRoot = ".";
  nativeBuildInputs = [ autoPatchelfHook ];

  installPhase = ''
    runHook preInstall
    install -Dm755 agentsview $out/bin/agentsview
    runHook postInstall
  '';

  meta = {
    description = "Browse, search and cost coding-agent sessions (web UI and CLI), upstream's binary";
    homepage = "https://github.com/kenn-io/agentsview";
    license = lib.licenses.mit;
    mainProgram = "agentsview";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
