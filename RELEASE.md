# Releasing Shipshape

Shipshape ships only on the **Roblox Creator Store**. There is no file download: the store is the one place to get it.

## Before every release

```bash
luau tests/run.luau
python3 tests/run_fixtures.py
python3 tests/run_cli.py
python3 tests/safety_check.py
python3 tools/build_plugin.py --install
```

Then restart Studio, open a place with some scripts, press **Check game**, and try Fix it, Why?, Ignore here, Hide and the Rules page.
Bump `Rules.VERSION` and add a CHANGELOG entry.

Roblox's automatic check has removed this plugin twice, so before any upload also:

1. Keep a copy of the version that's live now, so it can be put back.
2. Search the source for `loadstring`, `getfenv`, `setfenv` and `require(` with a number, and know why each one is there.
3. Upload one small change at a time, then open the public store page signed out and check that it's still there.
4. If it gets removed, stop uploading and appeal at roblox.com/report-appeals.

Then push a tag that matches (`git tag v0.9.0 && git push origin v0.9.0`). GitHub makes the release and takes the notes from CHANGELOG.md. Don't attach the plugin file.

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
Studio updates installed copies automatically. Push the repo too, so the public source matches.

## Selling (later)

Setting a USD price needs a Creator Store **seller account**: government-ID verification, 2-Step Verification and a Stripe account,
on the same Roblox account that owns the plugin. Group-owned plugins can't be sold.
See [Sell on the Creator Store](https://create.roblox.com/docs/production/sell-on-creator-store). Keep Shipshape free until that's in place.
