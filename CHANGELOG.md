# Changelog
## 0.1.0 (2026-12-08, unreleased)
- 12 rules across security (S1–S5), monetization (M1–M3), data (D1–D3) and code health (P1). Score out of 100.
- Dock widget: score, summary, clickable findings that open the script at the line.
- 18 tests. Dogfooded on SafeSave: found a false alarm (retry wrappers), now fixed.
- Purchase rules realigned with Roblox's own `rbx-process-receipt-misuse` guidance: M1 split (PromptProductPurchaseFinished grant = high, no ProcessReceipt = medium), M2/M3 now medium, new M4 (LocalPlayer in server ProcessReceipt). 20 tests.
- **Ran in real Roblox Studio (2026-12-08)** on a 5-script sample game with planted mistakes: score 14/100, every planted issue caught, no false alarm on the correctly written script.
- Plugin dock widget not yet clicked through by a person (needs "Save as Local Plugin").
