# Changelog
## 0.9.2 (not on the Creator Store yet)
- The GitHub Action now works on macOS and Windows runners too, not just Linux. It downloads the matching Luau build and checks its SHA-256 the same way.
- New: an Undo button after Fix it, Fix all and Ignore here. Studio keeps script edits out of its normal undo list, so Ctrl+Z only undid a fix while that script was open in front. The button always works, and it leaves a script alone if you edited it after the fix.
- Fixed: if another tool like Rojo changed a script that was open in a tab, Shipshape read the old text and could miss an issue.
- "Check the limits fit your game" only shows on fixes that add limits.
- Light theme: cards and grey buttons now stand out. They were white on white, so Show safer code looked like plain text.

## 0.9.1 (2026-12-20)
- The L1 example now describes the bad line in words. It had a real line of backdoor code in it as text, and I thought that was why Roblox took 0.9.0 off the Creator Store. 0.9.1 was taken down too, then Roblox restored it unchanged after an appeal, so I don't know the exact reason. Shipshape never ran that line.
- New test: the plugin's own files can't have code like that in them, not even in an example.

## 0.9.0 (2026-12-20)
- New: a command line version (`cli/shipshape.py`) that checks a Rojo project with the same rules file the plugin uses. It writes text, JSON or SARIF, and has a config file.
- New: a GitHub Action, so a pull request can fail when it adds a risky remote or an unsafe save. Findings can show up in GitHub's Security tab.
- Fixed a false alarm: D2 no longer flags `HttpService:GetAsync` as a DataStore call.
- Fixed a false alarm: S1 now accepts `local n = tonumber(arg)` followed by `if not n`.
- I found both false alarms by running Shipshape on open source Roblox games.

## 0.8.0 (2026-12-20)
- New check D4: player data saved under the player's name. Names can change, and then the old save is never found. Use `player.UserId`.
- A1 now has a 1-click fix: `humanoid:LoadAnimation(anim)` becomes `humanoid:WaitForChild("Animator"):LoadAnimation(anim)`.
- Fixed the sample game so it also sets up players who joined before the script ran.
- Shipshape Pro (coming soon) now has its own navy and gold look, a toolbar icon with a plus, safer code shown on every issue, 1-click fixes that add the missing checks to a remote handler, and two more Pro checks.

## 0.7.0 (2026-12-20)
- **Security fix:** a script could get Shipshape to skip it by putting a library name like "MAD STUDIO ProfileService" in a comment, which also skipped the backdoor check. Now a library is only skipped when its code matches a released version exactly (SHA-256 of 465 known versions of ProfileStore, ProfileService, DataStore2, Lapis, Promise and t).
- New check L1: a file that looks like a trusted library but was changed. It still gets the exploit checks (S1 to S5).
- `-- shipshape: ignore` and `ignore-file` comments can no longer hide a backdoor warning (S4). Hide in the plugin still works.
- New shortcut: "Shipshape: Export report" (File > Advanced > Customize Shortcuts).
- About now explains the free version and Shipshape Pro (coming soon, $14.99, a separate plugin).

## 0.6.1 (2026-12-09)
- The backdoor rule's example is now described in words, so the plugin no longer contains code that looks like a backdoor.
- About now says Shipshape is free for now and may become paid later.

## 0.6.0 (2026-12-09), first public release
- Free for now; it may become paid later. Coming to the Creator Store soon.

- **Fixes can't break your scripts.** Fix it and Fix all now show the exact lines that will change before anything is edited. A fix never changes how many lines a script has, and Shipshape won't offer a 1-click fix when the old call's return value is used (`local dt = wait()`), when a script makes its own `wait`, `spawn` or `delay`, or when the script changed since the check.
- `spawn()` now becomes `task.defer()`, which keeps the same timing, instead of `task.spawn()`.
- New check A1 for animators: animations loaded on the Humanoid instead of the Animator.
- Mac support: shortcuts say Cmd+Z on a Mac. Shipshape switches by itself the first time you press Cmd, or pick Mac or Windows in Settings.
- Score history: Settings shows your last 12 scores for this place.
- "Turn off this check for this place" in every issue's ••• menu.
- New setting: Show changes before fixing (on by default).
- Zoom setting: 100%, 115% or 130%.
- Check when this place opens (off by default).
- "Open next issue" action: bind it to a key in File > Advanced > Customize Shortcuts to step through every issue.
- In search, Enter opens the first match and Escape clears it.
- Easier to read: issue notes have more contrast, and the list uses the whole panel when there's no status line.

## 0.5.0 (2026-12-09)

Tabs, a real settings page, suggestions, and proof that the plugin is safe.

- **Tabs:** Issues, Checks and Settings, with a sliding underline. Issue and check counts show on the tabs.
- **Settings page** with switches: check again while typing, group by script, compact cards, show suggestions, show the "can't check" list, show hidden issues, animations. Plus tools: export report, check selected scripts, unhide every issue, forget this place's score, reset settings.
- **Fix all:** when two or more issues have a 1-click fix, one button fixes them all in a single undo step.
- **Suggestions** based on your code: ProfileStore for raw DataStore saves (or for the scripts not using it yet), the t library for remote arguments, Rojo and Selene for big projects. They never change the score.
- **Honest about limits:** "No big risks found" instead of "Ready to launch", and a "Shipshape can't check these" list (multiplayer, phone screens, the Output, purchases).
- **Toolbar icon** now shows in Studio.
- Narrow windows put Check game on its own row so the verdict fits. New results open scrolled to the top.
- **Safety check** in CI: fails if the plugin uses HttpService, loadstring, require(id), InsertService, purchases or teleports, or if the download isn't built from the source. The download ships with a SHA-256 checksum.
- Checks tab: right-click a check to see risky and safer code.

## 0.4.0 (2026-12-08)

New look, and Shipshape no longer checks on its own.

- **No automatic checks.** Shipshape checks only when you press Check (or a shortcut). When a script is edited, added or removed after a check, a **"New update: PlayerData was edited"** notice slides in with a Check again button, and the Check button gets a dot. Checking while you type is still in More, off by default.
- **Start screen** with the Shipshape mark instead of checking as soon as the window opens.
- **Loading and animation:** a sweeping bar while checking, the score counts up to its new value, the gauge fills in the verdict colour, and results fade in one after another.
- **Toasts** confirm actions: "Fixed P1 in PlayerData. Score 20 → 22. Ctrl+Z undoes it."
- Cards: NEW and 1-click fix badges, Fix it first, hidden issues drawn faded, smooth hover.
- Rules page uses on/off switches.
- Search has a clear button. Buttons wrap on narrow windows.
- Hiding or unhiding an issue updates the score straight away.
- Fixed: "New" tags were lost after Fix it. Re-checks you trigger with Fix it, Ignore here or a rule switch keep the same "new since" baseline.
- **Tested in Roblox Studio (2026-12-08):** the plugin loaded without errors in a fresh place and showed the start screen without checking. The Studio window was on another Space, so the buttons couldn't be clicked by hand. Instead the real plugin code ran in the place with a stand-in plugin object, and screenshots confirmed the check, count-up, notice on a newly added script, NEW badge, Why? examples, faded hidden issue, Fix it with toast (`wait(1)` → `task.wait(1)`) and the Rules switches.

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
