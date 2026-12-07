{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  nodejs_24,
}:
# Cloudflare's official CLI, from its published npm tarball: `dist/` is already
# bundled, so the API commands (billing, zones, workers…) run on Node alone.
# Its npm dependencies (miniflare, workerd) only serve `--local` simulations,
# which this package leaves out; use wrangler or a project-local `cf` for those.
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "cf";
  version = "1.0.0-rc.8";

  # Checked against the registry's published sha512 (`npm view cf dist.integrity`).
  src = fetchurl {
    url = "https://registry.npmjs.org/cf/-/cf-${finalAttrs.version}.tgz";
    hash = "sha256-QqgHJZDn0tTlWIR2bys8Ef5wVqJXpIOqnOBJPHDmofQ=";
  };

  nativeBuildInputs = [ makeWrapper ];
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib/cf" "$out/bin"
    cp -R bin dist package.json "$out/lib/cf/"
    makeWrapper ${lib.getExe nodejs_24} "$out/bin/cf" --add-flags "$out/lib/cf/bin/cf"
    ln -s cf "$out/bin/cloudflare"
    runHook postInstall
  '';

  meta = {
    description = "Cloudflare's official CLI (cf)";
    homepage = "https://developers.cloudflare.com/cf/";
    license = with lib.licenses; [
      mit
      asl20
    ];
    mainProgram = "cf";
    platforms = [
      "aarch64-darwin"
      "x86_64-linux"
    ];
  };
})
