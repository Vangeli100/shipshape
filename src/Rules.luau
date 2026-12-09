--!nonstrict
--[[
	Shipshape rules v0.2: pure functions over script source text. No Roblox APIs, so they run anywhere.

	A script is { path: string, kind: "server" | "client" | "module", source: string }.
	Heuristics favour precision over recall: a false alarm costs the developer's trust.

	Source views (all the same byte length as the original, so positions line up):
	  raw   the source as written
	  code  comments AND string contents blanked to spaces: for finding calls and syntax
	  text  comments blanked, strings kept: for names that may sit in strings (e.g. "leaderstats")
]]

export type Script = { path: string, kind: string, source: string }
export type Finding = {
	rule: string,
	severity: string,
	path: string,
	line: number?,
	title: string,
	fix: string,
	fixable: string?, -- id of an automatic fix Rules.quickFix can apply
}
-- A suggestion: never counted in the score, only shown when the code gives a reason for it.
export type Suggestion = { id: string, kind: string, title: string, why: string, how: string }
export type Report = {
	suggestions: { Suggestion },
	score: number,
	findings: { Finding },
	counts: { [string]: number },
	scanned: number,
	skipped: { { path: string, reason: string } },
	ignored: number,
}

local Rules = {}
Rules.VERSION = "0.6.1"

-- Lexing ---------------------------------------------------------------------

local function blank(s: string): string
	return (s:gsub("[^\n]", " "))
end

-- Returns the long-bracket level at `i` ("[==[" -> 2) or nil.
local function longOpen(src: string, i: number): number?
	local eq = src:match("^%[(=*)%[", i)
	return if eq then #eq else nil
end

