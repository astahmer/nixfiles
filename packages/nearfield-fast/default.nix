{
  lib,
  stdenv,
  fetchurl,
  makeWrapper,
  python312,
  unzip,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "nearfield-fast";
  version = "2.3.1";

  # Same pinned model/implementation and prebuilt arm64 wheels tested on macOS.
  src = fetchurl {
    url = "https://codeload.github.com/Ground-State-Foundry/nearfield/tar.gz/62199e2227ca235fd422fd01d6e88a5dd8cb2e6f";
    name = "nearfield-${finalAttrs.version}.tar.gz";
    sha256 = "37d11f729d099010f16b5e15ca22cefab46fef0cba3c8c7f1a5efde8f499fb2d";
  };

  nativeBuildInputs = [ makeWrapper unzip ];
  strictDeps = true;
  dontFixup = true; # Preserve the signatures and install names of binary wheels.
  wheels = map fetchurl (builtins.fromJSON (builtins.readFile ./wheels.json));

  buildPhase = ''
    runHook preBuild
    $CC -fobjc-arc -framework AppKit -framework AVFoundation ${./App.m} -o NearfieldFast
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    site="$out/lib/nearfield-fast/site-packages"
    app="$out/Applications/Nearfield Fast.app/Contents"
    mkdir -p "$site" "$app/MacOS" "$app/Resources" "$out/libexec"
    for wheel in $wheels; do
      unzip -q "$wheel" -d "$site"
    done
    cp -R src/nearfield "$site/"
    cp LICENSE "$out/lib/nearfield-fast/LICENSE"
    install -m755 NearfieldFast "$app/MacOS/NearfieldFast"
    cp ${./Info.plist} "$app/Info.plist"
    makeWrapper ${lib.getExe python312} "$out/libexec/nearfield-fast-engine" \
      --set PYTHONPATH "$site" \
      --set PYTHONNOUSERSITE 1 \
      --set PYTHONDONTWRITEBYTECODE 1 \
      --add-flags ${./engine.py}
    printf '%s' "$out/libexec/nearfield-fast-engine" > "$app/Resources/engine-path.txt"
    /usr/bin/codesign --force --sign - "$out/Applications/Nearfield Fast.app"
    "$out/libexec/nearfield-fast-engine" --check
    runHook postInstall
  '';

  meta = {
    description = "Nearfield Fast microphone isolation for macOS, with BlackHole output";
    homepage = "https://github.com/Ground-State-Foundry/nearfield";
    license = lib.licenses.asl20;
    platforms = [ "aarch64-darwin" ];
  };
})
