# Build from source

Install Xcode 26 and run these commands from the repository root.

```sh
./scripts/build-app.sh
open build/Planets.app
```

The build also writes the command-line tool to `build/planet`. Run `./scripts/check.sh` for lint and unit tests. If macOS asks for Accessibility access after every rebuild, run `./scripts/make-signing-cert.sh` once and rebuild with the same signing identity.

## Planets Lab

Run `./scripts/lab.sh` to open three test windows and a control panel. The Lab runs the Planets layout engine and Accessibility observer on its own windows. It leaves your running copy of Planets, saved layout, and keyboard shortcuts alone. No VM or screen recording permission is needed.

Drag a window edge to resize the split, or drag its title bar to swap tiles. Use ⌘1 and ⌘2 to switch workspaces, ⌘L for the panel, ⌘R to run checks, and ⌘Q to quit. ⌘F adds a round trip through a real full-screen Space. Launch the Lab on a regular desktop for this test so macOS returns both tiles to the same Space.

For a pass/fail report in the terminal, run one of these commands in a logged-in desktop session.

```sh
./scripts/lab.sh --check
./scripts/lab.sh --check --full-screen
```

The standard checks cover split resizing, restoring a minimized tile, and dragging tabs between windows. During workspace switches, Lab checks for gaps, mixed layouts, and changes to window or content size. It also switches every 40 ms and checks that the last workspace selected has keyboard focus.

Add `--full-screen` to time navigation between a desktop and a full-screen Space in both directions. Use the VM suites for pixel-level flicker checks, global shortcuts, and interactions between different apps.

### Check instant switching

On a single display, Planets uses macOS gesture events to switch between existing full-screen Spaces. Other display configurations and unsupported systems use normal macOS navigation. Entering or exiting full screen with the green button still uses the app’s own animation.

The standalone Lab uses normal navigation. For the fast path, run the following diagnostic with a copy of Planets that already has Accessibility access. Start on one display with a single desktop and no full-screen apps.

```sh
/Applications/Planets.app/Contents/MacOS/Planets --check-spaces
```

This opens two test windows, creates one temporary full-screen Space, then switches between them and measures how quickly each window gets keyboard focus. Both must take less than 100 ms to pass. The diagnostic exits without starting a second window manager. Use `planet query performance` for Space timings during normal use.

## Website

The site stays dark in both system appearances so the ivory planet keys stand out against the deep blue background.

We serve Bricolage Grotesque from `site/fonts/` so the site can load its typeface without contacting a third party. The Latin WOFF2 from `@fontsource-variable/bricolage-grotesque` 5.3.2 includes weight and optical size in one file. Keep `OFL.txt` alongside it when updating the font.
