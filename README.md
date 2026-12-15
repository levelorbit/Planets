<a href="https://levelorbit.github.io/Planets/"><img src="site/k1.webp" width="26" alt="Play the nine planets"> <img src="site/k2.webp" width="26" alt=""> <img src="site/k3.webp" width="26" alt=""> <img src="site/k4.webp" width="26" alt=""> <img src="site/k5.webp" width="26" alt=""> <img src="site/k6.webp" width="26" alt=""> <img src="site/k7.webp" width="26" alt=""> <img src="site/k8.webp" width="26" alt=""> <img src="site/k9.webp" width="26" alt=""></a>

# Planets

Planets is a tiling window manager for Mac. Open a window and the others resize to make room. Drag an edge to change the split, or drag one window’s title bar onto another to swap them.

[![Watch Planets tile Firefox and Ghostty side by side on macOS](site/demo.webp)](https://levelorbit.github.io/Planets/demo.mp4)

[▶ Watch the 19-second demo](https://levelorbit.github.io/Planets/demo.mp4)

## Install

Requires Apple silicon and macOS 26 or later. Run this in Terminal.

```sh
curl -fsSL https://raw.githubusercontent.com/levelorbit/Planets/main/install.sh | sh
```

Planets opens in the menu bar. When macOS asks, grant Accessibility access so Planets can move and resize windows.

[View install script](install.sh) · [Build from source](docs/development.md)

## Try two workspaces

Say you’re writing on workspace 1 and want Mail out of the way. With Mail focused, press **⌥⇧2**. Mail moves to workspace 2 and you stay on 1. Press **⌥2** to check your inbox and **⌥1** to get back to writing.

Hold **Option** to navigate. Add **Shift** to move the focused window.

| Key | ⌥ Option | ⌥⇧ Option + Shift |
| --- | --- | --- |
| 1–9 | Go to workspace | Send window there |
| H&nbsp;J&nbsp;K&nbsp;L | Focus left, down, up, right | Swap in that direction |

The filled number in the menu bar marks your current workspace. A short underline means the workspace has minimised or hidden windows. Press **⌥B** to open the menu. Click a workspace number or title to switch to it. Each row shows the last focused window. Click the window count or miniature layout to reveal the other windows. Scroll along a long row or use the left and right arrow keys.

Drag a row by its six-dot handle, number, or title to reorder workspaces. You can also click the handle, then click the destination row. The numbers stay in order as the windows and layouts move. With a row selected, **⌘↑** and **⌘↓** move it one place.

Click an app icon to focus that window or drag the icon to move just that window. Press **Esc** to cancel. After a move, click **Undo** or press **⌘Z** while Undo is visible.

Choose **Find Window…** to see windows that are covered, minimized, hidden, or off screen. Select a window to bring it back. Type an app or title to search across workspaces, or choose **All windows** to browse.

When another split would make the tiles too small, Planets puts the focused window on the shelf and gives its space to the new window. Close the new window to bring the previous one back, or select a window marked **On shelf** in **Find Window**.

## Configure

Choose **Settings → Open Config** from the menu. Planets reloads `~/.config/planets/planets.toml` when you save.

A single tiled window fills the available space by default. Gaps return when a second window tiles. Set `smart_gaps = false` alongside your gap settings to keep the outer gap even with one tile.

To open new Mail windows on workspace 2, add this at the end of the file.

```toml
[[app]]
name = "Mail"
workspace = "2"
```

If **Review Config…** appears in the main menu, open it to [review fixes](docs/guide.md#review-config) and choose which changes to apply. Planets saves a `.bak` copy beside your config before reloading it.

Run `planet config check` to validate your changes or `planet help` to list all commands.

[Updates and recovery](docs/guide.md) · [Upgrading from 0.1.1](docs/guide.md#upgrading-from-011) · [Planets Lab](docs/development.md#planets-lab) · [MIT license](LICENSE)
