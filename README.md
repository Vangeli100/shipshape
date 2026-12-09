# Shipshape: pre-launch check for Roblox games

A Studio plugin. Click **Check game** and Shipshape reads every script in your place, gives a score out of 100, and lists issues
you can click to jump straight to the line. It never edits, deletes or uploads anything.

## What it checks (v0.1)
Purchase rules follow Roblox's own receipt-audit guidance (the `rbx-process-receipt-misuse` Studio skill).

| Rule | Severity | Finds |
|---|---|---|
| S1 | medium | RemoteEvent handlers that use client arguments without `typeof` checks |
| S2 | high | Handlers that write a client-sent value into a `.Value` (e.g. `Coins.Value += amount`) |
| S3 | medium | Server calling `InvokeClient` (a client can hang the server) |
| S4 | high | `loadstring` or `require(<asset id>)`, the usual backdoor patterns |
| S5 | medium | LocalScripts changing leaderstats (won't save or replicate) |
| M1 | high / medium | Purchases granted from `PromptProductPurchaseFinished` (Store-tab buyers get nothing), or products sold with no `ProcessReceipt` |
| M2 | medium | `ProcessReceipt` that never tracks `PurchaseId` (double grants) |
| M3 | medium | `ProcessReceipt` set in more than one script (only one works) |
| M4 | high | `Players.LocalPlayer` used inside a server `ProcessReceipt` (always nil) |
| D1 | medium | `SetAsync` on player data (recommends UpdateAsync / ProfileStore) |
| D2 | high | DataStore calls with no `pcall` / retry wrapper nearby |
| D3 | medium | Saving on PlayerRemoving without `BindToClose` |
| P1 | low | Deprecated `wait`/`spawn`/`delay` (capped at -10 total) |

Score: 100, minus 15 per high, 6 per medium, and up to 10 for low issues.
These are pattern checks, not a full code review. A clean score doesn't mean a game is exploit-proof.

## Build the plugin in Studio
1. In any place, create a Folder `Shipshape` in ServerStorage.
2. Inside it, add a **Script** named `Main` (paste `src/Main.server.luau`) and a **ModuleScript** named `Rules` (paste `src/Rules.luau`).
3. Right-click the folder › **Save as Local Plugin…** The Shipshape button appears in the Plugins tab.
4. To sell: right-click › **Publish as Plugin…**, then set the USD price in the Creator Store (needs the parent's seller onboarding, A001).

## Develop
`make test` runs 18 rule tests in the `luau` CLI (no Studio needed). Every new rule needs a "fires on bad code" and a
"quiet on fixed code" test. False alarms cost more trust than missed issues.
