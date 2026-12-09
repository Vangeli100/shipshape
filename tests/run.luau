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

test("findings sorted high before medium before low", function()
	local r = scan("server", "wait(1)\nstore:SetAsync(k, v)")
	local order = { high = 1, medium = 2, low = 3 }
	for i = 2, #r.findings do
		assert(order[r.findings[i - 1].severity] <= order[r.findings[i].severity], "not sorted")
	end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error("tests failed")
end
