# T3 Code - nixpkgs' t3code package bumped ahead of nixpkgs to the latest upstream release, with
# SnapShots working on X11 (XFCE) instead of only on Wayland desktops
#
# ### Why vendor nixpkgs' package files?
# nixpkgs-unstable (and master) only has 0.1.8. The 0.1.13 bump is open as NixOS/nixpkgs#589125
# and is more than a version/hash change (autoPatchelf of the speech and FFI modules, extra install
# steps), so an `overrideAttrs` isn't practical. This file plus unwrapped.nix and
# resource-monitor.nix are the pinned nixpkgs-unstable's `pkgs/by-name/t3/t3code/` with that PR's
# diff applied. They're called with nixpkgs-unstable's package set from modules/nixpkgs.nix, so the
# toolchain (electron_44, nodejs_26, pnpm_12) matches.
#
# Not in Hydra's cache: the Electron/pnpm/Rust build runs locally.
#
# ### Local changes on top of nixpkgs (marked `Local:` here and in unwrapped.nix)
# - Dropped upstream's Wayland-only SnapShots helpers (KDE/Hyprland capture helpers, GNOME
#   extension) that the PR adds in capture-helper.nix
# - Added x11-snap-shot.nix (our Rust helper in x11-snap-shot/), passed to the app through
#   T3CODE_X11_CAPTURE_HELPER_PATH in the wrapper below, and
#   patches/0001-feat-snapshot-x11-capture.patch, which makes the desktop app use it on X11
# - patches/0002-feat-right-panel-switch.patch: `rightPanel.switch` keybinding command, going between
#   the chat and the right panel (apps/web/src/lib/rightPanelSwitch.ts): moves focus when they're side
#   by side, hides a panel covering the chat, shows a hidden one. Threads and drafts only. Also
#   forwarded from browser previews, which needs the desktop app
# - patches/0003-feat-right-panel-auto-maximize-narrow-windows.patch: the right panel opens maximized
#   in windows up to 1920px wide, whatever it shows (diff, files, terminal, browser, pull request,
#   ...) and however it's opened; the width is RIGHT_PANEL_AUTO_MAXIMIZE_MEDIA_QUERY in
#   apps/web/src/rightPanelLayout.ts
# - patches/0004-feat-right-panel-half-width-wide-windows.patch: in wider windows the right panel
#   defaults to half of the space beside the sidebar (RIGHT_PANEL_WIDE_DEFAULT_WIDTH_FRACTION, same
#   file). A width the user dragged in that thread still wins. Depends on 0003
# - patches/0005-fix-server-skip-vopono-interfaces.patch: the server no longer advertises vopono's
#   `vo_*` veth address (10.200.x.1, only reachable on its own host) as a LAN route, which clients
#   saved as "found automatically" with no way to remove it (apps/server/src/startupAccess.ts)
# - patches/0006-feat-thread-rename-shortcut.patch: `thread.rename` keybinding command, renaming the
#   open thread in a dialog wherever focus is (apps/web/src/components/RenameThreadDialog.tsx). A
#   file tree gets the key first. Also forwarded from browser previews, which needs the desktop app
# - patches/0007-feat-thread-traversal-wrap.patch: `thread.previous`/`thread.next` wrap around at the
#   ends of the thread list (apps/web/src/components/Sidebar.logic.ts)
# - patches/0008-fix-keybindings-prefer-local-service.patch: with the desktop app's local environment
#   off, its shortcuts come from this machine's server instead of whichever paired server is first in
#   its list and connected (apps/web/src/state/server.ts)
# - patches/0009-feat-right-panel-tab-traversal.patch: `rightPanel.previousTab`/`rightPanel.nextTab`
#   keybinding commands, stepping through the right panel's tabs and wrapping around, and the
#   `rightPanelFocus` key condition (apps/web/src/lib/rightPanelSwitch.ts). Also forwarded from browser
#   previews, which needs the desktop app
# - patches/0010-feat-thread-jump-working.patch: `thread.jumpWorking.1` to `.9` keybinding commands,
#   opening the Nth thread of the sidebar's Working section, collapsed or not, with their own hints on
#   its rows (apps/web/src/components/Sidebar.tsx)
# - patches/0012-feat-project-icon-browse-any-folder.patch: the project icon file picker browses
#   the project's machine when a path (`/`, `~/`, `../`) is typed or "Browse other folders…" is
#   picked, listing folders and image files, and saves the pick as an absolute path. Upstream's own
#   "Open in Files" dialog is local-only (apps/web/src/components/settings/ProjectFaviconPickerDialog.tsx)
# - patches/0013-feat-composer-mention-paths-outside-project.patch: an `@` mention starting with
#   `../`, `/` or `~/` browses the project's machine, listing folders to step into and their files,
#   and links the pick by absolute path. Upstream's search drops the `../` and searches the project
#   (apps/web/src/components/chat/useComposerFilesystemMentions.ts)
# - patches/0014-feat-project-list-command.patch: `t3 project list` prints each active project's
#   id, title and folder by title (`--archived` adds archived ones, `--json` for JSON), the ids and
#   folders `t3 project remove|rename` take (apps/server/src/cli/project.ts)
# - patches/0015-feat-worktrees-inside-repository.patch: a relative Settings → Worktrees → Worktree
#   location such as `.worktrees` puts new worktrees side by side in <repository>/.worktrees/<branch>
#   (from the main checkout, also when started in a worktree) and adds `/.worktrees/` to the
#   repository's .git/info/exclude; multi-repository task folders go in <project>/.worktrees/<branch>.
#   Restore, rollback and cleanup treat them as managed (apps/server/src/worktreesDirectory.ts)
# - patches/0016-feat-thread-clear.patch: "Clear thread" in the thread's right-click menu and the
#   command palette resets a thread in place (no messages, fresh provider session, PR watches
#   stopped), without confirmation, but keeps its name, project, branch, files and linked PRs/issues
#   (apps/web/src/lib/clearThread.ts). On the server, the next message starts Claude as `/clear` does
#   (contextBoundary.ts) and is the start that rewinding with files goes back to
#   (CheckpointRollbackService.ts). Also the `thread.clear` keybinding command, clearing the open
#   thread (apps/web/src/components/chat/useThreadLifecycle.tsx)
#
# ### Dropping the vendored copy
# Once the pinned nixpkgs-unstable has t3code >= the version in unwrapped.nix, the vendored files
# can't simply be deleted without losing X11 SnapShots: switch to `pkgsUnstable.t3code.override`,
# passing a `t3code-unwrapped` with the patch added (`overrideAttrs`) and adding the helper's
# wrapper flag. Dropping the Wayland helpers is optional (they only cost build time).
#
# ### Update instructions
# 1. Check the latest release with ./latest_ver.sh
# 2. Update `version` in unwrapped.nix, set `src.hash` and `pnpmDeps.hash` to `lib.fakeHash`, then
#    build to get each real value from the hash-mismatch errors:
#      nix build -f ./build.nix
# 3. Do the same for `cargoHash` in resource-monitor.nix if its Rust sources changed
# 4. Rebase patches/ if they no longer apply (apps/desktop/src/snapShot/ changes often; 0002
#    splits the popup check out of workspaceFocus.ts's `move` and adds to the command lists; 0003 sits
#    next to ChatView.tsx's maximize-request effect; 0004 touches usePreviewPanelInlineSize.ts; 0006
#    adds to the same command lists as 0002 and relies on the `file-tree-container` element name; 0010
#    adds to them too and changes Sidebar.tsx's jump labels and shortcut handler; 0016 touches the
#    thread menus, useThreadActions.ts and relies on waitForRevertedMessage)
# 5. Check nixpkgs' t3code PRs for packaging changes the new release needs
#---------------------------------------------------------------------------------------------------
{
  lib,
  callPackage,
  cloudflared,
  stdenv,
  symlinkJoin,
  makeBinaryWrapper,
  enableAzureDevOps ? false,
  azure-cli,
  azure-cli-extensions,
  enableBitbucket ? false,
  bitbucket-cli,
  enableClaude ? false,
  claude-code,
  enableCodex ? true,
  codex,
  enableCursor ? false,
  code-cursor,
  enableCursorCli ? false,
  cursor-cli,
  enableGitHub ? true,
  gh,
  enableGit ? true,
  git,
  enableGitLab ? false,
  glab,
  enableJujutsu ? false,
  jujutsu,
  enableOpencode ? false,
  opencode,
  enableResourceMonitor ? true,
  # Local: SnapShots on X11 (see x11-snap-shot.nix)
  enableX11SnapShot ? stdenv.hostPlatform.isLinux,
  t3code-unwrapped ? callPackage ./unwrapped.nix { },
  t3code-resource-monitor ? callPackage ./resource-monitor.nix { inherit t3code-unwrapped; },
  t3code-x11-snap-shot ? callPackage ./x11-snap-shot.nix { },
}:

