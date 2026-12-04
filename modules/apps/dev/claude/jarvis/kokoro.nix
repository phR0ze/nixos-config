# Kokoro-82M v1.0 text-to-speech model, as packaged for sherpa-onnx - not in nixpkgs
#
# Jarvis (jarvis.nix) speaks with its `bm_daniel` voice. The archive is pinned by hash: the original
# `hexgrad/Kokoro-82M` Hugging Face account was reportedly taken over at one point, so a replaced
# upstream file must fail the build rather than be used. Unpacked it's ~384 MB: the model and its 54
# voices (Apache 2.0), eSpeak NG pronunciation data (GPL-3.0+) and jieba dictionaries (MIT).
#---------------------------------------------------------------------------------------------------
{
  fetchurl,
  lib,
  stdenvNoCC,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "kokoro-multi-lang";
  version = "1.0";

  src = fetchurl {
    url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-multi-lang-v1_0.tar.bz2";
    hash = "sha256-YHA3B7wFzNSNYOHrcj84sH1uR0eVoLaliNciBADg96Q=";
  };

  # Data only: nothing to build, patch or strip
  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    cp -r . $out
    runHook postInstall
  '';

  meta = {
    description = "Kokoro-82M multi-language text-to-speech model for sherpa-onnx";
    homepage = "https://huggingface.co/hexgrad/Kokoro-82M";
    license = with lib.licenses; [ asl20 gpl3Plus mit ];
    platforms = lib.platforms.all;
  };
})
