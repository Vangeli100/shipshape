# Credits

Ideas and code Shipshape borrows from. Code is only copied when its license allows it (MIT, Apache or BSD), and never from GPL projects.

## Code in this repo
- **t** by osyrisrblx (MIT). `tests/fixtures/libs/t_source.luau` is an unedited copy of `lib/init.lua`, used only by the tests to check that real library code is recognized. https://github.com/osyrisrblx/t

## Library fingerprints
`tools/library_hashes.py` downloads every version of these libraries from GitHub and stores only a SHA-256 hash of each. None of their code is copied into Shipshape.
- ProfileStore and ProfileService by loleris (MAD STUDIO): https://github.com/MadStudioRoblox/ProfileStore, https://github.com/MadStudioRoblox/ProfileService
- DataStore2 by Kampfkarren: https://github.com/Kampfkarren/Roblox
- Promise by evaera: https://github.com/evaera/roblox-lua-promise
- t by osyrisrblx: https://github.com/osyrisrblx/t
- Lapis by nezuo: https://github.com/nezuo/lapis

## Inspiration
- Roblox's own guidance on `ProcessReceipt` and DataStores, which the purchase and save checks follow.
