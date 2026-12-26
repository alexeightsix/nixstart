# One folder for what the language tools download and build. The Orbs of a machine share it
# with each other, and on the server with the server itself: `share` in hosts/orb/config.toml.
folder:
{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.sccache ];

  # Where it isn't shared, an Orb has its own.
  systemd.tmpfiles.rules = [ "d ${folder} 0755 server users -" ];

  # Only for server: root's files in there would lock server out.
  environment.extraInit = ''
    if [ "$(id -un)" = server ]; then
      export CARGO_HOME=${folder}/cargo
      export RUSTC_WRAPPER=${pkgs.sccache}/bin/sccache SCCACHE_DIR=${folder}/sccache SCCACHE_CACHE_SIZE=20G
      export GOMODCACHE=${folder}/go/mod GOCACHE=${folder}/go/build
      export npm_config_cache=${folder}/npm npm_config_store_dir=${folder}/pnpm
      export YARN_CACHE_FOLDER=${folder}/yarn BUN_INSTALL_CACHE_DIR=${folder}/bun
      export UV_CACHE_DIR=${folder}/uv PIP_CACHE_DIR=${folder}/pip
      export COMPOSER_CACHE_DIR=${folder}/composer PLAYWRIGHT_BROWSERS_PATH=${folder}/playwright
    fi
  '';
}
