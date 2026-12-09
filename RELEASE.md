# Releasing Shipshape

Shipshape ships in two places: the **Roblox Creator Store** (where most people will install it) and this repo's **website download**.

## Before every release

```bash
luau tests/run.luau
python3 tests/run_fixtures.py
python3 tools/build_plugin.py --install
cp dist/Shipshape.rbxmx docs/download/
```

Then restart Studio, open a place with some scripts, press **Check game**, and try Fix it, Why?, Ignore here, Hide and the Rules page.
Bump `Rules.VERSION` and add a CHANGELOG entry.

## First release on the Creator Store (free)

1. **Upload the icon.** Creator Dashboard › Development Items › Decals › Upload `brand/icon-512.png`.
   Copy its asset ID, put it in `src/Main.server.luau` (`local ICON = "rbxassetid://…"`) and rebuild.
2. **Get the plugin into a place.** Open any place in Studio, right-click **ServerStorage › Insert from File…** and pick `dist/Shipshape.rbxmx`.
3. **Publish.** Right-click the inserted **Shipshape** folder › **Save as Local Plugin** first to double-check it,
   then right-click it again › **Publish as Plugin…**.
   - Title: `Shipshape: pre-launch game check`
   - Description: the first paragraph of the README, plus the website link.
   - Thumbnail: `brand/icon-512.png`
   - Leave the price empty, which makes it free.
4. **Turn on distribution.** Creator Dashboard › Creations › Plugins › Shipshape › Configure › **Distribute on Creator Store** › Save.
5. **Link it.** Put the Creator Store link on the website (`docs/index.html`, the download button) and in the README.
6. Delete the copy you inserted into the place.

## Updates

Insert the new `dist/Shipshape.rbxmx`, right-click the folder › **Publish as Plugin…**, and choose **overwrite** the existing Shipshape plugin.
Studio updates installed copies automatically. Push the repo too, so the website download matches.

## Selling (later)

Setting a USD price needs a Creator Store **seller account**: government-ID verification, 2-Step Verification and a Stripe account,
on the same Roblox account that owns the plugin. Group-owned plugins can't be sold.
See [Sell on the Creator Store](https://create.roblox.com/docs/production/sell-on-creator-store). Keep Shipshape free until that's in place.
