{
  lib,
  stdenv,
  swift,
  swiftpm,
  secretSource,
}:
stdenv.mkDerivation (
  {
    pname = "secret";
    version = "2.7.0";

    src = secretSource;

    nativeBuildInputs = [
      swift
      swiftpm
    ];

    buildPhase = ''
      runHook preBuild
      swift build -c release --scratch-path "$NIX_BUILD_TOP/.build"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm755 "$NIX_BUILD_TOP/.build/release/secret" "$out/bin/secret"
      install -Dm644 "$src/secret.1" "$out/share/man/man1/secret.1"
      runHook postInstall
    '';

    # nixpkgs' swift-on-darwin links a few stdlib dylibs (observed:
    # libswift_StringProcessing) from its own corelibs store runtime, which
    # dies with SIGKILL at dyld load when mixed with the system runtime. The
    # system dyld-cache runtime is ABI-compatible, so repoint every store
    # swift dylib to /usr/lib/swift.
    postFixup = lib.optionalString stdenv.isDarwin ''
      for dylib in $(/usr/bin/otool -L "$out/bin/secret" | awk '/\/nix\/store\/.*\/lib\/swift\// { print $1 }'); do
        /usr/bin/install_name_tool -change "$dylib" "/usr/lib/swift/$(basename "$dylib")" "$out/bin/secret"
      done
    '';

    meta = {
      description = "Native Swift v2 secret CLI: scoped Bitwarden reads/writes with a bw serve daemon";
      license = lib.licenses.mit;
      mainProgram = "secret";
      platforms = lib.platforms.all;
    };
  }
  // lib.optionalAttrs stdenv.hostPlatform.isLinux {
    # SwiftPM rejects the manifest's empty platform list on Linux.
    postPatch = ''
      substituteInPlace Package.swift --replace-fail "platforms: supportedPlatforms," ""
    '';
  }
)
