-- Shipshape rule tests: every rule must fire on the bad example and stay quiet on the fixed one.
-- Run: luau products/shipshape/tests/run.luau
local Rules = require("../src/Rules")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("  ok   " .. name)
	else
		failed += 1
		print("  FAIL " .. name .. "\n       " .. tostring(err))
	end
end

local function rulesIn(report): { [string]: number }
	local seen = {}
	for _, f in report.findings do
		seen[f.rule] = (seen[f.rule] or 0) + 1
	end
	return seen
end
local function scan(kind: string, source: string, extra: { any }?)
	local scripts = { { path = "Test", kind = kind, source = source } }
	for _, s in extra or {} do
		table.insert(scripts, s)
	end
	return Rules.scan(scripts)
end
local function expectRule(report, rule: string)
	assert(rulesIn(report)[rule], "expected " .. rule .. " to fire")
end
local function expectNo(report, rule: string)
	assert(not rulesIn(report)[rule], rule .. " fired on safe code: " .. tostring((report.findings[1] or {}).title))
end

print("Shipshape rules")

test("S2: client-sent amount written to leaderstats", function()
	local r = scan("server", [[
Remote.OnServerEvent:Connect(function(player, amount)
	player.leaderstats.Coins.Value += amount
end)]])
	expectRule(r, "S2")
	expectRule(r, "S1")
end)

test("S1/S2: validated handler is clean", function()
	local r = scan("server", [[
local PRICES = { sword = 50 }
Remote.OnServerEvent:Connect(function(player, itemId)
	if typeof(itemId) ~= "string" or not PRICES[itemId] then return end
	local coins = player.leaderstats.Coins
	if coins.Value == itemId then return end -- comparison, not assignment
	coins.Value -= PRICES[itemId]
end)]])
	expectNo(r, "S1")
	expectNo(r, "S2")
end)

test("S1: handler with only player param is fine", function()
	expectNo(scan("server", "Remote.OnServerEvent:Connect(function(player) print(player) end)"), "S1")
end)

test("S3: InvokeClient on server", function()
	expectRule(scan("server", "local r = Fn:InvokeClient(player)"), "S3")
end)

test("S4: loadstring and require(id)", function()
	local r = scan("server", "loadstring(x)()\nrequire(123456789)")
	assert(rulesIn(r).S4 == 2, "expected two S4 findings")
	expectNo(scan("server", "local M = require(script.Parent.Module)"), "S4")
end)

test("S5: LocalScript editing leaderstats", function()
	expectRule(scan("client", "player.leaderstats.Coins.Value = 9999"), "S5")
	expectNo(scan("client", "print(player.leaderstats.Coins.Value == 5)"), "S5")
end)

test("M1: prompt with no ProcessReceipt is a medium review item", function()
	local r = scan("client", "MarketplaceService:PromptProductPurchase(player, 123)")
	expectRule(r, "M1")
	assert(r.findings[1].severity == "medium")
end)

test("M1: granting from PromptProductPurchaseFinished is high", function()
	local r = scan("server", [[
MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, productId, bought)
	if bought then coins.Value += 100 end
end)]])
	expectRule(r, "M1")
	assert(r.findings[1].severity == "high")
end)

test("M4: LocalPlayer in server ProcessReceipt", function()
	expectRule(scan("server", [[
MPS.ProcessReceipt = function(receipt)
	local p = Players.LocalPlayer
	if receipt.PurchaseId then end
end]]), "M4")
	expectNo(scan("server", [[
MPS.ProcessReceipt = function(receipt)
	local p = Players:GetPlayerByUserId(receipt.PlayerId)
	if not p then return Enum.ProductPurchaseDecision.NotProcessedYet end
	local id = receipt.PurchaseId
end]]), "M4")
end)

test("M2: ProcessReceipt without PurchaseId", function()
	expectRule(scan("server", [[
MarketplaceService.ProcessReceipt = function(receipt)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end]]), "M2")
	expectNo(scan("server", [[
MarketplaceService.ProcessReceipt = function(receipt)
	if granted[receipt.PurchaseId] then return Enum.ProductPurchaseDecision.PurchaseGranted end
end]]), "M2")
end)

