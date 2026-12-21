<p align="center"><img src="brand/banner.png" alt="Shipshape: check your Roblox game before players do"></p>

# Shipshape

**Check your Roblox game before you launch.** A Roblox Studio plugin that finds exploitable remotes, broken
developer-product purchases and unsafe DataStore saves. You get a score out of 100, and clicking an issue opens the script at that line.

[![Tests](https://github.com/Vangeli100/shipshape/actions/workflows/tests.yml/badge.svg)](https://github.com/Vangeli100/shipshape/actions/workflows/tests.yml)
[![Discord](https://img.shields.io/badge/Discord-join-5865F2)](https://discord.gg/Nwfknayewn)
[![Creator Store](https://img.shields.io/badge/Roblox-Creator%20Store-B8342A)](https://create.roblox.com/store/asset/128158837676430/Shipshape)

- Get it: [Roblox Creator Store](https://create.roblox.com/store/asset/128158837676430/Shipshape)
- Website: https://vangeli100.github.io/shipshape/
- Discord: https://discord.gg/Nwfknayewn
- TikTok: [@getshipshape](https://www.tiktok.com/@getshipshape)

This version is free and open source (MIT), and it stays that way.

## Why I made this
I script Roblox games and make UI for them. The first plugin I started was a save system, but ProfileStore already does that well, and it's free.

While I was working on it, I kept reading about the same three problems: remotes that exploiters can use, purchases that break, and saves that get wiped. I couldn't find a plugin that checks your own scripts for all three, so I made one.

## Free and Pro
Shipshape Pro is a separate plugin with deeper checks. It will cost $14.99 and it's coming soon. Pro adds:
- Tracking values a player sends through your scripts and modules into coins, saves, damage and teleports
- An exploit tester that fires your own remotes with bad values in a Studio playtest (never in live games)
- A remote map, a model scanner, and 16 more checks (NaN bypasses, unfiltered chat, secrets in code, and more)

Pro's code isn't in this repo. Everything in this repo stays free.

## What it checks
| Rule | Severity | Finds |
|---|---|---|
| S1 | medium | Remote handlers that use client arguments without `typeof` checks |
| S2 | high | Remotes that let the client choose how much it gets (`Coins.Value += amount`) |
| S3 | medium | The server calling `InvokeClient` |
| S4 | high / medium | Backdoor patterns: `loadstring`, `require(<asset id>)`, `getfenv`/`setfenv` |
| S5 | medium | LocalScripts changing leaderstats |
| L1 | low | A file that looks like a trusted library (ProfileStore, Promise, t...) but doesn't match any released version |
| M1 | high / medium | Purchases granted from `PromptProductPurchaseFinished`, or products sold with no `ProcessReceipt` |
| M2 | medium | `ProcessReceipt` that never tracks `PurchaseId` |
| M3 | medium | `ProcessReceipt` set in more than one script |
| M4 | high | `LocalPlayer` used inside a server `ProcessReceipt` |
| D1 | medium | `SetAsync` that can overwrite newer data (one finding per script, with a count) |
| D2 | high | DataStore calls with no `pcall` or retry |
| D3 | medium | Saving on `PlayerRemoving` with no `BindToClose` |
| D4 | medium | Saving under `player.Name` instead of `player.UserId` |
| P1 | low | Old `wait`/`spawn`/`delay`. **One-click fix** to `task.*` |
| P2 | high | `while true do` loops that never wait |
| P3 | low | `Instance.new(class, parent)` |
| A1 | low | Animations loaded on the Humanoid instead of the Animator |

Purchase rules follow Roblox's own receipt-audit guidance. Score: 100, minus 15 per high, 6 per medium, and up to 10 for low.
These are pattern checks, not a full code review. A clean score doesn't make a game exploit-proof.

### Quiet on good code
- Trusted libraries are skipped, but only real ones. ProfileStore, ProfileService, DataStore2, Lapis, Promise and t are skipped when the code matches a released version exactly (I check a SHA-256 hash against every version in each library's history, made by `tools/library_hashes.py`). Backdoors often pretend to be popular modules, so a file that looks like one but was changed gets an L1 warning and still gets the exploit checks. Suphi's DataStore Module gets the exploit checks too, since I don't have its versions yet. A game that includes a session-locking library counts as handling shutdown saves.
- Strings and comments never trigger rules, and method *definitions* like `function Profile:SetAsync()` aren't calls.
- A call inside `pcall(function() … end)`, or inside a function that's called through `pcall`/`retry` anywhere in the script, counts as wrapped.
- You can add `-- shipshape: ignore D1` (on the line or the line above), `-- shipshape: ignore` (all rules), `-- shipshape: ignore-file`, or **Hide in this script** in the plugin. Comments in code can't hide a backdoor warning (S4), because a bad free model could include them too. Use Hide for that.

## Command line and GitHub Action
For Rojo projects. Both run `src/Rules.luau`, the same file the plugin uses, so you get the same results.

You need Python 3.9 or newer and [`luau`](https://github.com/luau-lang/luau/releases) on your PATH:
```
git clone https://github.com/Vangeli100/shipshape
python3 shipshape/cli/shipshape.py path/to/your/game
```
Files are read the way Rojo names them: `.server.luau` is a Script, `.client.luau` is a LocalScript, and anything else is a ModuleScript. If the folder has a `default.project.json`, only the paths in it are checked.

- `--format text`, `json` or `sarif`, and `--output FILE`
- `--fail-on high` (the default), `medium`, `low` or `never`
- `--disable P1`, `--ignore 'old/*'`, `--min-severity medium`
- Exit code 0 means nothing at that severity, 1 means it found something, 2 means the check couldn't run
- Wally's package folders are skipped, and it tells you how many files that was. Add `--packages` to check them too.

You can keep the same settings in `shipshape.json`:
```json
{ "failOn": "high", "minSeverity": "low", "disable": ["P1"], "ignore": ["old/*"] }
```

To check every pull request, save this as `.github/workflows/shipshape.yml`:
```yaml
name: Shipshape
on:
  push:
    branches: [main]
  pull_request:
permissions:
  contents: read
  security-events: write
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - id: shipshape
        uses: Vangeli100/shipshape@v0.9.0
        with:
          paths: .
          fail-on: high
      - uses: github/codeql-action/upload-sarif@v3
        if: always() && steps.shipshape.outputs.sarif-file != ''
        with:
          sarif_file: ${{ steps.shipshape.outputs.sarif-file }}
```
The last step shows the findings in the Security tab. That's free for public repos. For a private repo without GitHub Code Security, delete the last step and the `security-events` line.

## Plugin features
- Score with a verdict: *No big risks found*, *Fix these before launch*, or *Not safe to launch yet*.
- **Issues**, **Checks** and **Settings** tabs.
- Filter by severity, search, open the script at the line. **Fix it** for quick-fixable issues, and **Fix all** when there are several. Every changed line is shown first. To undo one, open that script and press Ctrl+Z (Cmd+Z on a Mac). 0.9.2 adds an Undo button.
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
The plugin is plain Luau you can read. `tests/safety_check.py` runs on every push and fails if the plugin's code uses HttpService, `loadstring`, `require(id)`, InsertService, MarketplaceService, TeleportService, MessagingService or DataStoreService. Only install it from the [Creator Store page](https://create.roblox.com/store/asset/128158837676430/Shipshape) (by Vangeli100).

## Install
Press **Get** on the [Creator Store page](https://create.roblox.com/store/asset/128158837676430/Shipshape), then open Studio. Shipshape appears in the Plugins tab and updates itself.

## Develop
```
luau tests/run.luau            # 62 rule tests (no Studio needed)
python3 tests/run_fixtures.py  # the website demo must match the real rules
python3 tests/run_cli.py       # command line tests
python3 tests/safety_check.py  # no web requests, outside code, purchases or teleports
python3 tools/build_plugin.py  # build dist/Shipshape.rbxmx (--install: into Studio, for testing)
python3 tools/make_icons.py    # redraw brand/ icons
```
Every rule needs a "fires on bad code" test and a "quiet on fixed code" test. False alarms cost more trust than missed issues.

Made by Vangeli100. Not affiliated with Roblox Corporation.
