{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  # Official standalone release: a Node SEA launcher plus its dist/ tree, so
  # no Node build. dontFixup keeps the signed Mach-O intact on Darwin; on
  # Linux the glibc build runs as is on the non-NixOS Home Manager hosts.
  sourceFor =
    system: version:
    {
      aarch64-darwin = {
        url = "https://github.com/pnpm/pnpm/releases/download/v${version}/pnpm-darwin-arm64.tar.gz";
        hash = "sha256-UrsxS/DUiSj8FRJszOQqoZknXikBi+8RKgSuis3KrxQ=";
      };
      x86_64-linux = {
        url = "https://github.com/pnpm/pnpm/releases/download/v${version}/pnpm-linux-x64.tar.gz";
        hash = "sha256-tRXinyrBrcD75jFzQUpmgoJ7r/JPF+etNHaCG97yNqw=";
      };
    }
    .${system} or (throw "Unsupported platform for pnpm: ${system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "pnpm";
  version = "12.23.0";

  src = fetchurl (sourceFor stdenvNoCC.hostPlatform.system finalAttrs.version);
  sourceRoot = ".";
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/libexec/pnpm" "$out/bin"
    cp -a pnpm dist "$out/libexec/pnpm/"
    ln -s "$out/libexec/pnpm/pnpm" "$out/bin/pnpm"
    runHook postInstall
  '';

  meta = {
    description = "Fast, disk space efficient package manager (official standalone release)";
    homepage = "https://pnpm.io";
    license = lib.licenses.mit;
    mainProgram = "pnpm";
    platforms = [
      "aarch64-darwin"
      "x86_64-linux"
    ];
  };
})
