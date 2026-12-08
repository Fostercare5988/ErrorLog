# !ErrorLog

Keeps every Lua error and finds out what makes the game stutter.

For **World of Warcraft 1.12.1** with [ClassicAPI](https://github.com/brues-code/ClassicAPI).

- **Errors without pop-ups.** Every Lua error from every addon is saved across sessions: the message, where it failed, the values of the variables there, the addon, the zone, the first and last time and how often. One chat line says a new one came in; a small red counter shows how many you have not read. ClassicAPI's error window never opens.
- **Errors while loading too.** The `!` in the folder name makes it load before every other addon, so their load errors are caught as well.
- **What each addon costs.** The game counts every addon's script time by itself, all the time. The stutter report shows each addon's longest frame, its average per frame and how many of its frames took 100 ms or more since the game started. You don't need to turn anything on for this.
- **Stutter profiler.** Turn it on when you want to find a stutter. Every frame over 100 ms is saved with the zone and whether you were in a group or in combat: how much of the frame was addon code and which addons and lines ran, the events of that frame, the longest pause with no script running, whether a Lua garbage collection ran and inside which addon, and which settings page opened in it (and whether that was its first time since you logged in). It also lists each addon's CPU and new Lua memory per second, the handlers that make the most memory and every single call over 5 ms. The game's own interface scripts are timed too, clicks and the layout a window does when it opens among them.
- **Copy with one click.** The window shows the errors newest first, or the stutter report; **Copy** puts the page on the clipboard as plain text.

## Install

[Download ErrorLog](https://github.com/Fostercare5988/ErrorLog/releases/latest/download/ErrorLog.zip) and extract it into `Interface/AddOns/`. The folder must be `Interface/AddOns/!ErrorLog/`, with the `!`.

## Use

| Command | Does |
| --- | --- |
| `/err` | The errors, newest first |
| `/err clear` | Forget every saved error |
| `/lag` | The stutter report |
| `/lag on` / `/lag off` | Start or stop the stutter profiler (the UI reloads) |
| `/lag clear` | Forget the stutter data |

The warning sign on the minimap: **click** for the errors, **right-click** for the stutter report, **drag** to move it. **Game Menu > AddOn Options > !ErrorLog** has the profiler switch, the minimap button switch and both pages.

The profiler slows the game a little while it is on; leave it off when you are not measuring. A small orange **P** on screen reminds you that it is on.

## What it calls

ClassicAPI: `C_AddOnProfiler`, `GetCallstackHeight`, `GetErrorCallstackHeight`, `debuglocals`, `_classicapi_GcTagOf`, `HookScript` with its intrinsic binding types, `HasScript`, `GetSourceLocation`, `GetDebugName`, `securecall`, `CopyToClipboard`, `GetEventCPUUsage`, `GetStringHeight`, `C_Timer`, the Settings window and its `Settings.CategoryChanged` callback.

The client: `seterrorhandler`, `debugstack`, `debugprofilestop`, `gcinfo`, `EnumerateFrames`, `hooksecurefunc`, the zone and group reads.

With the profiler off, nothing runs until an error happens; at logout it saves the game's own counts.
