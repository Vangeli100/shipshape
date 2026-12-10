<p align="center"><img src="brand/banner.png" alt="Shipshape: check your Roblox game before players do"></p>

# Shipshape

**Check your Roblox game before you launch.** A Roblox Studio plugin that finds exploitable remotes, broken
developer-product purchases and unsafe DataStore saves. You get a score out of 100, and clicking an issue opens the script at that line.

[![Tests](https://github.com/Vangeli100/shipshape/actions/workflows/tests.yml/badge.svg)](https://github.com/Vangeli100/shipshape/actions/workflows/tests.yml)
[![Latest release](https://img.shields.io/github/v/release/Vangeli100/shipshape)](https://github.com/Vangeli100/shipshape/releases/latest)
[![Discord](https://img.shields.io/badge/Discord-join-5865F2)](https://discord.gg/Nwfknayewn)
[![Creator Store](https://img.shields.io/badge/Roblox-Creator%20Store-B8342A)](https://create.roblox.com/store/asset/128158837676430/Shipshape)

**Get it:** [Roblox Creator Store](https://create.roblox.com/store/asset/128158837676430/Shipshape) · **Download:** [latest release](https://github.com/Vangeli100/shipshape/releases/latest) · **Website:** https://vangeli100.github.io/shipshape/ · **Discord:** https://discord.gg/Nwfknayewn

Free for now. It may become paid later.

## What it checks
| Rule | Severity | Finds |
|---|---|---|
| S1 | medium | Remote handlers that use client arguments without `typeof` checks |
| S2 | high | Remotes that let the client choose how much it gets (`Coins.Value += amount`) |
| S3 | medium | The server calling `InvokeClient` |
| S4 | high / medium | Backdoor patterns: `loadstring`, `require(<asset id>)`, `getfenv`/`setfenv` |
| S5 | medium | LocalScripts changing leaderstats |
| M1 | high / medium | Purchases granted from `PromptProductPurchaseFinished`, or products sold with no `ProcessReceipt` |
| M2 | medium | `ProcessReceipt` that never tracks `PurchaseId` |
| M3 | medium | `ProcessReceipt` set in more than one script |
| M4 | high | `LocalPlayer` used inside a server `ProcessReceipt` |
| D1 | medium | `SetAsync` that can overwrite newer data (one finding per script, with a count) |
| D2 | high | DataStore calls with no `pcall` or retry |
| D3 | medium | Saving on `PlayerRemoving` with no `BindToClose` |
| P1 | low | Old `wait`/`spawn`/`delay`. **One-click fix** to `task.*` |
| P2 | high | `while true do` loops that never wait |
| P3 | low | `Instance.new(class, parent)` |

Purchase rules follow Roblox's own receipt-audit guidance. Score: 100, minus 15 per high, 6 per medium, and up to 10 for low.
These are pattern checks, not a full code review. A clean score doesn't make a game exploit-proof.

### Quiet on good code
- **Trusted libraries are skipped:** ProfileStore, ProfileService, DataStore2, Suphi's DataStore Module, Lapis and Promise. A game that includes a session-locking library counts as handling shutdown saves.
- **Understands code, not just text:** strings and comments never trigger rules, and method *definitions* like `function Profile:SetAsync()` aren't calls.
- **Sees wrappers:** a call inside `pcall(function() … end)`, or inside a function that's called through `pcall`/`retry` anywhere in the script, counts as wrapped.
- **You decide:** `-- shipshape: ignore D1` (on the line or the line above), `-- shipshape: ignore` (all rules), `-- shipshape: ignore-file`, or **Hide in this script** in the plugin.

## Plugin features
- Score with a verdict: *No big risks found*, *Fix these before launch*, or *Not safe to launch yet*.
- **Issues**, **Checks** and **Settings** tabs.
- Filter by severity, search, open the script at the line. **Fix it** for quick-fixable issues, and **Fix all** when there are several (one undo step).
- **Show safer code** shows a risky vs safer example for each issue. **Ignore here** adds `-- shipshape: ignore RULE` above the line. **Hide** hides an issue without touching code.
- **Suggestions** based on your code (ProfileStore, the t library, Rojo and Selene). They never change the score.
- A **"Shipshape can't check these"** list of things to test yourself.
- Checks only when you press Check. If scripts change afterwards, a **New update** notice says which.
- **New** tag on issues since the last check, plus the score change.
- Settings: check while typing (off by default), group by script, compact cards, show suggestions, show the can't-check list, show hidden issues, animations, export report, check selected scripts, unhide all, reset.
- Checks tab: turn checks on or off per place; right-click one to see risky and safer code.
- Bindable shortcuts: File > Advanced > Customize Shortcuts, search "Shipshape".
- Follows the Studio light or dark theme, and adapts to narrow windows.

## Is it safe?
The plugin is plain Luau you can read. `tests/safety_check.py` runs on every push and fails if the plugin's code uses HttpService, `loadstring`, `require(id)`, InsertService, MarketplaceService, TeleportService, MessagingService or DataStoreService, or if `docs/download/Shipshape.rbxmx` isn't byte-for-byte the plugin built from `src/`. The download's SHA-256 is in `docs/download/Shipshape.rbxmx.sha256`.

## Install
1. Press **Get** on the [Creator Store page](https://create.roblox.com/store/asset/128158837676430/Shipshape), then open Studio. Shipshape appears in the Plugins tab and updates itself.
2. Or by file: download `docs/download/Shipshape.rbxmx` (or run `python3 tools/build_plugin.py`), open **Plugins → Plugins Folder** in Studio and move the file there.

## Develop
```
luau tests/run.luau            # 48 rule tests (no Studio needed)
python3 tests/run_fixtures.py  # the website demo must match the real rules
python3 tests/safety_check.py  # no web requests, outside code, purchases or teleports
python3 tools/build_plugin.py  # build dist/Shipshape.rbxmx (--install: into Studio, --publish: into docs/download)
python3 tools/make_icons.py    # redraw brand/ icons
```
Every rule needs a "fires on bad code" test and a "quiet on fixed code" test. False alarms cost more trust than missed issues.

Made by Vangeli100. Not affiliated with Roblox Corporation.
