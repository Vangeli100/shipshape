# Changelog
## 0.3.0 (2026-12-08)

Quality-of-life update.

- **Why?** on every issue shows a short risky vs safer code example.
- **Ignore here** writes `-- shipshape: ignore RULE` above the line for you (Ctrl+Z undoes it). It adds to an existing ignore comment instead of stacking new ones.
- **Rules** page: turn any of the 15 checks on or off, saved per place. Turned-off checks don't count towards the score.
- **New** tag on issues that weren't there at the last check, and the score change since your last check of this place.
- **More** menu: check only the selected scripts and folders, group issues by script (folding groups), compact view, auto-check on/off, export report, unhide everything.
- Hidden issues no longer count towards the score.
- Keyboard shortcuts: "Shipshape: Check game", "Check selection" and "Show or hide" can be bound in File > Advanced > Customize Shortcuts.
- Rules engine: `Rules.RULES` catalogue, `Rules.score`, `Rules.findingKey`, `Rules.insertIgnore`, and `options.disabled` for `Rules.scan`. 40 tests, including one proving every "safer" example passes its own rule.
- **Tested in Roblox Studio (2026-12-08):** the plugin loaded without errors in a fresh place, editing a script re-ran the check automatically, and the 9 planted issues showed with the right buttons (score 14). Clicking the new buttons by hand wasn't possible this session (the Studio window was on another full-screen Space). Their editing logic is covered by the tests.

## 0.2.0 (2026-12-08, unreleased)
- **Fewer false alarms.** Real ProfileStore scored 31 in v0.1 (7 false alarms); it now scores 100. With its header removed so library
  detection can't help, it still scores 94, thanks to the new code understanding:
  - strings and comments are ignored (a lexer, not just comment stripping)
  - method definitions (`function Profile:SetAsync()`) and calls to a script's own same-named methods aren't treated as DataStore calls
  - `pcall` around a whole function body, and named functions called through `pcall`/`retry`, count as wrapped
  - trusted libraries are skipped; a session-locking library counts as handling BindToClose
  - D3 only counts real saves (Set/Update/IncrementAsync), not any `...Async` call
- New rules: P2 (`while true do` with no wait), P3 (`Instance.new` parent arg), S4 also flags `getfenv`/`setfenv`.
- D1 and P1 report once per script with a count.
- Ignore comments: `-- shipshape: ignore [rules]`, `-- shipshape: ignore-file`.
- Plugin rebuilt: Studio theme support, verdict, severity filters, search, Fix it (undoable), Hide in this script, auto-check, export report, skipped/ignored footer.
- `tools/build_plugin.py` builds the .rbxmx directly (no copy-paste into Studio). `tools/make_icons.py` draws the icon.
- Website in `docs/` with a live demo backed by `tests/fixtures` (checked by `tests/run_fixtures.py`).
- 35 rule tests + fixture test.
- **Verified in Roblox Studio (2026-12-08):** with the sample game plus the real ProfileStore module, the rules gave score 14 and all 9 planted issues
  in about 4 ms, and ProfileStore was skipped as trusted. The plugin window loaded in dark theme without errors. The severity filter and Fix it
  (`wait(1)` -> `task.wait(1)`, then an automatic re-check) both worked.
- Studio testing found that the "a session library handles shutdown" shortcut hid a real D3 on another script. Removed it, with a test.
- The header and footer text fixes (shorter summary, "Auto: on", "trusted library") are built but not yet seen in Studio, which only reloads plugins on restart.

## 0.1.0 (2026-12-08, unreleased)
- 12 rules across security (S1–S5), monetization (M1–M3), data (D1–D3) and code health (P1). Score out of 100.
- Dock widget: score, summary, clickable findings that open the script at the line.
- 18 tests. Dogfooded on SafeSave: found a false alarm (retry wrappers), now fixed.
- Purchase rules realigned with Roblox's own `rbx-process-receipt-misuse` guidance: M1 split (PromptProductPurchaseFinished grant = high, no ProcessReceipt = medium), M2/M3 now medium, new M4 (LocalPlayer in server ProcessReceipt). 20 tests.
- **Ran in real Roblox Studio (2026-12-08)** on a 5-script sample game with planted mistakes: score 14/100, every planted issue caught, no false alarm on the correctly written script.
- Plugin dock widget not yet clicked through by a person (needs "Save as Local Plugin").
