<p align="center"><img src="brand/icon-256.png" width="96" alt="Shipshape logo"></p>

# Shipshape

[![tests](https://github.com/Vangeli100/shipshape/actions/workflows/tests.yml/badge.svg)](https://github.com/Vangeli100/shipshape/actions/workflows/tests.yml)

**Find the bugs in your Roblox game before your players do.**

Shipshape is a free Roblox Studio plugin. It looks through your scripts for the stuff that breaks games after launch: remotes exploiters can abuse, purchases that don't go through, and data that doesn't save. You get a score out of 100, and clicking an issue takes you straight to that line.

**Website:** https://vangeli100.github.io/shipshape/
**Download:** [latest release](https://github.com/Vangeli100/shipshape/releases/latest) (free beta)

## Install

1. Download `Shipshape.rbxmx` from the [latest release](https://github.com/Vangeli100/shipshape/releases/latest).
2. In Studio, open **Plugins → Plugins Folder** and drop the file in.
3. Restart Studio. Shipshape shows up in the Plugins tab. Hit **Check game**.

## What it checks

| Check | How bad | What it looks for |
|---|---|---|
| S1 | medium | Remote handlers that use what the client sends without checking its type |
| S2 | high | Remotes where the client picks how much it gets (`Coins.Value += amount`) |
| S3 | medium | The server calling `InvokeClient` |
| S4 | high / medium | Backdoor patterns: `loadstring`, `require(<asset id>)`, `getfenv`/`setfenv` |
| S5 | medium | LocalScripts changing leaderstats |
| M1 | high / medium | Purchases given out in `PromptProductPurchaseFinished`, or products sold with no `ProcessReceipt` |
| M2 | medium | A `ProcessReceipt` that never tracks `PurchaseId` |
| M3 | medium | `ProcessReceipt` set in more than one script |
| M4 | high | `LocalPlayer` used inside a server `ProcessReceipt` |
| D1 | medium | `SetAsync` that can overwrite newer data |
| D2 | high | DataStore calls with no `pcall` or retry |
| D3 | medium | Saving on `PlayerRemoving` but not in `BindToClose` |
| P1 | low | Old `wait`/`spawn`/`delay`. One-click fix, and you see the change first |
| P2 | high | `while true do` loops that never wait |
| P3 | low | `Instance.new(class, parent)` |
| A1 | low | Animations loaded on the Humanoid instead of the Animator |

The purchase checks follow Roblox's own receipt guidance. The score starts at 100 and drops 15 for each high issue, 6 for each medium, and up to 10 total for low ones.

These are pattern checks, not a full code review. A good score doesn't mean your game can't be exploited. Still test with more than one player.

## It won't spam you

- **Skips the libraries you already use:** ProfileStore, ProfileService, DataStore2, Suphi's DataStore Module, Lapis and Promise.
- **Reads code, not just text:** strings and comments never set it off, and defining `function Profile:SetAsync()` isn't the same as calling it.
- **Gets your wrappers:** a call inside `pcall`, or inside a function you call through `pcall` or a retry helper, counts as safe.
- **You're in charge:** put `-- shipshape: ignore D1` on the line or the line above, `-- shipshape: ignore` for every check, or `-- shipshape: ignore-file`. You can also hide an issue or turn a check off for one place.

## What's in the plugin

- A score and a plain verdict: *No big risks found*, *Fix these before launch*, or *Not safe to launch yet*.
- Filter by how bad, search, and open the script at the exact line.
- **Fix it** and **Fix all** for the simple stuff. You see every line that will change first, and Ctrl+Z (Cmd+Z on Mac) undoes it. If a fix could change how your script behaves, Shipshape explains it instead of making it.
- **Show safer code** puts the risky code next to a safer version.
- Your score history for each place, so you can see it go up.
- It only checks when you ask. If you edit a script after, a small "New update" note tells you which one.
- Zoom, compact cards, Mac or Windows shortcuts, and it follows Studio's light or dark theme.
- Shortcuts you can bind: File → Advanced → Customize Shortcuts, then search "Shipshape".

## Is it safe?

The plugin is plain Luau, so you can read every line. A test runs on every update ([see the runs](https://github.com/Vangeli100/shipshape/actions/workflows/tests.yml)) and fails if the plugin ever uses HttpService, `loadstring`, `require(id)`, InsertService, MarketplaceService, TeleportService, MessagingService or DataStoreService. It also checks that the download is built from this code, byte for byte. The checksum is in `docs/download/Shipshape.rbxmx.sha256`.

## Working on it

```
luau tests/run.luau            # rule tests, no Studio needed
python3 tests/run_fixtures.py  # the website demo has to match the real checks
python3 tests/safety_check.py  # no web requests, outside code, purchases or teleports
python3 tools/build_plugin.py  # build dist/Shipshape.rbxmx (--install puts it in Studio, --publish updates docs/download)
```

Every check needs a test that it catches bad code and a test that it stays quiet on fixed code. A false alarm costs more trust than a missed issue.

## License

MIT. See [LICENSE](LICENSE).

Made by Vangeli100. Not affiliated with Roblox Corporation.
