<a href="https://levelorbit.github.io/Planets/"><img src="site/k1.webp" width="26" alt="Play the nine planets"> <img src="site/k2.webp" width="26" alt=""> <img src="site/k3.webp" width="26" alt=""> <img src="site/k4.webp" width="26" alt=""> <img src="site/k5.webp" width="26" alt=""> <img src="site/k6.webp" width="26" alt=""> <img src="site/k7.webp" width="26" alt=""> <img src="site/k8.webp" width="26" alt=""> <img src="site/k9.webp" width="26" alt=""></a>

# Planets

Planets is a tiling window manager for Mac. Open a window and the others resize to make room. Drag an edge to change the split, or drag one window’s title bar onto another to swap them.

[![Watch Planets switch from two tiled browser windows to a full-screen NASA video and back](site/demo.webp)](https://levelorbit.github.io/Planets/demo.html)

[▶ Watch the 20-second demo](https://levelorbit.github.io/Planets/demo.html) · [4K MP4](https://levelorbit.github.io/Planets/demo.mp4) · [Credits](site/demo-credits.txt)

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

## Use the menu bar

The filled number marks your current workspace. A short underline means that workspace has minimized or hidden windows. Press **⌥B** or click the workspace numbers to open the menu.

- **Switch workspaces.** Click a workspace number or title. Each row shows the last focused window. Click the window count or miniature layout to see the other windows. Scroll or use **←** and **→** to browse the row.
- **Restore a minimized window.** Click its title under **Minimised**. Windows from your current workspace appear first. If you have more than four, the rest are in a submenu.
- **Find a missing window.** Choose **Find Window…** to see what’s [out of sight](docs/guide.md#if-a-window-goes-missing). Type an app name or title to search all workspaces.

### Move a window or a whole workspace

Click an app icon to focus that window. Drag the icon to another row to move it there.

To move the whole layout, drag the row by its six-dot handle, number, or title. You can also click the handle and then the destination row, or select a row and press **⌘↑** or **⌘↓**. The numbers stay in order as the windows and layouts move.

Press **Esc** to cancel a drag. After a move, click **Undo** or press **⌘Z** while **Undo** is visible.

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

[Updates and recovery](docs/guide.md) · [Upgrading from 0.2.0](docs/guide.md#upgrading-from-020) · [Planets Lab](docs/development.md#planets-lab) · [MIT license](LICENSE)
