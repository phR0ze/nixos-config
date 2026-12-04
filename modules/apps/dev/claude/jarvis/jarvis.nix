# Jarvis: speaks Claude Code replies with a local Kokoro voice - local, not nixpkgs or upstream
#
# Packages jarvis.py with its Python environment, PipeWire's `pw-cat`, libnotify's `notify-send`
# (for `jarvis toggle`) and the Kokoro model
# (kokoro.nix), whose store path replaces `@kokoro@` in the script.
#
# ### Test it outside Claude
# nix build '.#nixosConfigurations.<host>.config.files.user.".claude/settings.json".copy' builds it
# as a dependency of the hook; the hook's command in the result names the jarvis store path.
# <store path>/bin/jarvis say "Good evening, sir"
# <store path>/bin/jarvis text < some-reply.md       # print what would be spoken
#---------------------------------------------------------------------------------------------------
{
  callPackage,
  lib,
  libnotify,
  makeWrapper,
  pipewire,
  python3,
  runCommand,
}:
let
  python = python3.withPackages (p: [ p.numpy p.sherpa-onnx ]);
  kokoro = callPackage ./kokoro.nix { };
in
# The program keeps its jarvis.py name: `jarvis stop` finds speaking processes by it
runCommand "jarvis" {
  nativeBuildInputs = [ makeWrapper ];
  passthru = { inherit kokoro; };
  meta = {
    description = "Speak Claude Code replies with a local Kokoro voice";
    platforms = lib.platforms.linux;
    mainProgram = "jarvis";
  };
} ''
  install -Dm644 ${./jarvis.py} $out/share/jarvis/jarvis.py
  substituteInPlace $out/share/jarvis/jarvis.py --replace-fail @kokoro@ ${kokoro}
  makeWrapper ${python.interpreter} $out/bin/jarvis \
    --add-flags "-I $out/share/jarvis/jarvis.py" \
    --prefix PATH : ${lib.makeBinPath [ libnotify pipewire ]}
''
