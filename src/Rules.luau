--!strict
--[[
	Shipshape rules: pure functions over script source text. No Roblox APIs, so they can be tested anywhere.

	A script is { path: string, kind: "server" | "client" | "module", source: string }.
	A rule returns findings { rule, severity, line?, title, fix }.
	Heuristics favour precision over recall: a false alarm costs the developer's trust.
]]

export type Script = { path: string, kind: string, source: string }
export type Finding = { rule: string, severity: string, path: string, line: number?, title: string, fix: string }

local Rules = {}

-- Remove comments (keeping line numbers) so commented-out code doesn't trigger rules.
local function strip(src: string): string
	-- block comments: keep their newlines so line numbers stay right
	src = src:gsub("%-%-%[(=*)%[(.-)%]%1%]", function(_, body)
		local _, n = body:gsub("\n", "")
		return string.rep("\n", n)
	end)
	-- line comments
	src = src:gsub("%-%-[^\n]*", "")
	return src
end
Rules.stripComments = strip

local function lines(src: string): { string }
	local out = {}
	for l in (src .. "\n"):gmatch("([^\n]*)\n") do
		table.insert(out, l)
	end
	return out
end

local function lineOf(src: string, pos: number): number
	local _, n = src:sub(1, pos):gsub("\n", "")
	return n + 1
end

local function esc(s: string): string
	return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

local function finding(rule: string, sev: string, s: Script, line: number?, title: string, fix: string): Finding
	return { rule = rule, severity = sev, path = s.path, line = line, title = title, fix = fix }
end

-- True if `arg` appears on the right side of a `.Value =`/`+=`/`-=` other than as a table key (`PRICES[arg]` is safe).
local function writesRaw(body: string, arg: string): boolean
	for rhs in body:gmatch("%.Value%s*[%+%-]?=([^=][^\n]*)") do
		local init = 1
		while true do
			local a, b = rhs:find("%f[%w_]" .. esc(arg) .. "%f[^%w_]", init)
			if not a then
				break
			end
			local before = rhs:sub(1, a - 1):match("(%S)%s*$")
			local after = rhs:sub(b + 1):match("^%s*(%S)")
			if not (before == "[" and after == "]") then
				return true
			end
			init = b + 1
		end
	end
	return false
end

-- Find `X.OnServerEvent:Connect(function(player, a, b)` handlers. Returns {line, params, bodyStart}.
local function serverHandlers(src: string)
	local out = {}
	local init = 1
	while true do
		local s, e, params = src:find("OnServerEvent%s*:%s*Connect%s*%(%s*function%s*%(([^%)]*)%)", init)
		if not s then
			break
		end
		local names = {}
		for p in params:gmatch("[%a_][%w_]*") do
			table.insert(names, p)
		end
		table.insert(out, { line = lineOf(src, s), params = names, bodyStart = e + 1 })
		init = e + 1
	end
	return out
end

-- Per-script rules ------------------------------------------------------------
local perScript: { (Script, string) -> { Finding } } = {}

-- S1/S2: remote handlers that trust client arguments
table.insert(perScript, function(s, src)
	if s.kind == "client" then
		return {}
	end
	local out = {}
	for _, h in serverHandlers(src) do
		local args = { table.unpack(h.params, 2) }
		if #args == 0 then
			continue
		end
		local body = src:sub(h.bodyStart, h.bodyStart + 3000)
		local checked = false
		for _, a in args do
			if body:find("typeof%s*%(%s*" .. esc(a) .. "%f[^%w_]") or body:find("type%s*%(%s*" .. esc(a) .. "%f[^%w_]") then
				checked = true
			end
			if writesRaw(body, a) then
				table.insert(out, finding("S2", "high", s, h.line,
					"Remote handler writes a client-sent value (" .. a .. ") straight into a .Value",
					"Never let the client say how much it gets. Compute the amount on the server and only accept *what* the player wants (e.g. an item id), then check it."))
			end
		end
		if not checked then
			table.insert(out, finding("S1", "medium", s, h.line,
				"Remote handler uses client arguments without type checks",
				"Exploiters can send any value. Check each argument with typeof() and range checks before using it."))
		end
	end
	return out
end)