test("M3: ProcessReceipt set in two scripts", function()
	local r = scan("server", "MPS.ProcessReceipt = function(r) local id = r.PurchaseId end", {
		{ path = "Other", kind = "server", source = "MPS.ProcessReceipt = function(r) local id = r.PurchaseId end" },
	})
	assert(rulesIn(r).M3 == 2, "expected M3 on both scripts")
end)

test("D1/D2: unwrapped SetAsync", function()
	local r = scan("server", "store:SetAsync(key, data)")
	expectRule(r, "D1")
	expectRule(r, "D2")
end)

test("D2: pcall-wrapped call is clean", function()
	local r = scan("server", [[
local ok, data = pcall(function()
	return store:GetAsync(key)
end)]])
	expectNo(r, "D2")
end)

test("D2: call inside a retry helper is treated as wrapped", function()
	expectNo(scan("server", [[
local ok, rec = self:_retry("load", function()
	return store:UpdateAsync(key, function(old) return old end)
end)]]), "D2")
end)

test("D3: PlayerRemoving save without BindToClose", function()
	local src = [[
Players.PlayerRemoving:Connect(function(p)
	pcall(function() store:UpdateAsync(p.UserId, function() return data end) end)
end)]]
	expectRule(scan("server", src), "D3")
	expectNo(scan("server", src .. "\ngame:BindToClose(function() end)"), "D3")
end)

test("P1: deprecated wait but not task.wait", function()
	expectRule(scan("server", "wait(1)"), "P1")
	expectNo(scan("server", "task.wait(1)\ntask.spawn(f)\nthread:wait()"), "P1")
end)

