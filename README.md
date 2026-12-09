<p align="center"><img src="brand/icon-256.png" width="96" alt="Shipshape logo: a ship's load line"></p>

# Shipshape

**Check your Roblox game before you launch.** A Roblox Studio plugin that finds exploitable remotes, broken
developer-product purchases and unsafe DataStore saves. You get a score out of 100, and clicking an issue opens the script at that line.

**Website:** https://axorindev.github.io/shipshape/ · **Download:** [Shipshape.rbxmx](docs/download/Shipshape.rbxmx) (free beta)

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
- Score with a verdict: *Ready to launch*, *Fix these before launch*, or *Not safe to launch yet*.
- Filter by severity, search issues, open the script at the line, **Fix it** for quick-fixable issues (undo with Ctrl+Z).
- Checks only when you press Check. If scripts change afterwards, a **New update** notice says which, with a Check again button. Reads unsaved editor text.
- Loading bar, animated score and gauge, toasts that confirm each action.
- **Why?** shows a risky vs safer code example for each issue.
- **Ignore here** adds `-- shipshape: ignore RULE` above the line for you. **Hide** hides an issue for that script without touching code.
- **Rules** page: turn checks on or off per place.
- **New** tag on issues since the last check, plus the score change.
- **More** menu: check selected scripts only, group by script, compact view, check while typing (off by default), export report, unhide everything.
- Bindable shortcuts: File > Advanced > Customize Shortcuts, search "Shipshape".
- Export a text report (a temporary ModuleScript in ServerStorage that is never saved with the place).
- Follows the Studio light or dark theme.

## Install
1. Download `docs/download/Shipshape.rbxmx` (or run `python3 tools/build_plugin.py`).
2. In Studio, open **Plugins → Plugins Folder** and move the file there. Shipshape appears in the Plugins tab.

## Develop
```
luau tests/run.luau            # 35 rule tests (no Studio needed)
python3 tests/run_fixtures.py  # the website demo must match the real rules
python3 tools/build_plugin.py  # build dist/Shipshape.rbxmx (--install copies it to Studio's plugin folder)
python3 tools/make_icons.py    # redraw brand/ icons
```
Every rule needs a "fires on bad code" test and a "quiet on fixed code" test. False alarms cost more trust than missed issues.

Made by Socket Studio. Not affiliated with Roblox Corporation.