-- One pass over the source; returns (code, text) views of identical length.
local function views(src: string): (string, string)
	local code, text = {}, {}
	local i, n = 1, #src
	local runStart = 1
	local function flush(to: number)
		if to >= runStart then
			local s = src:sub(runStart, to)
			table.insert(code, s)
			table.insert(text, s)
		end
	end
	while i <= n do
		local c = src:sub(i, i)
		if c == "-" and src:sub(i + 1, i + 1) == "-" then
			flush(i - 1)
			local level = longOpen(src, i + 2)
			local stop: number
			if level then
				local close = "]" .. string.rep("=", level) .. "]"
				local _, e = src:find(close, i + 4 + level, true)
				stop = e or n
			else
				stop = (src:find("\n", i, true) or (n + 1)) - 1
			end
			local b = blank(src:sub(i, stop))
			table.insert(code, b)
			table.insert(text, b)
			i = stop + 1
			runStart = i
		elseif c == '"' or c == "'" or c == "`" then
			flush(i - 1)
			local j = i + 1
			while j <= n do
				local d = src:sub(j, j)
				if d == "\\" then
					j += 2
				elseif d == c then
					break
				elseif d == "\n" and c ~= "`" then
					break -- unfinished string: stop at end of line
				else
					j += 1
				end
			end
			j = math.min(j, n)
			local s = src:sub(i, j)
			table.insert(code, c .. blank(s:sub(2, -2)) .. (if #s > 1 then s:sub(-1) else ""))
			table.insert(text, s)
			i = j + 1
			runStart = i
		elseif c == "[" and longOpen(src, i) then
			local level = longOpen(src, i) :: number
			flush(i - 1)
			local close = "]" .. string.rep("=", level) .. "]"
			local _, e = src:find(close, i + 2 + level, true)
			local stop = e or n
			local s = src:sub(i, stop)
			table.insert(code, blank(s))
			table.insert(text, s)
			i = stop + 1
			runStart = i
		else
			i += 1
		end
	end
	flush(n)
	return table.concat(code), table.concat(text)
end
Rules.views = views

-- Kept for compatibility with v0.1 callers.
function Rules.stripComments(src: string): string
	local _, text = views(src)
	return text
end

local function lineStarts(src: string): { number }
	local starts = { 1 }
	for p in src:gmatch("()\n") do
		table.insert(starts, p + 1)
	end
	return starts
end

local function lineAt(starts: { number }, pos: number): number
	local lo, hi = 1, #starts
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if starts[mid] <= pos then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return lo
end

local function lineText(src: string, starts: { number }, l: number): string
	local a = starts[l]
	if not a then
		return ""
	end
	local b = (starts[l + 1] or (#src + 2)) - 2
	return src:sub(a, b)
end

local function esc(s: string): string
	return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

-- Block structure: for every `function`, the line it starts on and its name (if any),
-- plus the span of every `while ... do ... end` loop.
type Block = { kind: string, pos: number, line: number, name: string?, cond: string? }
type Structure = { functionsAt: (pos: number) -> { Block }, whiles: { { cond: string, body: string, line: number } } }

local OPEN = { ["function"] = true, ["do"] = true, ["if"] = true, ["repeat"] = true }
local CLOSE = { ["end"] = true, ["until"] = true }

local function structure(code: string, starts: { number }): Structure
	local stack: { Block } = {}
	local fnSpans: { { a: number, b: number, block: Block } } = {}
	local whiles = {}
	local pendingWhile: { pos: number, line: number }? = nil
	for pos, word in code:gmatch("()([%a_][%w_]*)") do
		local prev = if pos > 1 then code:sub(pos - 1, pos - 1) else ""
		if prev == "." or prev == ":" or prev:match("[%w_]") then
			continue
		end
		if word == "while" then
			pendingWhile = { pos = pos, line = lineAt(starts, pos) }
		elseif word == "for" then
			pendingWhile = nil
		elseif OPEN[word] then
			local b: Block = { kind = word :: string, pos = pos, line = lineAt(starts, pos) }
			if word == "function" then
				local full = code:match("^function%s+([%w_%.:]+)", pos)
				if full then
					b.name = full:match("([%w_]+)$")
				else
					local before = code:sub(math.max(1, pos - 80), pos - 1)
					b.name = before:match("([%w_]+)%s*=%s*$")
				end
			elseif word == "do" and pendingWhile then
				b.kind = "while"
				b.cond = code:sub(pendingWhile.pos + 5, pos - 1):match("^%s*(.-)%s*$")
				b.line = pendingWhile.line
				pendingWhile = nil
			end
			table.insert(stack, b)
		elseif CLOSE[word] then
			local b = table.remove(stack)
			if b and b.kind == "function" then
				table.insert(fnSpans, { a = b.pos, b = pos, block = b })
			elseif b and b.kind == "while" then
				table.insert(whiles, { cond = b.cond or "", body = code:sub(b.pos + 2, pos - 1), line = b.line })
			end
		end
	end
	local function functionsAt(p: number): { Block }
		local out = {}
		for _, s in fnSpans do
			if s.a < p and p < s.b then
				table.insert(out, s.block)
			end
		end
		return out
	end
	return { functionsAt = functionsAt, whiles = whiles }
end

-- Libraries we trust: they handle their own DataStore errors, retries and session locks.
local LIBRARIES = {
	{ name = "ProfileStore", match = { "MAD STUDIO", "ProfileStore" } },
	{ name = "ProfileService", match = { "MAD STUDIO", "ProfileService" } },
	{ name = "DataStore2", match = { "DataStore2", "kampfkarren" } },
	{ name = "Suphi's DataStore Module", match = { "Suphi", "DataStore" } },
	{ name = "Lapis", match = { "Lapis", "session" } },
	{ name = "Promise", match = { "evaera", "Promise" } },
	{ name = "t", match = { "t: a runtime typechecker" } },
}

local function detectLibrary(raw: string): string?
	local head = raw:sub(1, 4000):lower()
	for _, lib in LIBRARIES do
		local all = true
		for _, m in lib.match do
			if not head:find(m:lower(), 1, true) then
				all = false
				break
			end
		end
		if all then
			return lib.name
		end
	end
	return nil
end

-- `-- shipshape: ignore` (all rules) or `-- shipshape: ignore D1, D2` on the line or the line above.
-- `-- shipshape: ignore-file` anywhere skips the whole script.
local function ignoreMap(raw: string): ({ [number]: any }, boolean)
	local map = {}
	local whole = false
	local l = 0
	for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
		l += 1
		local lower = line:lower()
		if lower:find("shipshape:%s*ignore%-file") then
			whole = true
		elseif lower:find("shipshape:%s*ignore") then
			local list = line:match("[Ss]hipshape:%s*[Ii]gnore%s+([%w%s,]+)")
			if list and list:match("%u%d") then
				local set = {}
				for r in list:gmatch("(%u%d)") do
					set[r] = true
				end
				map[l] = set
			else
				map[l] = true
			end
		end
	end
	return map, whole
end

local function isIgnored(map: { [number]: any }, f: Finding): boolean
	if not f.line then
		return false
	end
	local l = f.line :: number
	for _, at in { l, l - 1 } do
		local m = map[at]
		if m == true or (type(m) == "table" and m[f.rule]) then
			return true
		end
	end
	return false
end

-- Context passed to each rule ---------------------------------------------------
type Ctx = {
	s: Script,
	code: string,
	lowerCode: string,
	text: string,
	starts: { number },
	struct: Structure,
	line: (pos: number) -> number,
}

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
			local a1, b1 = a :: number, b :: number
			local before = rhs:sub(1, a1 - 1):match("(%S)%s*$")
			local after = rhs:sub(b1 + 1):match("^%s*(%S)")
			if not (before == "[" and after == "]") then
				return true
			end
			init = b1 + 1
		end
	end
	return false
end

local perScript: { (Ctx) -> { Finding } } = {}

-- S1/S2: remote handlers that trust client arguments
table.insert(perScript, function(c: Ctx): { Finding }
	if c.s.kind == "client" then
		return {}
	end
	local out = {}
	local init = 1
	while true do
		local a, e, params = c.code:find("OnServerEvent%s*:%s*Connect%s*%(%s*function%s*%(([^%)]*)%)", init)
		if not a then
			break
		end
		init = e + 1
		local names = {}
		for p in params:gmatch("[%a_][%w_]*") do
			table.insert(names, p)
		end
		local args = { table.unpack(names, 2) }
		if #args == 0 then
			continue
		end
		local line = c.line(a)
		local body = c.code:sub(e + 1, e + 3000)
		local checked = false
		for _, arg in args do
			local ea = esc(arg)
			if body:find("typeof%s*%(%s*" .. ea .. "%f[^%w_]") or body:find("type%s*%(%s*" .. ea .. "%f[^%w_]") or body:find("t%.[%w_]+%s*%(%s*" .. ea .. "%f[^%w_]") then
				checked = true
			end
			if writesRaw(body, arg) then
				table.insert(out, finding("S2", "high", c.s, line,
					"Remote handler puts a client-sent value (" .. arg .. ") straight into a .Value",
					"Exploiters can send any number. Only accept *what* the player wants (like an item id), look up the amount on the server, and check it."))
			end
		end
		if not checked then
			table.insert(out, finding("S1", "medium", c.s, line,
				"Remote handler uses client arguments without type checks",
				"Exploiters can send any value. Check each argument with typeof() (and ranges) before using it."))
		end
	end
	return out
end)

-- S3: InvokeClient from the server
table.insert(perScript, function(c: Ctx): { Finding }
	local p = c.code:find(":%s*InvokeClient%s*%(")
	if p and c.s.kind ~= "client" then
		return { finding("S3", "medium", c.s, c.line(p), "Server calls InvokeClient",
			"A client can never answer and hang this server thread, or make it error. Use a RemoteEvent and wait with a timeout instead.") }
	end
	return {}
end)

-- S4: loadstring / require(assetId) / getfenv: classic backdoor patterns
table.insert(perScript, function(c: Ctx): { Finding }
	local out = {}
	local p = c.code:find("%f[%w_]loadstring%s*%(")
	if p then
		table.insert(out, finding("S4", "high", c.s, c.line(p), "Script uses loadstring",
			"loadstring runs any code it is given. Remove it. If it came from a free model, the model may contain a backdoor."))
	end
	local q = c.code:find("%f[%w_]require%s*%(%s*%d+%s*%)")
	if q then
		table.insert(out, finding("S4", "high", c.s, c.line(q), "Script requires a module by asset id",
			"require(<number>) downloads code you can't see. That's how most backdoors work. Copy trusted modules into your game instead."))
	end
	local g = c.code:find("%f[%w_]getfenv%s*%(") or c.code:find("%f[%w_]setfenv%s*%(")
	if g then
		table.insert(out, finding("S4", "medium", c.s, c.line(g), "Script uses getfenv/setfenv",
			"These are rare in normal games and common in hidden backdoors from free models. Check where this script came from."))
	end
	return out
end)

-- S5: client changing leaderstats
table.insert(perScript, function(c: Ctx): { Finding }
	if c.s.kind ~= "client" then
		return {}
	end
	local p = c.text:find("leaderstats")
	if p and c.code:find("%.Value%s*[%+%-]?=[^=]") then
		return { finding("S5", "medium", c.s, c.line(p), "LocalScript changes leaderstats",
			"Changes made on the client aren't saved and other players don't see them. Ask the server with a RemoteEvent.") }
	end
	return {}
end)

-- M2/M4: ProcessReceipt quality
table.insert(perScript, function(c: Ctx): { Finding }
	local out = {}
	local p = c.code:find("ProcessReceipt%s*=[^=]")
	if not p then
		return out
	end
	if not c.text:find("PurchaseId") then
		table.insert(out, finding("M2", "medium", c.s, c.line(p), "ProcessReceipt doesn't track PurchaseId",
			"Roblox can call ProcessReceipt more than once for the same purchase. Save receipt.PurchaseId with the player's data and skip ids you've already granted."))
	end
	if c.s.kind ~= "client" then
		local q = c.code:find("LocalPlayer", p, true)
		if q then
			table.insert(out, finding("M4", "high", c.s, c.line(q), "ProcessReceipt uses LocalPlayer on the server",
				"LocalPlayer is always nil on the server, so the grant fails. Use Players:GetPlayerByUserId(receipt.PlayerId) and return NotProcessedYet if the player isn't ready."))
		end
	end
	return out
end)

-- D1/D2: DataStore safety
local NET_CALLS = { "GetAsync", "SetAsync", "UpdateAsync", "IncrementAsync", "RemoveAsync" }
local WRAP_WORDS = { "pcall", "retry", "promise", "safecall", "trycall" }

local function mentionsWrap(s: string): boolean
	local l = s:lower()
	for _, w in WRAP_WORDS do
		if l:find(w, 1, true) then
			return true
		end
	end
	return false
end

local function isWrapped(c: Ctx, pos: number): boolean
	local line = c.line(pos)
	for l = math.max(1, line - 3), line do
		if mentionsWrap(lineText(c.code, c.starts, l)) then
			return true
		end
	end
	for _, fn in c.struct.functionsAt(pos) do
		-- `pcall(function() ... end)` or a retry helper wrapping this function
		if mentionsWrap(c.code:sub(c.starts[fn.line], fn.pos)) then
			return true
		end
		-- a named function that is itself called through pcall/retry somewhere in the script
		if fn.name then
			local n = esc(fn.name:lower())
			for _, w in WRAP_WORDS do
				if c.lowerCode:find(w .. "[%w_]*%s*%(%s*[%w_%.:]*" .. n .. "%f[^%w_]") then
					return true
				end
			end
		end
	end
	return false
end

table.insert(perScript, function(c: Ctx): { Finding }
	if c.s.kind == "client" then
		return {}
	end
	local out = {}
	local unwrapped, sets, firstSet = 0, 0, nil :: number?
	for _, call in NET_CALLS do
		-- A script that defines its own `GetAsync` (a wrapper class) calls that, not Roblox's DataStore.
		local ownMethod = c.code:find("function%s+[%w_%.]+[:%.]" .. call .. "%s*%(") or c.code:find("%f[%w_]" .. call .. "%s*=%s*function")
		for pos in c.code:gmatch("():%s*" .. call .. "%s*%(") do
			if ownMethod and call ~= "SetAsync" then
				continue
			end
			local lineStart = c.starts[c.line(pos)]
			if c.code:sub(lineStart, (pos :: any) - 1):find("function%s+[%w_%.]*$") then
				continue -- a method *definition* like `function Profile:SetAsync()`
			end
			if not isWrapped(c, pos) then
				unwrapped += 1
				if unwrapped <= 3 then
					table.insert(out, finding("D2", "high", c.s, c.line(pos), call .. " isn't wrapped in pcall",
						"DataStore calls fail sometimes. Without pcall the script errors and the player's data may never load or save. Wrap it in pcall and retry."))
				end
			end
			if call == "SetAsync" then
				sets += 1
				firstSet = firstSet or c.line(pos)
			end
		end
	end
	if sets > 0 then
		table.insert(out, finding("D1", "medium", c.s, firstSet,
			if sets == 1 then "SetAsync can overwrite newer data" else ("SetAsync used %d times: it can overwrite newer data"):format(sets),
			"If two servers save the same player, the older data can win. Use UpdateAsync, or a session-locking module like ProfileStore."))
	end
	return out
end)

-- P1: deprecated globals (quick-fixable)
-- What each old global becomes. spawn() waits a frame before running, so task.defer (not task.spawn)
-- keeps the same timing.
local REPLACEMENT = { wait = "wait", spawn = "defer", delay = "delay" }

-- True if the script makes its own `name` (a local, a function or a parameter), so calls aren't the global.
local function shadows(code: string, name: string): boolean
	local n = "%f[%w_]" .. name .. "%f[^%w_]"
	return code:find("local%s+function%s+" .. name .. "%f[^%w_]") ~= nil
		or code:find("%f[%w_]function%s+" .. name .. "%s*%(") ~= nil
		or code:find("local%s+[%w_%s,]-" .. n) ~= nil
		or code:find("function%s*[%w_%.:]*%s*%([^%)]-" .. n) ~= nil
		or code:find("for%s+[%w_%s,]-" .. n .. "[%w_%s,]-%s+in%f[%W]") ~= nil
end

local function deprecatedCalls(code: string, starts: { number }, name: string): { number }
	local out = {}
	if shadows(code, name) then
		return out
	end
	for pos in code:gmatch("()%f[%w_]" .. name .. "%s*%(") do
		local prev = if pos > 1 then code:sub(pos - 1, pos - 1) else ""
		local lineStart = starts[lineAt(starts, pos)]
		if prev ~= "." and prev ~= ":" and not code:sub(lineStart, (pos :: any)):find("function%s+[%w_%.]*$") then
			table.insert(out, pos)
		end
	end
	return out
end

-- A call is safe to rewrite when its result isn't used, or only as a condition: wait() returns two values
-- and task.wait() one, so `local a, b = wait()` would change meaning.
local function safeToRewrite(code: string, pos: number, name: string): boolean
	if name ~= "wait" then
		return true -- spawn/delay results are never meaningful
	end
	local before = code:sub(1, pos - 1):gsub("%s+$", "")
	if before == "" then
		return true
	end
	for _, kw in { "do", "then", "else", "repeat", "while", "until", "end", "and", "or", "not" } do
		if before:sub(-#kw) == kw and not before:sub(-#kw - 1, -#kw - 1):match("[%w_]") then
			return true
		end
	end
	local last = before:sub(-1)
	-- a new statement starts after `)` `]` `}` an identifier/number or `;` on a previous line
	local lineBreak = code:sub(1, pos - 1):match("\n%s*$") ~= nil
	return last == ";" or (lineBreak and (last:match("[%w_%)%]}\"']") ~= nil))
end

table.insert(perScript, function(c: Ctx): { Finding }
	local out = {}
	for _, name in { "wait", "spawn", "delay" } do
		local calls = deprecatedCalls(c.code, c.starts, name)
		if #calls > 0 then
			local new = "task." .. REPLACEMENT[name]
			local unsafe = 0
			for _, pos in calls do
				if not safeToRewrite(c.code, pos, name) then
					unsafe += 1
				end
			end
			local fix = new .. "() is more accurate and isn't throttled."
			if unsafe > 0 then
				fix ..= (" Change it by hand: %s uses the value wait() returns, and task.wait() returns different values."):format(
					if unsafe == 1 then "one call" else unsafe .. " calls")
			else
				fix ..= " Fix it shows the exact change first."
			end
			local f = finding("P1", "low", c.s, c.line(calls[1]),
				if #calls == 1 then "Old " .. name .. "() instead of " .. new .. "()" else ("Old %s() used %d times"):format(name, #calls), fix)
			if unsafe == 0 then
				f.fixable = new
			end
			table.insert(out, f)
		end
	end
	return out
end)

-- P2: `while true do` loop that never yields: freezes the server or the player's game
table.insert(perScript, function(c: Ctx): { Finding }
	local out = {}
	for _, w in c.struct.whiles do
		if w.cond == "true" or w.cond == "1" then
			local b = w.body:lower()
			local yields = b:find("wait") or b:find("yield") or b:find("async") or b:find("invoke")
			local exits = b:find("%f[%w_]break%f[^%w_]") or b:find("%f[%w_]return%f[^%w_]") or b:find("%f[%w_]error%s*%(")
			if not (yields or exits) then
				table.insert(out, finding("P2", "high", c.s, w.line, "`while true do` loop never waits",
					"This loop runs forever without pausing and freezes the game. Add task.wait() inside it, or use RunService.Heartbeat."))
			end
		end
	end
	return out
end)

-- P3: Instance.new with a parent argument
table.insert(perScript, function(c: Ctx): { Finding }
	local p = c.text:find("Instance%.new%s*%(%s*[\"'][%w_]+[\"']%s*,%s*[^%)%s]")
	if p then
		return { finding("P3", "low", c.s, c.line(p), "Instance.new(class, parent) sets the parent too early",
			"Setting Parent first makes Roblox replicate every later property change. Create it, set its properties, then set Parent last.") }
	end
	return {}
end)

-- A1: Humanoid:LoadAnimation / AnimationController:LoadAnimation are deprecated; load on the Animator.
table.insert(perScript, function(c: Ctx): { Finding }
	local lower = c.code:lower()
	local p = lower:find("humanoid[%w_]*%s*:%s*loadanimation%s*%(")
		or lower:find("animationcontroller[%w_]*%s*:%s*loadanimation%s*%(")
	if p then
		return { finding("A1", "low", c.s, c.line(p), "Animation loaded on the Humanoid instead of the Animator",
			"Humanoid:LoadAnimation is deprecated and can replicate animations wrongly between client and server. Load it on the Animator inside the Humanoid: humanoid:WaitForChild(\"Animator\"):LoadAnimation(anim).") }
	end
	return {}
end)

-- Project-wide rules ---------------------------------------------------------
local function projectRules(ctxs: { Ctx }): { Finding }
	local out = {}
	local receipts: { Script } = {}
	local prompts: Script?, removing: Script?, finishedGrant: Script? = nil, nil, nil
	local bindClose = false
	for _, c in ctxs do
		if c.code:find("ProcessReceipt%s*=[^=]") then
			table.insert(receipts, c.s)
		end
		if c.s.kind ~= "client" and not finishedGrant and c.code:find("PromptProductPurchaseFinished%s*:%s*Connect") then
			finishedGrant = c.s
		end
		if not prompts and c.code:find("PromptProductPurchase%s*%(") then
			prompts = c.s
		end
		local saves = c.code:find(":%s*SetAsync%s*%(") or c.code:find(":%s*UpdateAsync%s*%(") or c.code:find(":%s*IncrementAsync%s*%(")
		if c.s.kind ~= "client" and not removing and c.code:find("PlayerRemoving") and saves then
			removing = c.s
		end
		if c.code:find("BindToClose%s*%(") then
			bindClose = true
		end
	end
	if #receipts == 0 and finishedGrant then
		table.insert(out, finding("M1", "high", finishedGrant :: Script, nil, "Purchases are granted from PromptProductPurchaseFinished",
			"That event only fires for players in your game, so people who buy from the Store tab never get their item. Grant in MarketplaceService.ProcessReceipt and return PurchaseGranted only after the grant is saved."))
	elseif #receipts == 0 and prompts then
		table.insert(out, finding("M1", "medium", prompts :: Script, nil, "Developer products are sold but nothing sets ProcessReceipt",
			"Roblox auto-approves the purchase, so players pay but nothing is granted. If these aren't donations, grant items in one ProcessReceipt callback."))
	end
	if #receipts > 1 then
		for _, s in receipts do
			table.insert(out, finding("M3", "medium", s, nil, "ProcessReceipt is set in " .. #receipts .. " scripts",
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
local ORDER = { high = 1, medium = 2, low = 3 }

-- Rule catalogue: shown in the plugin's "Why?" panel and rule settings ------------------
export type RuleInfo = { id: string, group: string, name: string, bad: string, good: string }
Rules.RULES = {
	{ id = "S1", group = "Exploits", name = "Unchecked remote arguments",
		bad = "Remote.OnServerEvent:Connect(function(player, itemId)\n\tgive(player, itemId)\nend)",
		good = "Remote.OnServerEvent:Connect(function(player, itemId)\n\tif typeof(itemId) ~= \"string\" then return end\n\tgive(player, itemId)\nend)" },
	{ id = "S2", group = "Exploits", name = "Client chooses the amount",
		bad = "Remote.OnServerEvent:Connect(function(player, amount)\n\tcoins.Value += amount\nend)",
		good = "local PACKS = { small = 100, big = 500 }\nRemote.OnServerEvent:Connect(function(player, pack)\n\tif not PACKS[pack] then return end\n\tcoins.Value += PACKS[pack]\nend)" },
	{ id = "S3", group = "Exploits", name = "Server waits on InvokeClient",
		bad = "local answer = Fn:InvokeClient(player)",
		good = "AskEvent:FireClient(player)\n-- reply with another RemoteEvent, and give up after a timeout" },
	{ id = "S4", group = "Exploits", name = "Backdoor patterns",
		bad = "-- loading a module by its asset ID number\n-- or running text as code with loadstring",
		good = "-- copy trusted modules into your game\nlocal Module = require(script.Module)" },
	{ id = "S5", group = "Exploits", name = "Client edits leaderstats",
		bad = "-- LocalScript\nplayer.leaderstats.Coins.Value = 99999",
		good = "-- LocalScript: ask the server instead\nBuyRemote:FireServer(\"sword\")" },
	{ id = "M1", group = "Purchases", name = "Purchases not granted in ProcessReceipt",
		bad = "MPS.PromptProductPurchaseFinished:Connect(function(id, product, ok)\n\tif ok then give(id) end\nend)",
		good = "MPS.ProcessReceipt = function(receipt)\n\t-- grant, save, then:\n\treturn Enum.ProductPurchaseDecision.PurchaseGranted\nend" },
	{ id = "M2", group = "Purchases", name = "Receipts not tracked",
		bad = "MPS.ProcessReceipt = function(receipt)\n\tgive(receipt.PlayerId)\nend",
		good = "if data.Purchases[receipt.PurchaseId] then\n\treturn Enum.ProductPurchaseDecision.PurchaseGranted\nend\ndata.Purchases[receipt.PurchaseId] = true" },
	{ id = "M3", group = "Purchases", name = "ProcessReceipt set twice",
		bad = "-- ShopA: MPS.ProcessReceipt = handleA\n-- ShopB: MPS.ProcessReceipt = handleB",
		good = "-- one script: MPS.ProcessReceipt = function(r)\n--   return HANDLERS[r.ProductId](r)\n-- end" },
	{ id = "M4", group = "Purchases", name = "LocalPlayer in a server receipt",
		bad = "MPS.ProcessReceipt = function(receipt)\n\tlocal p = Players.LocalPlayer",
		good = "MPS.ProcessReceipt = function(receipt)\n\tlocal p = Players:GetPlayerByUserId(receipt.PlayerId)" },
	{ id = "D1", group = "Saving", name = "SetAsync can overwrite data",
		bad = "store:SetAsync(key, data)",
		good = "store:UpdateAsync(key, function(old)\n\treturn data\nend)" },
	{ id = "D2", group = "Saving", name = "DataStore call without pcall",
		bad = "local data = store:GetAsync(key)",
		good = "local ok, data = pcall(function()\n\treturn store:GetAsync(key)\nend)" },
	{ id = "D3", group = "Saving", name = "No save on shutdown",
		bad = "Players.PlayerRemoving:Connect(save)",
		good = "Players.PlayerRemoving:Connect(save)\ngame:BindToClose(function()\n\tfor _, p in Players:GetPlayers() do save(p) end\nend)" },
	{ id = "P1", group = "Performance", name = "Old wait/spawn/delay",
		bad = "wait(1)\nspawn(fn)",
		good = "task.wait(1)\ntask.defer(fn)" },
	{ id = "P2", group = "Performance", name = "Loop that never waits",
		bad = "while true do\n\tpart.CFrame *= spin\nend",
		good = "RunService.Heartbeat:Connect(function(dt)\n\tpart.CFrame *= spin\nend)" },
	{ id = "P3", group = "Performance", name = "Parent set too early",
		bad = "local p = Instance.new(\"Part\", workspace)\np.Size = size",
		good = "local p = Instance.new(\"Part\")\np.Size = size\np.Parent = workspace" },
	{ id = "A1", group = "Animation", name = "LoadAnimation on the Humanoid",
		bad = "local track = humanoid:LoadAnimation(runAnim)",
		good = "local animator = humanoid:WaitForChild(\"Animator\")\nlocal track = animator:LoadAnimation(runAnim)" },
}
Rules.RULE_BY_ID = {}
for _, r in Rules.RULES do
	Rules.RULE_BY_ID[r.id] = r
end

-- Stable identity for a finding across checks (line numbers move as you edit).
function Rules.findingKey(f: Finding): string
	return f.rule .. "|" .. f.path .. "|" .. f.title
end

-- 100, minus 15 per high, 6 per medium, and up to 10 for low issues in total.
function Rules.score(findings: { Finding }): number
	local penalty, lowPenalty = 0, 0
	for _, f in findings do
		if f.severity == "low" then
			lowPenalty = math.min(lowPenalty + WEIGHT.low, 10) -- style issues never sink a game alone
		else
			penalty += WEIGHT[f.severity]
		end
	end
	return math.max(0, 100 - penalty - lowPenalty)
end

export type Options = { disabled: { [string]: boolean }? }

-- Suggestions ------------------------------------------------------------------------------
-- Honest by design: each one names what in the code triggered it, and none of them affect the score.
local function requires(c, name: string): boolean
	for args in c.text:gmatch("require%s*(%b())") do
		if args:find(name, 1, true) then
			return true
		end
	end
	return false
end

function Rules.suggest(ctxs: { any }, libs: { [string]: boolean }, scriptCount: number): { Suggestion }
	local out: { Suggestion } = {}
	local uses = table.clone(libs)
	local rawSaves, handlers = {}, 0
	for _, c in ctxs do
		for _, name in { "ProfileStore", "ProfileService", "DataStore2", "Lapis" } do
			if requires(c, name) then
				uses[name] = true
			end
		end
		if c.code:find("local%s+t%s*=%s*require") then
			uses.t = true
		end
		if c.s.kind ~= "client" and c.code:find(":GetDataStore%s*%(") then
			table.insert(rawSaves, c.s.path:match("([^%.]+)$") or c.s.path)
		end
		for _ in c.code:gmatch("%.OnServerEvent%s*:%s*Connect") do
			handlers += 1
		end
		for _ in c.code:gmatch("%.OnServerInvoke%s*=") do
			handlers += 1
		end
	end
	local sessionLib = uses.ProfileStore or uses.ProfileService or uses.Lapis or libs["Suphi's DataStore Module"]

	local function names(list: { string }): string
		if #list <= 2 then
			return table.concat(list, " and ")
		end
		return list[1] .. ", " .. list[2] .. " and " .. (#list - 2) .. " more"
	end
	if #rawSaves > 0 and not sessionLib then
		table.insert(out, {
			id = "profilestore", kind = "Library", title = "Consider ProfileStore for player data",
			why = names(rawSaves) .. (if #rawSaves == 1 then " saves" else " save") .. " with DataStores directly. ProfileStore adds session locking, so a player who switches servers quickly can't load old data or duplicate items, and it retries and saves on shutdown for you.",
			how = "Free and open source, by loleris (MAD STUDIO). Search “ProfileStore” on the Roblox DevForum. Your current saving can still be correct; this covers the hard edge cases.",
		})
	elseif #rawSaves > 0 and uses.ProfileStore then
		table.insert(out, {
			id = "profilestore-mixed", kind = "Library", title = "Move " .. names(rawSaves) .. " onto ProfileStore too",
			why = "This game already uses ProfileStore, but " .. names(rawSaves) .. (if #rawSaves == 1 then " still calls" else " still call") .. " GetDataStore directly. Data saved that way has no session locking, and two systems saving the same player can overwrite each other.",
			how = "Keep player data in one ProfileStore profile. Leaderboards (OrderedDataStore) and global settings are fine to keep separate.",
		})
	end
	if uses.ProfileService and not uses.ProfileStore then
		table.insert(out, {
			id = "profileservice", kind = "Library", title = "ProfileService has a newer version: ProfileStore",
			why = "This game uses ProfileService. Its author released ProfileStore as the newer version, with a simpler API.",
			how = "Search “ProfileStore” on the Roblox DevForum. ProfileService still works, so only switch when you have time to test saving.",
		})
	end
	if uses.DataStore2 and not uses.ProfileStore then
		table.insert(out, {
			id = "datastore2", kind = "Library", title = "DataStore2 doesn't lock sessions",
			why = "This game uses DataStore2. It caches and backs up data, but two servers can still write the same player's data at once.",
			how = "For a new game, ProfileStore handles this. Moving an existing game needs a migration plan, so don't rush it.",
		})
	end
	if handlers >= 3 and not uses.t then
		table.insert(out, {
			id = "t", kind = "Library", title = "Check remote arguments with the t library",
			why = ("Found %d remote handlers. Every one has to check what the client sent (rule S1). The free t library makes that one line."):format(handlers),
			how = "local check = t.tuple(t.string, t.integer)\nif not check(itemId, amount) then return end\nSearch “t runtime typechecker” on GitHub (by osyrisrblx).",
		})
	end
	if scriptCount >= 25 then
		table.insert(out, {
			id = "rojo", kind = "Tool", title = "Bigger games are easier with Rojo and Selene",
			why = ("This place has %d scripts. Rojo lets you edit them in VS Code and keep history in git, and Selene is a linter that finds bugs Shipshape doesn't look for, like unused or misspelled variables."):format(scriptCount),
			how = "Both are free: rojo.space and github.com/Kampfkarren/selene.",
		})
	end
	return out
end

-- Things no code scanner can check. Shown with every report so the score isn't mistaken for a guarantee.
Rules.CANT_CHECK = {
	{ title = "Play with more than one player", how = "Test tab › Clients and Servers starts a local server with 2 or more players. Trading, saving and remotes often break only then." },
	{ title = "Try it on a phone screen", how = "Test tab › Device emulator. Check that buttons fit and can be tapped." },
	{ title = "Watch the Output while you play", how = "Errors there (or in the Developer Console, F9, in a live game) are bugs Shipshape can't see." },
	{ title = "Walk through every purchase", how = "Studio test purchases are free but only cover the prompt. Read your ProcessReceipt once more: grant the item, save it, and only then return PurchaseGranted." },
}

function Rules.scan(scripts: { Script }, options: Options?): Report
	local disabled = (options and options.disabled) or {}
	local findings: { Finding } = {}
	local skipped = {}
	local ignored = 0
	local ctxs: { Ctx } = {}
	local ignoreMaps = {}
	local libs: { [string]: boolean } = {}
	for _, s in scripts do
		local lib = detectLibrary(s.source)
		local map, whole = ignoreMap(s.source)
		if lib then
			libs[lib] = true
			table.insert(skipped, { path = s.path, reason = "Trusted library: " .. lib })
			continue
		elseif whole then
			table.insert(skipped, { path = s.path, reason = "shipshape: ignore-file" })
			continue
		end
		local code, text = views(s.source)
		local starts = lineStarts(s.source)
		table.insert(ctxs, {
			s = s,
			code = code,
			lowerCode = code:lower(),
			text = text,
			starts = starts,
			struct = structure(code, starts),
			line = function(pos: number): number
				return lineAt(starts, pos)
			end,
		})
		ignoreMaps[s.path] = map
	end
	local function add(f: Finding)
		if disabled[f.rule] then
			return
		end
		local map = ignoreMaps[f.path]
		if map and isIgnored(map, f) then
			ignored += 1
		else
			table.insert(findings, f)
		end
	end
	for _, c in ctxs do
		for _, rule in perScript do
			for _, f in rule(c) do
				add(f)
			end
		end
	end
	for _, f in projectRules(ctxs) do
		add(f)
	end
	table.sort(findings, function(a, b)
		if ORDER[a.severity] ~= ORDER[b.severity] then
			return ORDER[a.severity] < ORDER[b.severity]
		end
		if a.path ~= b.path then
			return a.path < b.path
		end
		return (a.line or 0) < (b.line or 0)
	end)
	local counts = { high = 0, medium = 0, low = 0 }
	for _, f in findings do
		counts[f.severity] += 1
	end
	return {
		suggestions = Rules.suggest(ctxs, libs, #scripts),
		score = Rules.score(findings),
		findings = findings,
		counts = counts,
		scanned = #scripts,
		skipped = skipped,
		ignored = ignored,
	}
end

-- Quick fixes -----------------------------------------------------------------
-- Returns the fixed source, or nil if there's nothing to fix. Only touches real code, never strings or comments.
local OLD_NAME = { ["task.wait"] = "wait", ["task.defer"] = "spawn", ["task.delay"] = "delay", ["task.spawn"] = "spawn" }

-- The lines Fix it would change: { line, before, after }. Empty if it isn't safe to change automatically.
function Rules.previewFix(source: string, fixable: string): { { line: number, before: string, after: string } }
	local name = OLD_NAME[fixable]
	if not name then
		return {}
	end
	local code = views(source)
	local starts = lineStarts(source)
	local positions = deprecatedCalls(code, starts, name)
	for _, pos in positions do
		if not safeToRewrite(code, pos, name) then
			return {}
		end
	end
	local lines = string.split(source, "\n")
	local byLine: { [number]: { number } } = {}
	local order = {}
	for _, pos in positions do
		local ln = lineAt(starts, pos)
		if not byLine[ln] then
			byLine[ln] = {}
			table.insert(order, ln)
		end
		table.insert(byLine[ln], pos - starts[ln] + 1)
	end
	local out = {}
	local new = fixable:match("^task%.(%a+)$")
	for _, ln in order do
		local text = lines[ln]
		local cols = byLine[ln]
		table.sort(cols, function(a, b) return a > b end)
		local after = text
		for _, col in cols do
			after = after:sub(1, col - 1) .. "task." .. new .. after:sub(col + #name)
		end
		table.insert(out, { line = ln, before = text, after = after })
	end
	return out
end

-- Returns the fixed source, or nil if there's nothing to fix or it isn't safe. Only touches real code,
-- never strings or comments, and only calls whose result isn't used in a way the new function changes.
function Rules.quickFix(source: string, fixable: string): string?
	local changes = Rules.previewFix(source, fixable)
	if #changes == 0 then
		return nil
	end
	local lines = string.split(source, "\n")
	for _, ch in changes do
		lines[ch.line] = ch.after
	end
	return table.concat(lines, "\n")
end

-- Adds `-- shipshape: ignore RULE` above `line` (same indentation). If that comment is already there,
-- adds the rule to it. Returns the new source.
function Rules.insertIgnore(source: string, line: number, rule: string): string
	local lines = string.split(source, "\n")
	local target = lines[line]
	if not target then
		return source
	end
	local above = lines[line - 1]
	if above and above:match("%-%-%s*shipshape:%s*ignore%s+[%u%d,%s]+$") then
		if not above:find("%f[%w]" .. rule .. "%f[^%w]") then
			lines[line - 1] = above:gsub("%s*$", "") .. ", " .. rule
		end
		return table.concat(lines, "\n")
	end
	local indent = target:match("^(%s*)") or ""
	table.insert(lines, line, indent .. "-- shipshape: ignore " .. rule)
	return table.concat(lines, "\n")
end

return Rules