-- S3: InvokeClient from the server
table.insert(perScript, function(s, src)
	local p = src:find(":%s*InvokeClient%s*%(")
	if p and s.kind ~= "client" then
		return { finding("S3", "medium", s, lineOf(src, p), "Server calls InvokeClient",
			"A client can never answer and hang this server thread, or error it. Use a RemoteEvent and wait with a timeout instead.") }
	end
	return {}
end)

-- S4: loadstring / require(assetId): classic backdoor patterns
table.insert(perScript, function(s, src)
	local out = {}
	local p = src:find("%f[%w_]loadstring%s*%(")
	if p then
		table.insert(out, finding("S4", "high", s, lineOf(src, p), "Script uses loadstring",
			"loadstring runs any code it is given. Remove it. If it came from a free model, the model may contain a backdoor."))
	end
	local q = src:find("%f[%w_]require%s*%(%s*%d+%s*%)")
	if q then
		table.insert(out, finding("S4", "high", s, lineOf(src, q), "Script requires a module by asset id",
			"require(<number>) downloads code you can't see. That's how most backdoors work. Copy trusted modules into your game instead."))
	end
	return out
end)

-- S5: client changing leaderstats
table.insert(perScript, function(s, src)
	if s.kind ~= "client" then
		return {}
	end
	local p = src:find("leaderstats")
	if p and src:find("%.Value%s*[%+%-]?=[^=]") then
		return { finding("S5", "medium", s, lineOf(src, p), "LocalScript changes leaderstats",
			"Changes made on the client are not saved and other players don't see them. Ask the server with a RemoteEvent.") }
	end
	return {}
end)

-- M2: ProcessReceipt without PurchaseId tracking
table.insert(perScript, function(s, src)
	local p = src:find("ProcessReceipt%s*=")
	if p and not src:find("PurchaseId") then
		return { finding("M2", "medium", s, lineOf(src, p), "ProcessReceipt doesn't track PurchaseId",
			"Roblox can call ProcessReceipt more than once for the same purchase. Save receipt.PurchaseId with the player's data and skip ids you've already granted (ProfileStore + a purchase history works well).") }
	end
	return {}
end)

-- M4: Players.LocalPlayer inside a server-side ProcessReceipt (always nil there)
table.insert(perScript, function(s, src)
	if s.kind == "client" then
		return {}
	end
	local p = src:find("ProcessReceipt%s*=")
	local q = p and src:find("LocalPlayer", p)
	if q then
		return { finding("M4", "high", s, lineOf(src, q), "ProcessReceipt uses LocalPlayer on the server",
			"LocalPlayer is always nil on the server, so the grant fails. Use Players:GetPlayerByUserId(receipt.PlayerId) and return NotProcessedYet if the player or their data isn't ready.") }
	end
	return {}
end)

-- D1/D2: DataStore safety
local NET_CALLS = { "GetAsync", "SetAsync", "UpdateAsync", "IncrementAsync", "RemoveAsync" }
table.insert(perScript, function(s, src)
	if s.kind == "client" then
		return {}
	end
	local out = {}
	local ls = lines(src)
	local unwrapped = 0
	for i, l in ls do
		for _, call in NET_CALLS do
			if l:find(":%s*" .. call .. "%s*%(") then
				local wrapped = false
				for j = math.max(1, i - 3), i do
					local l2 = ls[j]:lower()
					if l2:find("pcall") or l2:find("retry") or l2:find("promise") then -- xpcall, retry helpers, Promise libs
						wrapped = true
					end
				end
				if not wrapped then
					unwrapped += 1
					if unwrapped <= 3 then
						table.insert(out, finding("D2", "high", s, i, call .. " is not wrapped in pcall",
							"DataStore calls fail sometimes. Without pcall the script errors and the player's data may never load or save. Wrap it in pcall and retry."))
					end
				end
				if call == "SetAsync" then
					table.insert(out, finding("D1", "medium", s, i, "SetAsync overwrites player data blindly",
						"If two servers save the same player, the older data can win. Use UpdateAsync, or a session-locking module like ProfileStore."))
				end
			end
		end
	end
	return out
end)