let
  runtimePackages =
    lib.optionals enableAzureDevOps [
      (azure-cli.withExtensions [ azure-cli-extensions.azure-devops ])
    ]
    ++ lib.optionals enableBitbucket [ bitbucket-cli ]
    ++ lib.optionals enableClaude [ claude-code ]
    ++ lib.optionals enableCodex [ codex ]
    ++ lib.optionals enableCursor [ code-cursor ]
    ++ lib.optionals enableCursorCli [ cursor-cli ]
    ++ lib.optionals enableGitHub [ gh ]
    ++ lib.optionals enableGit [ git ]
    ++ lib.optionals enableGitLab [ glab ]
    ++ lib.optionals enableJujutsu [ jujutsu ]
    ++ lib.optionals enableOpencode [ opencode ];

  # The resource monitor sidecar is a separate Rust binary that upstream only
  # builds in its electron-builder pipeline, not in `build:desktop`. The server
  # checks this variable before any bundled location, and the desktop app's
  # server child inherits it.
  wrapperArgs =
    lib.optionals (runtimePackages != [ ]) [
      "--prefix"
      "PATH"
      ":"
      (lib.makeBinPath runtimePackages)
    ]
    # Use nixpkgs cloudflared for T3 Connect instead of downloading a copy at runtime.
    ++ [
      "--set-default"
      "T3CODE_CLOUDFLARED_PATH"
      (lib.getExe cloudflared)
    ]
    ++ lib.optionals enableResourceMonitor [
      "--set-default"
      "T3CODE_RESOURCE_MONITOR_PATH"
      (lib.getExe t3code-resource-monitor)
    ]
    # Local: kept out of t3code-unwrapped so a helper change doesn't rebuild Electron/pnpm
    ++ lib.optionals enableX11SnapShot [
      "--set-default"
      "T3CODE_X11_CAPTURE_HELPER_PATH"
      (lib.getExe t3code-x11-snap-shot)
    ];

in
symlinkJoin {
  pname = "t3code";
  inherit (t3code-unwrapped) version;
  __structuredAttrs = true;
  strictDeps = true;

  paths = [ t3code-unwrapped ];

  nativeBuildInputs = [ makeBinaryWrapper ];

  postBuild = ''
    for program in "$out/bin"/*; do
      if [[ "$(basename "$program")" == t3code-desktop ]]; then
        wrapProgram "$program" ${lib.escapeShellArgs wrapperArgs} \
          --set-default T3CODE_DESKTOP_LAUNCHER_PATH "$out/bin/t3code-desktop"
      ${lib.optionalString (wrapperArgs != [ ]) ''
        else
          wrapProgram "$program" ${lib.escapeShellArgs wrapperArgs}
      ''}
      fi
    done
  '';

  passthru = {
    unwrapped = t3code-unwrapped;
    resourceMonitor = t3code-resource-monitor;
    x11SnapShot = t3code-x11-snap-shot;
  }
  // t3code-unwrapped.passthru;

  meta = {
    # Manually inherit so that pos works
    inherit (t3code-unwrapped.meta)
      description
      homepage
      downloadPage
      changelog
      license
      maintainers
      mainProgram
      platforms
      ;
  };
}
