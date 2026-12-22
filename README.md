# CubeTerm

[Website and interactive demo](https://goliathgear.github.io/cubeterm/) · [Download for Mac](https://github.com/goliathgear/cubeterm/releases/latest) · [Release history](https://github.com/goliathgear/cubeterm/releases)

CubeTerm is a native macOS terminal with a shell on each face of a rotating cube. Hold **Shift** and drag to change faces, or tap **Option** to jump straight to a session by hostname. Built with Swift, AppKit, Core Animation, and [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).

<img src="docs/assets/sessions.png" width="560" alt="CubeTerm on macOS with the open session switcher and white Dice skin">

By default, CubeTerm opens one local shell on the front of a borderless cube. Each of the other five faces starts its session the first time it settles at the front. Unvisited faces show only the cube skin. Dragging past a face or canceling a turn leaves it unopened.

Once opened, sessions keep running in the background. Returning to a face brings back its shell, scrollback, and any running commands.

## Cube skins

In **CubeTerm → Settings…** (Command-comma), click a skin to preview it on the whole cube. **Obsidian** is the default black relief with an emerald glow. **Puzzle Cube** has a scrambled grid of colored tiles. **Dice** has a polished white finish and recessed black pips, with opposite faces adding up to seven.

Choose **Photo Cube → Edit Photos…** to customize the [six landscapes in the interactive preview](https://goliathgear.github.io/cubeterm/#photo-cube). Pick a face and click **Choose Photo…** or drop an image file onto the preview. Drag the photo or use the arrow keys to position it. **Zoom** adjusts the square crop from 100% to 400%, and **Reset** recenters it at 100%.

**Restore Sample** brings back that face’s original landscape. With its sample selected, choose **Use Obsidian** for a magenta texture instead. Upgrading from 0.6.0 to 0.6.1 keeps your photos and crops and fills unassigned faces with the sample landscapes.

For one picture on the whole cube, frame it once and click **Apply to All Faces**. This copies the photo and crop to all six faces. You can undo that step before your next edit or adjust any face independently. Click **Done**, then **Save** in Settings.

CubeTerm keeps a local copy of each photo, up to 2,048 pixels on its longest side, along with its crop. You can move the original file or switch skins without losing your framing. Editing a face leaves its terminal session alone, even if you haven’t opened it yet.

Turning **Obsidian** sends branching arcs of light along its outer edges. Faster turns brighten the arcs. They fade when the cube stops, even if you’re still holding the mouse button. CubeTerm skips the effect when Reduce Motion or Dim Flashing Lights is enabled in macOS.

Choose **Save** to keep the skin across launches. **Cancel** or closing Settings restores the previous skin. Switching skins leaves your shells and scrollback intact. Each face keeps its pattern as you turn the cube. The surface darkens behind text and brightens when you clear the screen. Explicit ANSI backgrounds stay opaque.

## Wide Mode

Double-click the hostname bar or choose **Window → Toggle Wide Mode** (⌘⇧Return) to give a table or log more columns at the same font size. The first time you widen a face, it uses the available screen width. Drag either vertical edge of the front face to fine-tune the width. Press Escape during the drag to cancel.

Double-click again to return to a square. CubeTerm remembers each face’s width and whether it was wide across turns and launches. The box folds back into a cube to turn, then opens to the next face’s saved width. Background shells keep their own column counts. Photos fill the wider frame without changing the saved crop.

Long lines wrapped by the terminal can reflow as you widen it. If a command inserted line breaks or shortened columns itself, run it again in the wider terminal.

## Controls

- **Tap either Option key (⌥)** on its own or choose **Cube → Switch Session…**. Click an open session to turn it to the front. Each row shows the hostname and original face name. A checkmark marks the current session, and arrows show the turn from here. The U-turn means the opposite face. You can also use ↑ and ↓, then Return. Press Escape, tap Option again, or click outside the list to cancel.
- **Drag across text** in the front terminal to select it. Releasing the mouse copies the selection to the macOS clipboard. Double-clicking a word also copies it.
- **Shift-drag any face** to rotate. Hover over the hostname bar to see the gesture hints. Horizontal, vertical and diagonal motions all work. Release to settle on the nearest face, or press Escape during a drag to return to the starting face.
- **Click a visible side** to bring it forward. Command–Option and an arrow key also turns the cube.
- **Command-V** pastes into the front terminal. You can also choose **Edit → Paste** or right-click at the prompt and choose **Paste**. If a turn is settling, the paste goes to the incoming session.
- **Command-drag** a face to move the cube across the desktop. The Window menu has size, minimize and close controls.
- Typing `exit` or pressing Control-D at the local shell prompt starts a fresh shell on that face with a clean screen and empty scrollback. Logging out of a regular SSH session returns you to your local shell. Closing the cube stops ordinary shells and disconnects tmux clients.
- Press **⌘R** or choose **Cube → Restart Exited Shell** to retry a stopped shell or reconnect a detached tmux session on the front face. Running sessions stay untouched.
- **CubeTerm → Settings…** (Command-comma) sets the scrollback limit per session. It defaults to 2,000 lines. Save to apply the new limit to open and future sessions. Reducing it trims the oldest history. Set it to 0 to disable scrollback.

In version 0.4.1 and earlier, drag to rotate and Shift-drag to select and copy.

Each open session shows the Mac’s hostname until you start a foreground SSH session. It then shows the SSH destination, including an SSH config alias, until the remote shell reports its own hostname through OSC 7, iTerm2 RemoteHost, or a shell title such as `user@host:~/work`. Disconnecting restores the local hostname. The macOS window title follows the focused face.

## Startup commands

Open **CubeTerm → Settings…** with Command-comma. Each row uses the face’s original name. The green label identifies the face currently in front. Enter one shell command per face, such as `ssh user@host` or `cd ~/Projects`, and save. Blank fields open an ordinary local prompt.

The front command runs on launch. Other commands run when their faces first come forward. Revisiting a running session never repeats the command. Edits take effect the next time that face starts a local shell, including after a local `exit`. Logging out of SSH returns to the existing local shell.

Commands are stored in plain text in macOS preferences and may appear in shell history. Use SSH config aliases, keys or an agent. Keep passwords and tokens out of the fields.

## Persistent sessions with tmux

A tmux session can hold several shell panes on one face. Start a build in one pane and follow its logs in another. If SSH drops, the work can continue on the server while the tmux session stays alive.

1. [Install tmux](https://github.com/tmux/tmux/wiki/Installing) where the work runs. For a local session on a Mac with Homebrew, run `brew install tmux`. For SSH, install tmux on the server.
2. Open **CubeTerm → Settings… → Face sessions** and check **Use tmux** on a face. Leave **SSH** blank for this Mac, or enter an SSH alias or `user@host`. Put custom ports, jump hosts and keys in your SSH config.
3. Keep the suggested session name or choose one like `logs`. Click **Save** and turn to that face. If it already has a local shell open, finish your work and type `exit` at the local prompt to apply the change.

CubeTerm creates the session or reattaches to the same name on that host. The header and Option switcher show the configured name. A simple `ssh user@host` startup command fills the SSH field automatically. Turn off **Use tmux** to restore the original command.

### Try two panes

Press **Control-B**, release both keys, then press **%** (**Shift-5** on a US keyboard). You now have two shells side by side. Repeat the Control-B step before each shortcut below.

| After Control-B | Action |
| --- | --- |
| `%` | Split left and right |
| `"` | Split top and bottom |
| Arrow key | Move to the next pane in that direction |
| `z` | Zoom the current pane or restore the layout |
| `[` | Browse tmux scrollback, then press `q` to return |
| `d` | Detach and leave the session running |

**Different shortcuts?** These are [tmux defaults](https://man.openbsd.org/tmux.1#DEFAULT_KEY_BINDINGS). Some configurations use `|` (Shift-backslash on a US keyboard) and `-` for the two splits. Inside tmux, run `tmux list-keys | grep split-window` to see your bindings, or run `tmux split-window -h` to split directly.

**Mouse and copy.** Leave **Mouse** unchecked for normal drag-to-copy. Check it to enable tmux mouse support for that session, click between panes and drag dividers to resize. Option-drag copies a rectangular selection to the Mac clipboard. Shift-drag always turns the cube.

**Reconnect.** Click **Reconnect** in the header after detaching or losing SSH. **Shell** opens a local prompt once, skipping startup commands. Use `exit` to close a pane. Closing the last pane ends the session. Remote tmux keeps the session on the server, but SSH can still time out.

### Copy through the prompt in tmux

On a face configured with **Use tmux**, click **History** in the header or press **⌘⇧H**. CubeTerm opens a read-only snapshot of the active pane in the named session. Output can keep streaming while you browse.

1. Scroll up or press **⌘F** to find the text you need.
2. Click the first character you want. A mint marker shows where the copy will start.
3. Click **Copy to Prompt** to copy everything from there through the cursor row at the time of the snapshot. For a shorter selection, just drag across the text. Both go straight to the Mac clipboard.

Click **Refresh** for newer output. History rejoins wrapped lines and includes the page saved when a fullscreen app started. You can still select text below the cursor, such as a footer, by dragging. **Copy to Prompt** stops on the cursor row.

**Missing Claude Code messages?** [Claude Code’s fullscreen renderer](https://code.claude.com/docs/en/fullscreen#search-and-review-the-conversation) keeps earlier messages inside Claude. At the Claude prompt, press **Control-O**, release it, then press **[** to write the expanded transcript to scrollback. Wait for it to appear and click **Refresh** in History while the transcript is open. Press **Esc** in Claude to return to the prompt. CubeTerm never sends these keys for you.

The History title bar shows how many rows tmux retained and the pane’s `history-limit`. **Current screen** means tmux has no older rows for this pane. You can still copy the visible text. If tmux can’t report the cursor position, CubeTerm retries with a plain capture and offers **Copy to End**. History shows the newest 8 MB and cannot recover rows tmux already discarded. The tmux limit is separate from CubeTerm’s regular shell scrollback setting.

For remote faces CubeTerm uses a private OpenSSH control socket per connection. Reading history needs a second channel on that connection. If the server restricts channels, the shell stays connected and you can still use **Control-B** then **[** for tmux copy mode. Regular scrolling, tmux key bindings and the **Mouse** setting stay unchanged.

## Install on another Mac

CubeTerm runs on Apple silicon with macOS 14 or newer. Download the signed, notarized disk image from [GitHub Releases](https://github.com/goliathgear/cubeterm/releases/latest).

Open the versioned Apple silicon DMG, drag CubeTerm into Applications, eject the disk image and launch the installed copy. If you already have an older build, finish your shell work and quit before replacing it. Version 0.1 needs a manual upgrade.

Use the Developer ID signed disk image with its attached Apple notarization ticket for distribution. Local test images ending in `-local.dmg` use ad hoc signing. The Sparkle signature authenticates updates separately from Apple's checks.

## Software updates

CubeTerm uses [Sparkle](https://sparkle-project.org/) to check the signed [GitHub Pages feed](https://goliathgear.github.io/cubeterm/appcast.xml). Beginning with 0.4.1, the address is set by default. On older builds, enter `https://goliathgear.github.io/cubeterm/appcast.xml` under **CubeTerm → Settings… → Software updates**.

You can replace the address with a custom HTTPS feed. Clear it and save to disable updates. A blank address stays blank across launches. Update checks contact GitHub and never include your terminal output or startup commands.

- **Check daily** enables automatic checks. Turn it off for manual checks only.
- **Install automatically on quit** lets Sparkle download updates in the background for installation when the app quits. This option starts off.
- **CubeTerm → Check for Updates…** checks on demand. With no feed configured it opens Settings and selects the URL field.

CubeTerm requires a signed feed for this app’s bundle identifier and verifies the downloaded update against its embedded public key before extraction. Changing the server address does not change which signing key the app trusts.

## Build and run

Use an Apple silicon Mac with macOS 14 or later, Xcode with Swift 6.2 or newer and the command line tools. From the CubeTerm folder, run

```sh
bash build-app.sh
open dist/CubeTerm.app
```

For development, run `swift test` or `swift run CubeTerm`. Test live updates with the packaged app, which includes the updater configuration and embedded framework. To preview the installer locally, run `bash Packaging/release.sh --local`. This is also the default when no option is given.

## Contributing

Run `bash Packaging/test.sh` before submitting changes. It exercises the release workflow against temporary local repositories and runs the AppKit and shell tests. You can enable the same checks before branch pushes with `git config --local core.hooksPath .githooks` if you have no existing hooks.

The site is served from `docs/` on `main`. Run `python3 -m http.server 8000 --bind 127.0.0.1 --directory docs` to try it locally. Its preview uses sample text and never starts a real shell. Keep the signed appcast byte-for-byte intact.

## Prepare a release

The release scripts target the official repository. See [the maintainer guide](Packaging/README.md) for signing, publishing, and recovery. For a fork, change the repository and feed addresses and create your own Sparkle signing key before distributing builds.

## License

Copyright © 2026 GoliathGear. CubeTerm is distributed under the [GNU General Public License, version 3 only](LICENSE) (GPL-3.0-only), without warranty. The release tag contains the matching source and build scripts. [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and [Sparkle](https://github.com/sparkle-project/Sparkle) retain their own licenses. See [Package.resolved](Package.resolved) for exact revisions and the app’s Resources folder for license notices.