-- P1: deprecated globals
table.insert(perScript, function(s, src)
	local out = {}
	for _, name in { "wait", "spawn", "delay" } do
		local init = 1
		while true do
			local a, b = src:find("%f[%w_]" .. name .. "%s*%(", init)
			if not a then
				break
			end
			local prev = a > 1 and src:sub(a - 1, a - 1) or ""
			if prev ~= "." and prev ~= ":" then
				table.insert(out, finding("P1", "low", s, lineOf(src, a), "Deprecated " .. name .. "()",
					"Use task." .. name .. "() instead. It's more accurate and won't be throttled."))
				break -- one per name per script is enough
			end
			init = b + 1
		end
	end
	return out
end)

-- Project-wide rules ---------------------------------------------------------
local function projectRules(scripts: { Script }, srcs: { string }): { Finding }
	local out = {}
	local receiptScripts, prompts, removing, bindClose = {}, nil :: Script?, nil :: Script?, false
	local finishedGrant: Script? = nil
	for i, s in scripts do
		local src = srcs[i]
		if src:find("ProcessReceipt%s*=") then
			table.insert(receiptScripts, s)
		end
		if s.kind ~= "client" and not finishedGrant and src:find("PromptProductPurchaseFinished%s*:%s*Connect") then
			finishedGrant = s
		end
		if not prompts and src:find("PromptProductPurchase%s*%(") then
			prompts = s
		end
		if s.kind ~= "client" and src:find("PlayerRemoving") and src:find("Async%s*%(") then
			removing = s
		end
		if src:find("BindToClose%s*%(") then -- a real call, not a mention in a string
			bindClose = true
		end
	end
	if #receiptScripts == 0 and finishedGrant then
		table.insert(out, finding("M1", "high", finishedGrant :: Script, nil, "Purchases are granted from PromptProductPurchaseFinished, not ProcessReceipt",
			"That event only fires for players in your game, so people who buy from the Store tab never get their item. Grant in MarketplaceService.ProcessReceipt and return PurchaseGranted only after the grant is saved."))
	elseif #receiptScripts == 0 and prompts then
		table.insert(out, finding("M1", "medium", prompts :: Script, nil, "Developer products are sold but nothing sets ProcessReceipt",
			"Roblox auto-approves the purchase, so players pay but nothing is granted. If these aren't donations, grant items in one ProcessReceipt callback."))
	end
	if #receiptScripts > 1 then
		for _, s in receiptScripts do
			table.insert(out, finding("M3", "medium", s, nil, "ProcessReceipt is set in " .. #receiptScripts .. " scripts",
				"Only the last one assigned works, so the others' products are never granted. Handle every product in one callback."))
		end
	end
	if removing and not bindClose then
		table.insert(out, finding("D3", "medium", removing :: Script, nil, "Data is saved on PlayerRemoving but there's no BindToClose",
			"When a server shuts down, PlayerRemoving saves can be cut off. Add game:BindToClose and wait for the saves to finish (ProfileStore does this for you)."))
	end
	return out
end

local WEIGHT = { high = 15, medium = 6, low = 2 }

export type Report = { score: number, findings: { Finding }, counts: { [string]: number }, scanned: number }

function Rules.scan(scripts: { Script }): Report
	local findings: { Finding } = {}
	local srcs = {}
	for i, s in scripts do
		srcs[i] = strip(s.source)
		for _, rule in perScript do
			for _, f in rule(s, srcs[i]) do
				table.insert(findings, f)
			end
		end
	end
	for _, f in projectRules(scripts, srcs) do
		table.insert(findings, f)
	end
	local order = { high = 1, medium = 2, low = 3 }
	table.sort(findings, function(a, b)
		if order[a.severity] ~= order[b.severity] then
			return order[a.severity] < order[b.severity]
		end
		if a.path ~= b.path then
			return a.path < b.path
		end
		return (a.line or 0) < (b.line or 0)
	end)
	local counts = { high = 0, medium = 0, low = 0 }
	local penalty, lowPenalty = 0, 0
	for _, f in findings do
		counts[f.severity] += 1
		if f.severity == "low" then
			lowPenalty = math.min(lowPenalty + WEIGHT.low, 10) -- style issues never sink a game alone
		else
			penalty += WEIGHT[f.severity]
		end
	end
	return { score = math.max(0, 100 - penalty - lowPenalty), findings = findings, counts = counts, scanned = #scripts }
end

return Rules
