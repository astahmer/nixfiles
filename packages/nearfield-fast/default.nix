{
  lib,
  stdenv,
  fetchurl,
  makeWrapper,
  python312,
  unzip,
  enableHybrid ? false,
}:

let
  # The folder as it was before default.nix was reformatted: the same bytes keep the same app signature, so macOS keeps
  # its microphone permission. Drop it with the next real change to the app.
  hybridSource = builtins.path {
    name = "nearfield-fast";
    path =
      builtins.fetchTree {
        type = "github";
        owner = "astahmer";
        repo = "nixfiles";
        rev = "ab35e32b115a748481aea1b865ff0a52f1b0255a";
      }
      + "/packages/nearfield-fast";
  };
in
stdenv.mkDerivation (finalAttrs: {
  pname = "nearfield-fast";
  version = "2.3.1";

  # Same pinned model/implementation and prebuilt arm64 wheels tested on macOS.
  src = fetchurl {
    url = "https://codeload.github.com/Ground-State-Foundry/nearfield/tar.gz/62199e2227ca235fd422fd01d6e88a5dd8cb2e6f";
    name = "nearfield-${finalAttrs.version}.tar.gz";
    sha256 = "37d11f729d099010f16b5e15ca22cefab46fef0cba3c8c7f1a5efde8f499fb2d";
  };

  nativeBuildInputs = [
    makeWrapper
    unzip
  ];
  strictDeps = true;
  dontFixup = true; # Preserve the signatures and install names of binary wheels.
  wheels = map fetchurl (
    (builtins.fromJSON (builtins.readFile ./wheels.json))
    ++ lib.optionals enableHybrid (builtins.fromJSON (builtins.readFile ./hybrid-wheels.json))
  );
  hybridWeights = fetchurl {
    url = "https://huggingface.co/inworld/voice-isolator/resolve/9b0285b3fe8403aa8e2f1dbb2165a80a4294c970/denoiser_realtime.safetensors";
    name = "inworld-denoiser-realtime.safetensors";
    sha256 = "76598f05523c0669e76562a8b2f31c9d395fca316e80c907ee11775e7497ae0f";
  };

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
      unzip -oq "$wheel" -d "$site"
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
    engine="$out/libexec/nearfield-fast-engine"
    ${lib.optionalString enableHybrid ''
      makeWrapper ${lib.getExe python312} "$out/libexec/nearfield-hybrid-engine" \
        --set PYTHONPATH "$site" \
        --set PYTHONNOUSERSITE 1 \
        --set PYTHONDONTWRITEBYTECODE 1 \
        --set HF_HUB_OFFLINE 1 \
        --set HF_HUB_DISABLE_TELEMETRY 1 \
        --set INWORLD_MODEL ${finalAttrs.hybridWeights} \
        --set NEARFIELD_ENGINE ${./engine.py} \
        --set NEARFIELD_FAST "$engine" \
        --add-flags ${hybridSource}/hybrid-engine.py
      engine="$out/libexec/nearfield-hybrid-engine"
      "$engine" --gate-only
    ''}
    printf '%s' "$engine" > "$app/Resources/engine-path.txt"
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
