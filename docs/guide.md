# Updates and recovery

The [installer](../install.sh) downloads the latest release, checks its code signature, and opens Planets. It uses `/Applications` or `~/Applications` and links `planet` into a writable directory on your `PATH` when it can. Release builds are signed but haven’t been notarized by Apple.

Choose **Check for Updates…** in the Planets menu to check now. If a newer version is available, choose **Install Update**. Once it’s ready, choose **Restart Now** or use **Restart to Update** in the menu later. Planets restores your layout when it reopens.

After an update, a checkmark appears next to your workspaces in the menu bar. Open the menu to see the new version and select **Updated to Planets…** to read the release notes. The checkmark and notice disappear when you close the menu.

By default, Planets also checks daily and restarts after a minute of inactivity when an update is ready. Set `auto_update = false` near the top of your config to turn off automatic checks and restarts. You can still check for updates from the menu.

## If a window goes missing

### Restore a minimized window

Press **⌥B** or click the workspace numbers in the menu bar. Under **Minimised**, click the window title. Planets switches to its workspace, restores the window, and gives it keyboard focus.

The menu lists up to four windows, starting with your current workspace. If you have six minimized windows, for example, hover over **Show 2 More** to see the last two. Hover over a shortened title to read it in full.

If the heading says **Minimised · Space 1**, all the windows in that section belong to workspace 1. When they’re spread across workspaces, each window has its own space label.

### Find a covered, hidden, or off-screen window

Choose **Find Window…** in the Planets menu. It opens on **Out of sight**. Each result shows the window’s status below its title and its workspace on the right. Click a result to bring it back, even if it’s an off-screen settings panel.

- **Search all workspaces.** Start typing an app name, window title, or both. For example, `Safari docs` matches a Safari window with “docs” in its title.
- **Narrow the search.** Use the menu beside the search field to choose **Out of sight**, **All windows**, or a specific space. Once you choose a filter, typing searches within it.
- **Use the keyboard.** Select a result with **↑** or **↓** and press **Return** to open it. **Page Up** and **Page Down** move one page at a time.

Press **Esc** to clear the search. With the search field empty, **Esc** resets a filter you chose or closes the finder if you’re already using the default filter.

### What does “On shelf” mean?

When another split would make the tiles too small, Planets puts the last focused tile on the shelf and opens the new window in its place. Click the **On shelf** result in **Find Window…** to bring it back, or close the new window to free up space.

### Recover windows after a crash or force quit

Planets keeps windows from inactive workspaces off-screen. If you force quit Planets, reopen it and choose **Quit Planets** from the menu to bring them back.

After a crash, Planets restarts and restores your layout unless it crashed within 15 seconds of launch. If macOS revokes Accessibility access, Planets pauses until you grant it again.

## Review Config

**Review Config…** appears in the main Planets menu when there’s something to review. The badge shows conflicts, available auto-fixes, or warnings. You can also run `planet config check` to see conflicts and warnings.

- **Auto-fixes** start checked. If you like having a gap around a single window, uncheck **Use smart gaps**. The appearance cleanup comments out the unused `[appearance]` section.
- **Conflicts** require a choice. Select the line to keep and Planets comments out the others. If a duplicate key prevents loading, Planets keeps the last working settings until your changes pass validation.
- **Warnings** that require a manual edit are listed separately. Choose **Open Config** to edit the file.

The **Apply** button shows how many fixes you selected. Click it to save them together. Planets validates the changes, checks that the file still matches the version you reviewed, saves a `.bak` copy beside it, and reloads the config. To undo the changes, copy the contents of that backup into your config and save.

## Upgrading from 0.2.0

A single tiled window now fills the available space by default. Your configured gaps return when a second window tiles. To keep the outer gap even with one window, set `smart_gaps = false` next to `gaps` in your config. If the setting is already there, edit that line.

## Upgrading from 0.1.1

Your existing config still loads. Planets no longer draws the focus glow or workspace overlay. Use **Review Config…** to comment out the old `[appearance]` section, or remove it by hand.

The default shortcuts now cover workspaces, focus, moving windows, and the menu. If your shortcut modifier already includes Shift (including Hyper and Meh), the number keys and H J K L navigate. Assign movement to separate keys in `[shortcuts]`, for example `"mod+f1" = "move-to-workspace 1"`.

<details>
<summary>Restore shortcuts from 0.1.1</summary>

Copy the bindings you want into your existing `[keys]` or `[shortcuts]` section, or add the section below. Skip any chord you already use. If your modifier includes Shift, choose a different key for each shifted variant.

```toml
[shortcuts]
"mod+tab" = "workspace back"
"mod+leftbracket" = "workspace prev"
"mod+rightbracket" = "workspace next"
"mod+f" = "zoom toggle"
"mod+shift+space" = "float toggle"
"mod+t" = "toggle-split"
"mod+minus" = "resize width -60"
"mod+equal" = "resize width +60"
"mod+shift+minus" = "resize height -60"
"mod+shift+equal" = "resize height +60"
"mod+0" = "balance"
"mod+comma" = "focus-monitor prev"
"mod+period" = "focus-monitor next"
"mod+shift+comma" = "move-to-monitor prev"
"mod+shift+period" = "move-to-monitor next"
"mod+shift+q" = "close"
"mod+shift+m" = "restore"
"mod+shift+c" = "reload"
"mod+x" = "scratchpad toggle"
"mod+shift+x" = "move-to-scratchpad"
```

</details>
