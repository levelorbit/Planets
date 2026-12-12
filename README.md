# Planets

Tiling window manager for macOS 26+ on Apple silicon.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/levelorbit/Planets/main/install.sh | sh
```

Installs to `/Applications`, symlinks `planet` onto `PATH`, and launches in the menu bar. Requires Accessibility permission. Not notarized (curl avoids browser quarantine).

Checks for updates daily and restarts when idle for 60s, preserving layout. Set `auto_update = false` to disable. Re-run the install script to update manually.

### From source

Requires Xcode (`actool` compiles the app icon).

```sh
./scripts/build-app.sh
cp -R build/Planets.app /Applications/
ln -s /Applications/Planets.app/Contents/Helpers/planet /usr/local/bin/planet
open -a Planets
```

Run `./scripts/make-signing-cert.sh` once to create a local certificate so Accessibility permissions persist across rebuilds.

## Use

- `⌥1–9`: switch workspace
- `⌥⇧1–9`: move window to workspace
- `⌥H J K L`: move focus
- `⌥⇧H J K L`: swap windows
- `⌥B`: open menu (lists all shortcuts)

Choose **Find Window** in the menu to jump to a window by title. It includes hidden and minimised windows. **Other Windows** lists accessible windows outside the layout, including settings panels from menu bar apps. Selecting an off-screen panel brings it back onto a display.

Config: `~/.config/planets/planets.toml` (reloads on save). Run `planet config check` to validate and `planet help` for CLI commands.

## Planets Lab

Run `./scripts/lab.sh` to open three test windows and a control panel. The Lab runs the Planets layout engine and Accessibility observer on its own windows. It leaves your running copy of Planets, saved layout, and keyboard shortcuts alone. No VM or screen recording permission is needed.

Drag a window edge to resize the split, or drag its title bar to swap tiles. Use ⌘1 and ⌘2 to switch workspaces, ⌘L for the panel, ⌘R to run checks, and ⌘Q to quit. ⌘F adds a round trip through a real full-screen Space. Launch the Lab on a regular desktop for this test so macOS returns both tiles to the same Space.

For a pass/fail report in the terminal, run one of these commands in a logged-in desktop session.

```sh
./scripts/lab.sh --check
./scripts/lab.sh --check --full-screen
```

The checks measure how closely the other tile follows a continuous drag, time full-screen navigation in both directions, and sample window bounds and stacking order during switches. They can detect gaps and mixed layouts. Use the VM suites for pixel-level flicker checks, global shortcuts, and interactions between different apps.

### Check instant switching

On a single display, Planets uses macOS gesture events to switch between existing full-screen Spaces. Other display configurations and unsupported systems use normal macOS navigation. Entering or exiting full screen with the green button still uses the app’s own animation.

The standalone Lab uses normal navigation. For the fast path, run the following diagnostic with a copy of Planets that already has Accessibility access. Start on one display with a single desktop and no full-screen apps.

```sh
/Applications/Planets.app/Contents/MacOS/Planets --check-spaces
```

This opens two test windows, creates one temporary full-screen Space, then switches between them and measures how quickly each window gets keyboard focus. Both must take less than 100 ms to pass. The diagnostic exits without starting a second window manager. Use `planet query performance` for Space timings during normal use.

## Recovery

Hidden workspace windows park off-screen and restore on quit.

- **Crash**: auto-restarts and restores layout (disabled if it crashes within 15s of launch. Reopen and choose **Quit Planets** to restore windows).
- **Accessibility revoked**: pauses until re-enabled, then resumes automatically.
- **Force quit**: reopen Planets, then choose **Quit Planets** from the menu.

## License

[MIT](LICENSE).
