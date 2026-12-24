{
  lib,
  stdenvNoCC,
  fetchurl,
  installShellFiles,
}:
let
  # Official release archives (a single static `jj`), so no Rust build;
  # hashes checked against the release's published sha256 digests.
  # dontFixup keeps the signed Mach-O intact on Darwin; the Linux builds are musl static.
  sourceFor =
    system: version:
    {
      aarch64-darwin = {
        url = "https://github.com/jj-vcs/jj/releases/download/v${version}/jj-v${version}-aarch64-apple-darwin.tar.gz";
        hash = "sha256-sHwIuzmQZrSZcyLzaKK1XAyskE4gAnos2LoNu8ymXt4=";
      };
      x86_64-linux = {
        url = "https://github.com/jj-vcs/jj/releases/download/v${version}/jj-v${version}-x86_64-unknown-linux-musl.tar.gz";
        hash = "sha256-i59qWX2cBqbhLMRGJDjOCxnIv0kzREI/jWagmWAf/S4=";
      };
      aarch64-linux = {
        url = "https://github.com/jj-vcs/jj/releases/download/v${version}/jj-v${version}-aarch64-unknown-linux-musl.tar.gz";
        hash = "sha256-cOdncrN/Xva6uPiWlYub/5yazogLchn3yiKjGIdgPdk=";
      };
    }
    .${system} or (throw "Unsupported platform for jujutsu: ${system}");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "jujutsu";
  # Before raising this on the Mac, or rebuilding the jj index there: put the old jj views of ~/dev/maocode back
  # from ~/dev/maocode-old-views (HOW-TO-RESTORE.txt in that folder, about 29 GB free needed). Without them, every
  # jj command in ~/dev/maocode fails until they are back.
  version = "0.48.0";

  src = fetchurl (sourceFor stdenvNoCC.hostPlatform.system finalAttrs.version);
  sourceRoot = ".";
  dontBuild = true;
  dontFixup = true;

  nativeBuildInputs = [ installShellFiles ];

  installPhase = ''
    runHook preInstall
    install -Dm755 jj "$out/bin/jj"
    installShellCompletion --cmd jj \
      --bash <(COMPLETE=bash $out/bin/jj) \
      --fish <(COMPLETE=fish $out/bin/jj) \
      --zsh <(COMPLETE=zsh $out/bin/jj)
    runHook postInstall
  '';

  meta = {
    description = "Git-compatible DVCS that is both simple and powerful";
    homepage = "https://github.com/jj-vcs/jj";
    changelog = "https://github.com/jj-vcs/jj/blob/v${finalAttrs.version}/CHANGELOG.md";
    license = lib.licenses.asl20;
    mainProgram = "jj";
    platforms = [
      "aarch64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
  };
})