test("comments are ignored (line and block)", function()
	local r = scan("server", "-- loadstring(x)\n--[[\nrequire(123)\nstore:SetAsync(k, v)\n]]\nprint('hi')")
	assert(#r.findings == 0, "commented code triggered: " .. tostring((r.findings[1] or {}).rule))
end)

test("line numbers survive block comments", function()
	local r = scan("server", "--[[\na\nb\n]]\nloadstring(x)")
	assert(r.findings[1].line == 5, "expected line 5, got " .. tostring(r.findings[1].line))
end)

test("score: clean game is 100, high issues cost 15, low capped", function()
	assert(scan("server", "print('hello')").score == 100)
	assert(scan("server", "loadstring(x)").score == 85)
	local lows = {}
	for i = 1, 10 do
		table.insert(lows, { path = "S" .. i, kind = "server", source = "wait(1)" })
	end
	assert(Rules.scan(lows).score == 90, "low issues must be capped at -10")
end)

test("D3: a mention of BindToClose in a string doesn't count as a call", function()
	local r = Rules.scan({
		{ path = "Data", kind = "server", source = 'game.Players.PlayerRemoving:Connect(function(p) pcall(function() store:UpdateAsync(p.UserId, f) end) end)' },
		{ path = "Help", kind = "module", source = 'return "Add game:BindToClose and wait"' },
	})
	expectRule(r, "D3")
end)

test("v0.2: calls inside strings and comments are ignored", function()
	local r = scan("server", [==[
error(`Should you be calling :SetAsync() instead?`)
local s = "store:GetAsync(key)" -- store:UpdateAsync(key)
--[[ store:SetAsync(k, v) ]]
]==])
	expectNo(r, "D2")
	expectNo(r, "D1")
end)

test("v0.2: method definitions aren't calls", function()
	expectNo(scan("server", "function Profile:SetAsync()\n\treturn 1\nend"), "D2")
end)

test("v0.2: pcall around a whole function body counts as wrapped", function()
	expectNo(scan("server", [[
local ok, data = pcall(function()
	local key = "Player_" .. id
	local x = 1
	local y = 2
	return store:GetAsync(key)
end)]]), "D2")
end)

test("v0.2: named function called through pcall/retry counts as wrapped", function()
	expectNo(scan("server", [[
local function load(key)
	local a = 1
	local b = 2
	local c = 3
	return store:GetAsync(key)
end
local ok, data = pcall(load, "k")]]), "D2")
	expectNo(scan("server", [[
function Data.save(key, value)
	local a = 1
	local b = 2
	local c = 3
	store:UpdateAsync(key, function() return value end)
end
retryAsync(Data.save, "k", 1)]]), "D2")
end)

test("v0.2: ignore comments", function()
	local r = scan("server", "-- shipshape: ignore D2\nlocal v = store:GetAsync(k)")
	expectNo(r, "D2")
	assert(r.ignored == 1, "ignored count")
	expectRule(scan("server", "-- shipshape: ignore D1\nlocal v = store:GetAsync(k)"), "D2")
	local whole = scan("server", "--shipshape: ignore-file\nwait(1)\nlocal v = store:GetAsync(k)")
	assert(#whole.findings == 0 and #whole.skipped == 1, "ignore-file")
end)

test("v0.2: library lookalikes skip save checks, code that uses them doesn't", function()
	local lib = scan("module", "--[[\nMAD STUDIO (by loleris)\n-[ProfileStore]-\n]]\nlocal x = store:GetAsync(k)")
	expectNo(lib, "D2")
	expectRule(lib, "L1") -- not a released ProfileStore, so it's flagged as changed
	expectRule(scan("server", "local ProfileStore = require(x)\nlocal v = store:GetAsync(k)"), "D2")
end)

test("v0.2: SetAsync reported once per script with a count", function()
	local r = scan("server", "pcall(function() s:SetAsync(1, 2) end)\npcall(function() s:SetAsync(3, 4) end)")
	assert(rulesIn(r).D1 == 1 and r.findings[1].title:find("2 times"), "one grouped D1")
end)

test("P2: while true without a wait freezes the game", function()
	expectRule(scan("server", "while true do\n\tpart.CFrame *= CFrame.Angles(0, 0.1, 0)\nend"), "P2")
	expectNo(scan("server", "while true do\n\ttask.wait(1)\nend"), "P2")
	expectNo(scan("server", "while true do\n\tif done then break end\nend"), "P2")
	expectNo(scan("server", "while running do\n\tx += 1\nend"), "P2")
end)

test("P3: Instance.new with parent argument", function()
	expectRule(scan("server", 'local p = Instance.new("Part", workspace)'), "P3")
	expectNo(scan("server", 'local p = Instance.new("Part")'), "P3")
end)

test("S4: getfenv is flagged", function()
	expectRule(scan("server", "local env = getfenv(0)"), "S4")
end)

test("quickFix: wait() becomes task.wait() only in real code", function()
	local src = 'wait(1)\nprint("wait(2)") -- wait(3)\ntask.wait(4)\nfoo:wait(5)\nwhile wait (6) do end'
	local out = Rules.quickFix(src, "task.wait")
	assert(out == 'task.wait(1)\nprint("wait(2)") -- wait(3)\ntask.wait(4)\nfoo:wait(5)\nwhile task.wait (6) do end', tostring(out))
	assert(Rules.quickFix("task.wait(1)", "task.wait") == nil, "nothing to fix")
	expectNo(scan("server", out :: string), "P1")
end)

test("safe fixes: never rewrite wait() when its result is used", function()
	local src = "local dt, t = wait(1)\nwait(2)"
	assert(Rules.quickFix(src, "task.wait") == nil, "must not touch a script where the result is used")
	local f = scan("server", src)
	expectRule(f, "P1")
	for _, x in f.findings do
		if x.rule == "P1" then
			assert(x.fixable == nil, "not offered as 1-click")
			assert(x.fix:find("by hand"), x.fix)
		end
	end
end)

test("safe fixes: a script's own wait/spawn/delay is left alone", function()
	expectNo(scan("server", "local function wait(n) return n end\nwait(1)"), "P1")
	expectNo(scan("server", "local spawn = require(script.Spawner)\nspawn(enemy)"), "P1")
	expectNo(scan("server", "local function run(delay)\n\tdelay(1)\nend"), "P1")
end)

test("safe fixes: spawn becomes task.defer, which keeps its timing", function()
	assert(Rules.quickFix("spawn(fn)", "task.defer") == "task.defer(fn)")
	local ch = Rules.previewFix("x = 1\nspawn(a) spawn(b)", "task.defer")
	assert(#ch == 1 and ch[1].line == 2 and ch[1].after == "task.defer(a) task.defer(b)", ch[1] and ch[1].after)
end)

test("A1 fix: loads on the Animator and keeps the line count", function()
	local src = "local track = humanoid:LoadAnimation(anim)\nchar.Humanoid:LoadAnimation(anim):Play()\nprint(\"humanoid:LoadAnimation(x)\")"
	local fixed = Rules.quickFix(src, "animator")
	assert(fixed, "no fix")
	local lines = string.split(fixed, "\n")
	assert(#lines == 3, "line count changed")
	assert(lines[1] == "local track = humanoid:WaitForChild(\"Animator\"):LoadAnimation(anim)", lines[1])
	assert(lines[2] == "char.Humanoid:WaitForChild(\"Animator\"):LoadAnimation(anim):Play()", lines[2])
	assert(lines[3] == "print(\"humanoid:LoadAnimation(x)\")", "changed a string")
	expectNo(scan("client", fixed), "A1")
	assert(Rules.quickFix("local t = animator:LoadAnimation(anim)", "animator") == nil, "fixed safe code")
end)

test("D2: HttpService:GetAsync isn't a DataStore call", function()
	expectNo(scan("server", "local HttpService = game:GetService(\"HttpService\")\nlocal t = HttpService:GetAsync(url)"), "D2")
	expectNo(scan("server", "local web = game:GetService('HttpService')\nlocal t = web:GetAsync(url)"), "D2")
	expectNo(scan("server", "local t = game:GetService(\"HttpService\"):GetAsync(url)"), "D2")
	expectRule(scan("server", "local web = game:GetService(\"HttpService\")\nlocal t = store:GetAsync(key)"), "D2")
end)

test("S1: tonumber with a nil check counts as a type check", function()
	local head = "R.OnServerEvent:Connect(function(player, raw)\n\tlocal n = tonumber(raw)\n"
	expectNo(scan("server", head .. "\tif not n then return end\n\tbuy(player, n)\nend)"), "S1")
	expectRule(scan("server", head .. "\tbuy(player, n)\nend)"), "S1") -- never checked for nil
	expectRule(scan("server", head .. "\tif not nope then return end\n\tbuy(player, n)\nend)"), "S1")
end)

test("D4: saves keyed by the player's name", function()
	local head = "local store = game:GetService(\"DataStoreService\"):GetDataStore(\"Data\")\n"
	expectRule(scan("server", head .. "local data = store:GetAsync(player.Name)"), "D4")
	expectRule(scan("server", head .. "local key = \"save_\" .. plr.Name\nstore:SetAsync(key, data)"), "D4")
	expectRule(scan("server", head .. "store:UpdateAsync(player.DisplayName, fn)"), "D4")
	expectNo(scan("server", head .. "local data = store:GetAsync(player.UserId)"), "D4")
	expectNo(scan("server", head .. "local data = store:GetAsync(\"Player_\" .. player.UserId)"), "D4")
	expectNo(scan("server", head .. "local item = store:GetAsync(item.Name)"), "D4")
	expectNo(scan("server", "local data = cache:GetAsync(player.Name)"), "D4") -- not a DataStore script
end)

test("A1: LoadAnimation on the Humanoid, not on the Animator", function()
	expectRule(scan("client", "local track = humanoid:LoadAnimation(anim)"), "A1")
	expectRule(scan("server", "char.Humanoid:LoadAnimation(anim):Play()"), "A1")
	expectNo(scan("client", "local track = humanoid:WaitForChild(\"Animator\"):LoadAnimation(anim)"), "A1")
	expectNo(scan("client", "local track = animator:LoadAnimation(anim)"), "A1")
	expectNo(scan("client", "-- humanoid:LoadAnimation(anim) is deprecated"), "A1")
end)

test("views keep byte length so lines line up", function()
	local src = 'local a = "x\\"y" -- c\n--[==[ long\ncomment ]==]\nlocal b = [[s\ns]]'
	local code, text = Rules.views(src)
	assert(#code == #src and #text == #src, "same length")
	assert(select(2, code:gsub("\n", "")) == select(2, src:gsub("\n", "")), "same lines")
end)

test("v0.2: calls to a script's own GetAsync method aren't DataStore calls", function()
	expectNo(scan("module", "function Store:GetAsync(k)\n\treturn cache[k]\nend\nlocal v = self.store:GetAsync(1)"), "D2")
end)

test("D3: ProfileStore in the game doesn't excuse other scripts' raw saves", function()
	local ps = { path = "PS", kind = "module", source = "--[[ MAD STUDIO ProfileStore ]]\nreturn {}" }
	expectRule(Rules.scan({ ps,
		{ path = "Data", kind = "server", source = "Players.PlayerRemoving:Connect(function(p) pcall(function() s:UpdateAsync(p.UserId, f) end) end)" },
	}), "D3")
	expectNo(Rules.scan({ ps,
		{ path = "Data", kind = "server", source = "Players.PlayerRemoving:Connect(function(p) local pr = Profiles[p] if pr then pr:EndSession() end end)\nlocal x = Store:StartSessionAsync(k)" },
	}), "D3")
end)

test("options.disabled turns rules off", function()
	local r = Rules.scan({ { path = "T", kind = "server", source = "wait(1)\nlocal v = s:GetAsync(k)" } }, { disabled = { P1 = true } })
	expectNo(r, "P1")
	expectRule(r, "D2")
end)

test("every rule has catalogue info with examples", function()
	local ids = { "S1", "S2", "S3", "S4", "S5", "M1", "M2", "M3", "M4", "D1", "D2", "D3", "P1", "P2", "P3", "A1", "L1", "D4" }
	for _, id in ids do
		local info = Rules.RULE_BY_ID[id]
		assert(info and info.name ~= "" and info.bad ~= "" and info.good ~= "", "missing info for " .. id)
	end
	assert(#Rules.RULES == #ids, "catalogue has extra or missing rules")
end)

test("catalogue 'good' examples don't trigger their own rule", function()
	for _, info in Rules.RULES do
		if info.id == "M3" or info.id == "S3" then
			continue -- project-wide or comment-only examples
		end
		local kind = if info.id == "S5" then "client" else "server"
		local r = Rules.scan({ { path = "Good", kind = kind, source = info.good } })
		for _, f in r.findings do
			assert(f.rule ~= info.id, info.id .. " fires on its own good example")
		end
	end
end)

test("insertIgnore adds and extends ignore comments", function()
	local src = "local a = 1\n\tlocal v = s:GetAsync(k)"
	local one = Rules.insertIgnore(src, 2, "D2")
	assert(one == "local a = 1\n\t-- shipshape: ignore D2\n\tlocal v = s:GetAsync(k)", one)
	expectNo(scan("server", one), "D2")
	local two = Rules.insertIgnore(one, 3, "D1")
	assert(two == "local a = 1\n\t-- shipshape: ignore D2, D1\n\tlocal v = s:GetAsync(k)", two)
	assert(Rules.insertIgnore(two, 3, "D1") == two, "no duplicate rule ids")
end)

test("score and findingKey", function()
	assert(Rules.score({}) == 100)
	local f = { rule = "D2", severity = "high", path = "A", title = "t", fix = "" }
	assert(Rules.score({ f, f }) == 70)
	assert(Rules.findingKey(f) == "D2|A|t")
end)

test("suggestions: ProfileStore for raw saves, never counted in score", function()
	local r = Rules.scan({ { path = "Game.SSS.Data", kind = "server", source = "local ok = pcall(function() return game:GetService('DataStoreService'):GetDataStore('x') end)" } })
	local ids = {}
	for _, s in r.suggestions do
		ids[s.id] = true
	end
	assert(ids.profilestore, "expected ProfileStore suggestion")
	assert(r.score == Rules.score(r.findings), "suggestions must not touch the score")
end)

test("suggestions: mixed ProfileStore game names the raw script", function()
	local r = Rules.scan({
		{ path = "PS", kind = "module", source = "--[[ MAD STUDIO ProfileStore ]]\nreturn {}" },
		{ path = "A.PlayerData", kind = "server", source = "local s = DSS:GetDataStore('x')" },
		{ path = "A.Profiles", kind = "server", source = "local PS = require(game.ServerScriptService.ProfileStore)" },
	})
	local found
	for _, s in r.suggestions do
		if s.id == "profilestore-mixed" then found = s end
	end
	assert(found and found.title:find("PlayerData"), "expected mixed suggestion naming PlayerData")
end)

test("suggestions: quiet when the game already uses ProfileStore only", function()
	local r = Rules.scan({
		{ path = "A.Profiles", kind = "server", source = "local PS = require(game.ServerScriptService.ProfileStore)\nlocal Store = PS.New('x', {})" },
	})
	assert(#r.suggestions == 0, "no suggestions expected, got " .. #r.suggestions)
end)

test("suggestions: t library after 3 remote handlers, not when t is used", function()
	local src = "A.OnServerEvent:Connect(f)\nB.OnServerEvent:Connect(f)\nC.OnServerInvoke = f"
	local r = Rules.scan({ { path = "R", kind = "server", source = src } })
	assert(r.suggestions[1] and r.suggestions[1].id == "t")
	local r2 = Rules.scan({ { path = "R", kind = "server", source = "local t = require(RS.t)\n" .. src } })
	assert(#r2.suggestions == 0)
end)

test("findings sorted high before medium before low", function()
	local r = scan("server", "wait(1)\nstore:SetAsync(k, v)")
	local order = { high = 1, medium = 2, low = 3 }
	for i = 2, #r.findings do
		assert(order[r.findings[i - 1].severity] <= order[r.findings[i].severity], "not sorted")
	end
end)

-- Trusted libraries: only skipped when the code matches a released version ---------------------
local T_SOURCE = require("./fixtures/libs/t_source")
local function skippedPaths(report): { [string]: string }
	local out = {}
	for _, s in report.skipped do
		out[s.path] = s.reason
	end
	return out
end

test("sha256 matches the standard test vectors", function()
	assert(Rules.sha256("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "empty")
	assert(Rules.sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "abc")
	assert(Rules.sha256("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
		== "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "two blocks")
	assert(Rules.sha256(string.rep("a", 1000)) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3", "long")
end)

test("L1: an unedited copy of t is trusted and skipped", function()
	local r = Rules.scan({ { path = "t", kind = "module", source = T_SOURCE } })
	assert(skippedPaths(r).t == "Trusted library: t", "t should be skipped")
	assert(#r.findings == 0, "real t produced findings")
end)

test("L1: line endings and trailing spaces don't break the match", function()
	local messy = T_SOURCE:gsub("\n", "  \r\n")
	local r = Rules.scan({ { path = "t", kind = "module", source = messy } })
	assert(skippedPaths(r).t, "t with CRLF should still be trusted")
end)

test("L1: an edited copy of t is warned about and still checked", function()
	local edited = T_SOURCE .. "\nrequire(1234567890)\n"
	local r = Rules.scan({ { path = "t", kind = "module", source = edited } })
	expectRule(r, "L1")
	expectRule(r, "S4")
	assert(not skippedPaths(r).t, "edited t must not be skipped")
end)

test("L1: a fake ProfileService header can't hide a backdoor", function()
	local fake = "--[[ MAD STUDIO\n\tProfileService\n]]\nlocal ProfileService = {}\nloadstring(game:HttpGet(url))()\nreturn ProfileService"
	local r = Rules.scan({ { path = "ProfileService", kind = "module", source = fake } })
	expectRule(r, "L1")
	expectRule(r, "S4")
end)

test("L1: a lookalike only gets exploit checks, not save or style checks", function()
	local fake = "-- MAD STUDIO ProfileService\nlocal v = store:GetAsync(key)\nwait(1)\nreturn {}"
	local r = Rules.scan({ { path = "ProfileService", kind = "module", source = fake } })
	expectRule(r, "L1")
	expectNo(r, "D2")
	expectNo(r, "P1")
end)

test("L1: no warning for libraries Shipshape has no fingerprints for", function()
	local suphi = "-- Suphi's DataStore module\nlocal DataStore = {}\nreturn DataStore"
	local r = Rules.scan({ { path = "DataStore", kind = "module", source = suphi } })
	expectNo(r, "L1")
	expectRule(Rules.scan({ { path = "DataStore", kind = "module", source = suphi .. "\nloadstring(s)()" } }), "S4")
end)

test("L1: normal scripts that mention a library are not lookalikes", function()
	local r = scan("server", 'local ProfileStore = require(game.ServerScriptService.ProfileStore)\nlocal Store = ProfileStore.New("PlayerData", {})')
	expectNo(r, "L1")
end)

test("S4: ignore comments can't hide a backdoor", function()
	expectRule(scan("server", "-- shipshape: ignore\nloadstring(s)()"), "S4")
	expectRule(scan("server", "-- shipshape: ignore S4\nlocal m = require(1234567890)"), "S4")
	expectNo(scan("server", "-- shipshape: ignore P1\nwait(1)"), "P1")
end)

test("S4: ignore-file still checks for backdoors, and nothing else", function()
	local r = scan("server", "-- shipshape: ignore-file\nwait(1)\nlocal m = require(1234567890)")
	expectRule(r, "S4")
	expectNo(r, "P1")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error("tests failed")
end
