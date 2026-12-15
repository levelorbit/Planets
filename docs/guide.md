# Updates and recovery

The [installer](../install.sh) downloads the latest release, checks its code signature, and opens Planets. It uses `/Applications` or `~/Applications` and links `planet` into a writable directory on your `PATH` when it can. Release builds are signed but haven’t been notarized by Apple.

Planets checks for updates daily. When an update is ready, Planets waits for a minute of inactivity, then restarts with your layout intact. To update manually, set `auto_update = false` near the top of your config and run the installer again when you want to update.

## If a window goes missing

Press **⌥B** and choose **Find Window…**. Type part of an app name or window title. You can combine words, such as `Safari docs`. The number on the right shows the workspace. Use **↑** and **↓** to select a result and **Return** to open it, or click the result.

When more than five windows span several apps, select an app to see its windows, or type to search across apps immediately. Click the magnifying glass to filter by workspace. **Page Up** and **Page Down** move five rows at a time. **Esc** clears the search, goes back to the app list, or closes the finder.

Hidden and minimized windows appear here too. Planets also looks for panels outside the layout, including settings windows from menu bar apps. Selecting an off-screen panel brings it back into view.

Planets keeps windows from inactive workspaces off-screen. If you force quit Planets, reopen it and choose **Quit Planets** from the menu to bring them back.

After a crash, Planets restarts and restores your layout unless it crashed within 15 seconds of launch. If macOS revokes Accessibility access, Planets pauses until you grant it again.

## Review Config

**Review Config…** appears in the main Planets menu when there’s something to review. The badge shows conflicts, available auto-fixes, or warnings. You can also run `planet config check` to see conflicts and warnings.

- **Auto-fixes** start checked. Clear any you want to skip. Smart gaps remove the outer gap around a single tiled window. Appearance cleanup comments out the unused `[appearance]` section.
- **Conflicts** require a choice. Select the line to keep and Planets comments out the others. If a duplicate key prevents loading, Planets keeps the last working settings until your changes pass validation.
- **Warnings** that require a manual edit are listed separately. Choose **Open Config** to edit the file.

Choose **Apply** to save the selected fixes together. Planets validates the changes, checks that the file still matches the version you reviewed, saves one `.bak` copy beside it, and reloads the config. To undo the changes, copy the contents of that backup into your config and save. **Cancel** closes the review without saving.

## Upgrading from 0.1.1

Your existing config still loads. Planets no longer draws the focus glow or workspace overlay. Remove the old `[appearance]` section to clear the warning from `planet config check`.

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
