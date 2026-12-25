# playactor: wakes the PS5 and puts it in rest mode, over the home network.
{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchPnpmDeps,
  makeWrapper,
  nodejs,
  pnpm_10,
  pnpmConfigHook,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "playactor";
  version = "0.5.2";

  src = fetchFromGitHub {
    owner = "dhleong";
    repo = "playactor";
    rev = "1f8a4455df3f826962010ab143a6a27c8d9fe49c"; # 0.5.2
    hash = "sha256-qrWIefkB8AtJSbSYaLwWmCHNvIyGzT+tjKxMgvfW0f0=";
  };
  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    fetcherVersion = 3;
    hash = "sha256-NSzRbaGbFVynBHbegyGK9xBN6+xg8h3Rx7m0++ppA7A=";
  };

  # The PS5 shows the code as "1234 5678", and only the part before the space was read.
  postPatch = ''
    substituteInPlace src/credentials/oauth/requester.ts \
      --replace-fail 'await this.io.prompt("Enter PIN here> ")' '(await this.io.prompt("Enter PIN here> ")).replace(/\D/g, "")'
  '';

  nativeBuildInputs = [
    makeWrapper
    nodejs
    pnpm_10
    pnpmConfigHook
  ];

  buildPhase = ''
    runHook preBuild
    pnpm build
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    CI=1 pnpm prune --prod --ignore-scripts
    mkdir -p $out/lib/playactor
    cp -r dist node_modules package.json $out/lib/playactor/
    makeWrapper ${lib.getExe nodejs} $out/bin/playactor --add-flags $out/lib/playactor/dist/cli/index.js
    runHook postInstall
  '';

  meta = {
    description = "Controls PlayStation consoles over the network";
    homepage = "https://github.com/dhleong/playactor";
    license = lib.licenses.isc;
    mainProgram = "playactor";
  };
})
