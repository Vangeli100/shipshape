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
Rules.VERSION = "0.9.1"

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

-- Library fingerprints ----------------------------------------------------------
-- Names and comments are easy to fake, and backdoors often pretend to be popular modules. So a file is
-- only skipped as a trusted library when its code matches a released version exactly (SHA-256 below).

-- BEGIN LIBRARY HASHES (generated by tools/library_hashes.py, don't edit by hand)
local LIBRARY_HASHES: { [string]: string } = {
	["06b537ae0da4d98eb87c7d42ad3c0628557a8123c3b38e30ad038b42fe577661"] = "DataStore2",
	["0cebc2bddf1ceac1fae20569557e1b1e7b0892a0b588b4068bfab736c0eb8eef"] = "DataStore2",
	["0ec397e33cd05002990539a5c97b28fe153f02b00279ef7d1fe1796d80ade074"] = "DataStore2",
	["0ef56609ad28e757423fc888933625a661f5b155a0b86b7fb6d8661f50143906"] = "DataStore2",
	["104018189bce44129ded4548bbf2ad3ea7be1551e94f7aa3d29551bf8269c3e1"] = "DataStore2",
	["115d1c5ae544b4bee2ab4d1ef8d89481f5e758f9ecf315706a5d613fd140a3f6"] = "DataStore2",
	["1174d3c6ee3c6be6004aced1ed1a3e92d1670d99c7f6eb07238d605a481e2a4f"] = "DataStore2",
	["15060b065c312ca822590eda28e049224366f93c8d92ae12fb89cb6e970e39c0"] = "DataStore2",
	["174e9bf9cf4662befd2388c0a34fedc522718e3ebcb5a74b66dca684bb61f7e7"] = "DataStore2",
	["17ae2dee596bf4feeb1f4996098c59bda3c176d6a44b66b2a3ec7d515c2080a8"] = "DataStore2",
	["18ae33a794b885ebbfcf921836167a4ba585169553423180666740b86d0d7fc5"] = "DataStore2",
	["1cb52d711fd71696435c6e60e14191f851b8e63b9689c3d4ecce68d1daa97c18"] = "DataStore2",
	["1eb714942329d482ac62c4f8fcfd950c62cfaf87d7d8e6e56709cec68ee36e1b"] = "DataStore2",
	["20089fcc709646a2e52d01d7680c104b13ca585a48c79120726ba5312adfc82f"] = "DataStore2",
	["22aff78f28a9982bc13c7aac1e08d34b2741b5e46ca33223e3917695deb91bc9"] = "DataStore2",
	["2321bca9275909a4e935f298a72077dffd389751441c992b66a71d60123fce17"] = "DataStore2",
	["2801687c81cb27b547e04d963aae800c8f373f895f542919c31a6a8c5d4b2b44"] = "DataStore2",
	["33bcc7474f7d3b641ae65ea289143cd7342f2a7054141b363ee3a624cfcb5431"] = "DataStore2",
	["3439610798de550521acb95486aa5f1ad08e59223a83a5d23cb847518530fdf4"] = "DataStore2",
	["359c78d87b2bc09b0320a3894c3d6f840bc10e14d324089d18b31240e415fde3"] = "DataStore2",
	["370c05d917eee7990e54fd5f24b0368d5439af962f1bc8edb27530fd1f304295"] = "DataStore2",
	["39356a7ca9f65c9d9033e3cebf21608d34038d5fa331e4b99ea8b563069fdd8d"] = "DataStore2",
	["41b14b36fb18b6bcabfc906c4109741875f8009250669686a777ca84c2a60b42"] = "DataStore2",
	["42877df7af0d2fcb29f2d8c42326ce47159655513edc4da66b092240154ac5e6"] = "DataStore2",
	["4649c890dc1ecc11f0a3056991492bd452de858beb3f953ce1d1360619542f7f"] = "DataStore2",
	["4a06da078052e9b760f5f8d918a17b36870623081822f19d326c13b68e2961ae"] = "DataStore2",
	["4c8fee59aa303364225bc3558f7dffe87ee057682322188313295241aa933bb9"] = "DataStore2",
	["4d2246a40687fc1b0a30d1e9812f75c7cfd4f036c327d307b65ca2f110a2b532"] = "DataStore2",
	["4e23818b10a4248d83d4845a321b38273260b299fb2ab305da2c4d1a002d01b1"] = "DataStore2",
	["4ffe9b002ffd82b46d15ec62c4b569ded4a5e497b432ab2a7f9c28c47ba41cbf"] = "DataStore2",
	["588b1d00cf11ca21a6e9bccc5b54191693d11a267d03cae1c8168c31edb85968"] = "DataStore2",
	["5b78a97db8cd89f0de971f350b0db81770abf89aa0a9ff138ab1c211e053924f"] = "DataStore2",
	["5c5edf00f935c755f435a29ea60dc67b106241981eab0f8fce66abd1652de431"] = "DataStore2",
	["628047411aaa0ee6c3a83a0958a6b81342e2f27eea2167293142c3a31052d03e"] = "DataStore2",
	["62b36d4b4302f8ee4bde2049c748815fe76b7ec9e0bef2d493493c6d939ccf60"] = "DataStore2",
	["62c1230c04e5674f072618a0c26a0b4a68c76f97439d33ceb6bc7d02bd497ed0"] = "DataStore2",
	["6452f3b6828f2a2311735ae51776022237615150427923f9d79f3e3c96e82c54"] = "DataStore2",
	["68fb72cc7dbb69c7ca78a61a73293f3e59d51f79238dec2f469884e3e6096af6"] = "DataStore2",
	["69b13a2be78c2ebe30a5e7e0c0de895c188d19f32417d07685e546c2305ec5bb"] = "DataStore2",
	["6cd239b5350e34c0cf03396ad3fddbaf4f488baadd3c41ef39752f38720d31ac"] = "DataStore2",
	["6f68778d1eb691aba70341d7601e49c3897a372c7bc8d1d40024564dcb866366"] = "DataStore2",
	["717207a6503e006ff7b5c791ce6c53853b43a2c2924af2f95685c5aa804bff21"] = "DataStore2",
	["7268de28f9b09863157d137990c173452bd32eaff5df06f1f8480dbec5944bad"] = "DataStore2",
	["72cc126843f47ed2c2392c830fb540151d7f790e6fbfdbfbe1d0598f745887ab"] = "DataStore2",
	["7705040e9b07f9234d8fe42270297f79fbb60037f59c8cf6398bfbfb9e2161be"] = "DataStore2",
	["793916044290c06758f94b9a4e7f2fd8432224a8a30157d56470cd16b1de365d"] = "DataStore2",
	["79d74c3f6ffe5fab0f07cc389dda0b4fc4c6c4e61ee0667a678db5ff6c809d43"] = "DataStore2",
	["7b2e4ed7dfd54c1618c891775206c814aa63623573514aacfd81588e8e31fc95"] = "DataStore2",
	["7bafedac77c37eb1fced1dd7b07dce6cb939d6069a33cbff957ce53c20055dec"] = "DataStore2",
	["7d242133f48ada890d2736cb2b97793dbff7c2173be1fe6189ed4b4ac3eca2ed"] = "DataStore2",
	["7e7231d3b1bc76bd960a226bc694150d236ba883c94e32cbe9a5c059ce3db0ea"] = "DataStore2",
	["7f6fbbe6cb25bf9b975e8a2e82463408d49439e099808b3694ef9de88f71885a"] = "DataStore2",
	["7f94cd788e2cf83ac5d5076ec2b4bf3b873756ec178a7ba7bdb0793dcdb76238"] = "DataStore2",
	["81da78f1651f84c8daabc2afb3aacef037ee405a44896a9ca17ebe6a42b09756"] = "DataStore2",
	["82a2ae316e80e03fc19b2eebe7448bf02185aa9c16bc6d6d2c8adb3de5361b98"] = "DataStore2",
	["8c556d2d9cee0ee08529d9f7d22cd585100597686aadc812f1c307705a7cf728"] = "DataStore2",
	["8f0f2f9b21d355328e2260d2dff33b84f7d323a7996514f7213978bc7823f2ec"] = "DataStore2",
	["8f19ea1faef3b1bafe6534e25f1500b1f4cb84aabd3ff7e74c64b42e4fb05dbb"] = "DataStore2",
	["906d24b7b5b819b5e2233dc718be3f99933708e69aa7b6e86cbc0e4f5b18c912"] = "DataStore2",
	["92ae10b4afe9727da6a1dc755a0ea5c83dd141ca93d81b701c448fc9458a4312"] = "DataStore2",
	["93b16f115fda03abb81512335fbfd88bd784671b2c5436324540f3f2c7adb499"] = "DataStore2",
	["945a5054ffbfff798efa7cf81b402a20c73dd4e4cac47d2c59d514f7c36139fc"] = "DataStore2",
	["95b935856323b5ee29382a9cf8bc03c02bc0188ba9da698b82f54b1f0cb89fc8"] = "DataStore2",
	["9960c095bde221be92e52001ba040650bcf9afe99b8b6e61cbc8e44d9c10ea2b"] = "DataStore2",
	["99a5f5be202e9332a99bfc7fa9a4275b66cec36d256ac8075575cf9961f580cd"] = "DataStore2",
	["9bb445f583abaa17b0bcf180e378dd3012cb20a1ce889c57e13b363a35a90a90"] = "DataStore2",
	["9e455aab0ffc68774add52198b42cc680b392a00699cbecc3240f18f5cc09385"] = "DataStore2",
	["a17308b0e4c14f9d8ee14bb279e86cd827b2847a7e292e6c8f3426c18f1d343f"] = "DataStore2",
	["a1e7d7ad89f2528d95a6a582f850a867e48a0fd1947dc166f81cf95a5c02fc65"] = "DataStore2",
	["a30655f8f92c1539d3350e70dda4173402e0b403d499a66a037b31bada100c56"] = "DataStore2",
	["a57a8055a7f813d0217cff029af1598218022b6524b964142a3347cf47d76421"] = "DataStore2",
	["a5f25143787b8735162333bb4839474d677f42068508ebeeb5226ccf8581a5eb"] = "DataStore2",
	["ac8a3d73ef171420e0034ddc538a574700e9f6f65f8d7c20135577dacb8d9652"] = "DataStore2",
	["ae3919a1d1f90d7da1f507767d30dad5cb3a6a7910532dd44e4a4fda7301e825"] = "DataStore2",
	["ae77ec585b4afd2cfb52a59446ad829aaaf7c1905fcf3da3d87275374e905a3e"] = "DataStore2",
	["b0130927b298cc1bd5ae77cf87904e70446b1eed40dc5550691454440055d19d"] = "DataStore2",
	["b30b38ba3b3025aa27b46a86af74b543b58a269e8260703f3dcedf2fd5acf13f"] = "DataStore2",
	["b4867661675f2a435053360ed31910bc32626806c7d28d802a9070a104b96b78"] = "DataStore2",
	["b73a650e9866c6ab24622bb937b742ad8fec597c7526062ab47bd1a1196735b4"] = "DataStore2",
	["bbd6a2a748d2900fad8302f4b0e40de7d78cf11ca78cbd10f112766e66684aa7"] = "DataStore2",
	["bce3dd6552f0ee5073f6ec4c4fecd76b93cc04190d098c447e407b7a919020d5"] = "DataStore2",
	["beaa0715896f4e660f371ba371bdab854cdff4eecad4d5ceccc92717ada4d317"] = "DataStore2",
	["befc9c76192964eec80a60a534f480f830c66d0dd9bcc7b692305d1f7bccb643"] = "DataStore2",
	["bf41523a8ee49e7bdc953fa5dbb4ef4e4dcd4994f68db070bcc8d956365dc876"] = "DataStore2",
	["bfd69c506c237d19ebb77bb1f6824a7289b49ef5fe28056dd7b0d8deaed6eff3"] = "DataStore2",
	["c084c818fea7d29618256c476eec185dee3614339fca31d5ef5cd7dda52524bd"] = "DataStore2",
	["c4a899f9fee95ee137ca8d1e9493dbab65f2e2219c8fcaede2d24533520fee15"] = "DataStore2",
	["c643cf94001f18051327fcc4e4e2137f7ed5d4837806595595ce4db9f736bc87"] = "DataStore2",
	["cb30e4f9750e9f92a99b93077ed1485fd5a6aaddcae1810b6cbf1a5dd047cc99"] = "DataStore2",
	["cbd6c1c08b4421c6be25a357d7391f27fadd269eb287e3695999cdb5e1666275"] = "DataStore2",
	["d12d53ccdfe410989621fe7f1d670d42049862e43a30f211d433431280846063"] = "DataStore2",
	["d23ba6a586b315d2ebff4085ef523022a19bbb09b9fd488bccf9584004d7a03a"] = "DataStore2",
	["d7a33803c4d1edc0df892d56ef4dcc87bf20aba381b251bea5319fd6e7776be1"] = "DataStore2",
	["db98b79d30a9b9b7a17e26b7230a9a62b0a376b5fe9d767519566bbaa04a8260"] = "DataStore2",
	["e2123c199aa57be19cb05ea59d1e8e4583b31ca0fddbf2711de35794935b11c4"] = "DataStore2",
	["e23801ff5eced2282cf64b58e036b929784318cc6b6938722913e6bd94051831"] = "DataStore2",
	["e63a964053dcbdd2145ac66222534fe7cd7346ec765ddde83325720526484162"] = "DataStore2",
	["e67bde036fef950f2861be850003b085ba7f64e88a36f322380c3fdfb0c3cfba"] = "DataStore2",
	["e83a143dbde009de675f7cc65fe8cb1c665496e2965bdd714f80610da7b6060d"] = "DataStore2",
	["eba945fabf83735a092feebe1ab1e79194855c3a393b0f41bdb8b474c3cd9b5d"] = "DataStore2",
	["ed920fa5802578f6b1712edc56b7c5758a02fd7bfe718af350410c0a013500c1"] = "DataStore2",
	["f53099d69aedb6b508f1916900c8be56a897bbf20b8e6007b96c6c81322a55ae"] = "DataStore2",
	["f607d6a4e4c74761cdd9e78d2fc87073b4eb7e359333265496cd9e1d408cdfc7"] = "DataStore2",
	["f659981c287ea2e74be9bc695d4e9eaa604555eccf79f33052f3b1249c827078"] = "DataStore2",
	["f6ca7a6dc0bc9b178b0a0a399bd40e3a537f45d73b8072c87f906f0b50f52c06"] = "DataStore2",
	["f6f2663fbd109cad900f4d52754e48109a3f3ba13292209a99f7aedb43679241"] = "DataStore2",
	["f73e5af0e110be382e186547141550bcc3002c745068ac76076278040f7903a7"] = "DataStore2",
	["f86262a058578ec8fc3b5c2b36ed2572903cea3637044ec75379ed3eb3a749d2"] = "DataStore2",
	["f8bf14b9e77f88e8abb90a0af64128a27529e216af28aa0b723bb891b7d99813"] = "DataStore2",
	["fa09203886d020f0801dcff24e59c3b7982e28aac1efbe24aa97b7a513f0b064"] = "DataStore2",
	["fea105f0d6f93be2600da2ec5e66769e0d2b7a2014949f7f858be963771344c7"] = "DataStore2",
	["ff3d109cfc9f680ab9b6e4567252ca98ddaa17deed323f98b960f282c9455956"] = "DataStore2",
	["000b9f5cb41073534f6b8a03f37df2f84fca8003c6c4a3d671d5cdb61fb61328"] = "Lapis",
	["00c032acefe9905416ae2e61ce99aded5f1ecff66afdd56ddcd260b1107afbd5"] = "Lapis",
	["013712aedbb2a70da1ccb8ad9b55dbefa240b54ce99aa4a3be9a2b7379906f47"] = "Lapis",
	["024c86bea252f5b97fe894aa759212fb8ee932358608b6bbb3127da1ec1d5b35"] = "Lapis",
	["02b0257cde5d6d32e77b64a0afd7a27b1b0d72c7162831155a2f7ff9b8b7f104"] = "Lapis",
	["03c434457d70f0be72fa6d724db0e61d680cf09c635c14df134a0679dc22de6e"] = "Lapis",
	["04983bc9e65fe7c8ba30c9702895585acaa050dff9ff86dccf9e1ccad8b626d3"] = "Lapis",
	["09c0a2b5a4920a6ea2eb2a26de7cc430e8804dcccaf4e457d00345e4a2acca1d"] = "Lapis",
	["0ab15e94e0101eb5be20db933f64fd61ef9cacc1d98e01b173b330c4fc0de885"] = "Lapis",
	["0db563a184798ce7c6ed554dadb44d881dc5c2ab28779ee54a83304410944cb8"] = "Lapis",
	["114112c1028060c06f46f974066921967e697baf291ac7609dafbe72bb4bf8ef"] = "Lapis",
	["11598e34ef8c408e1dccc658bc8935ee1ee87633cb81229f37ceb543ef0d920a"] = "Lapis",
	["14408b96d8496d42825ce777b3d7b4cbdaf5c2e932e3d560681a3960b9177b7d"] = "Lapis",
	["1491c1001924a6dddae7d747b4ad1d3e702d4d8e0b3633b62bb53b885df265b3"] = "Lapis",
	["153509407021adbd67c35ebc2e52f1093c180b3b73d0f217484508d919e49deb"] = "Lapis",
	["15e252dbb682f49647935e100219352224466c6ffb1a6d296035a94d522465b0"] = "Lapis",
	["17e8b3101ecac6374143557cdd790e294354a19c431bc3390238f475468a89e1"] = "Lapis",
	["1887eea0d13f694ec7bc49516c3906c7e516f7b9c3f4ea4afa4f7ae6d669dc30"] = "Lapis",
	["1b99f9a4059ab5a852773621f3d0709d83b9b1a98b4a95a89f6b2159fabb29c3"] = "Lapis",
	["1d7a6166525d3b3c680fb1a868624c8246329fba34c5666a4c0fe8334fc41bbf"] = "Lapis",
	["1e58ac6c8752dd2208636250fd76e27f7dcf57e62fd3ba5eee173b2a95802c7c"] = "Lapis",
	["1e7850e239842a7bd1e079c88671b1aa91a271424c8e3857897ee22648365753"] = "Lapis",
	["1e7f0d576a450bcd7f128a8335d07014e4608822db2f200b2fb6bc3a6aaeec57"] = "Lapis",
	["23d8a8fac4db397f0f5dd92ca53a3403f97c8768ee0e2dd445607b5f9f020cd1"] = "Lapis",
	["2401cd9d2b964c43ebca5b16de0af9dc0b20ee390384d5f4224153373ca1ff90"] = "Lapis",
	["27a95d9e744d266bba8d6d80de2a17f082c075dc0fe4d336dd6d6584e04bdd21"] = "Lapis",
	["27b9e4b578884ecfced9d7d21317eec675c2e9e5b589b1a61205dd214a6355cd"] = "Lapis",
	["28c44540c3e35ecb3c8d06220600f5778593554a6a7dcf5f6e1ddcf41942147a"] = "Lapis",
	["28d5dc412c34e6aee953f11103384c08bab6783f170c32f013efdf6e4014e934"] = "Lapis",
	["2a145da14966f4088a6083d2ffdeab25b2269845bf889514c8f5b2fef0fff84d"] = "Lapis",
	["2a49a4922ae5e47285ec13619bd8cb29de8f00a794712b61f34fb5d545743eb5"] = "Lapis",
	["2b5c7843406f7a374044089aa054bc1275b79841f43b62ef1bbaaa146c1fd433"] = "Lapis",
	["2eb2466d15da8ccecadc00432104c5c226b052b679a239aea9a03f711b2c12b4"] = "Lapis",
	["304dad32fe0569c8ab83173e7b283361b1b7e43ecdedfd370a824a9d9964d0db"] = "Lapis",
	["30af2e3a06081cf02444ed4568148fe279b657dd7789c829e95411ae0e83700d"] = "Lapis",
	["30fd53229df95a2e05c675a1bf0c12a14ecf76249675130ddbc8e8f07484daf7"] = "Lapis",
	["3625cab9b48cc2a178382410778a12db6c3be8e6973990add7e2d637c0b817e6"] = "Lapis",
	["36eca0742e200eb185661d07f1827cfc71ebb250edfdf24e3d63c82b4f9b3976"] = "Lapis",
	["37c0a41ee4e7fb6b4e58ad02d71d4b9bb52760558b9e6965a64aa221bfc7f690"] = "Lapis",
	["3a0bb9eb63fa38221d9c3051e1161a3bf2d6df238efca4ed580fe05aa7433534"] = "Lapis",
	["3b0e947e0dec415676ca8831bab9f78c4e688f103678e5db6c01bd8ae77f9dbd"] = "Lapis",
	["3bac2696a9cee7b9b5f35088c4bf12bf628299956604d106a2363e97114dd01a"] = "Lapis",
	["3da71da7a12007d67658352a6abb36faa891561be31118c1a62a4f56f76a7486"] = "Lapis",
	["40ec1be113c944175f78ed3bcbcda11151e91563d76c0b963ddd2e5bbf3de278"] = "Lapis",
	["41f1886b2e2b839d4fb1fdc05717b505712020bae08f0d39a5d0d85fc2e47c91"] = "Lapis",
	["47646a490c11cd03d863f37dd208764cb88293bcbd4ca83c30dc8dd98347cfef"] = "Lapis",
	["4766c4c3bedf45678831d1fb30d32edcf986c49c8eba407f468185ae69d69873"] = "Lapis",
	["479f07492cd2b4191b459ce1658b7668c5ff80eb5367e08bbfb58c426f48ad36"] = "Lapis",
	["480123e2614d694d6b69c0d119bcb5634c3d76e266c3781d66f6a1f52c275db3"] = "Lapis",
	["4d3c68e787e53dd8981ef31e2fc15e5525494d4d868f87d554411e4dc399b48b"] = "Lapis",
	["50a617a12ca510a73dac8ba0177decba3b26a4339900585420ce2f941c146567"] = "Lapis",
	["50abbc4ae30574dd9567861e859d0ca566746fbeaf65674499ae95db6798b52d"] = "Lapis",
	["52506103410e45c69ae5c0ea3cd3cb3d95b8011ef4bf38147e84039847c0a7a4"] = "Lapis",
	["52e09566fa56e819e2ecbb956c53d617ab6412e8e560cd72fefa39f1ccae19af"] = "Lapis",
	["53f873e867ee72739c14e887a3a166b22e0fb98a609cc13d5d8af3608e7c6a1f"] = "Lapis",
	["5610fd3418a6bb35fdf36a7aa2db27ee0f01ba78551700d7246aa989acaa778f"] = "Lapis",
	["587035922b930c891cf9834d3d1a0d29d0f9b382aed15508f54557ef980a8875"] = "Lapis",
	["5aa0953f74fabcae3635692aba4ae5a5d1a67505dee727ffa9637c360aa22163"] = "Lapis",
	["5adb2ae315c48f5edd8532e7090892bddb5a32d3dd6faeb22e293e85a5cc7ff8"] = "Lapis",
	["5adcd24931ecbfa9aaaf9f78abe2ca9a53ef9c9ebc677088006a5fd2e04a638e"] = "Lapis",
	["5b4bc0c1fb1650f2183340ad38105447297aba38cb23825f015669e0357c9f42"] = "Lapis",
	["5c3ab2f4e78272d83f2e7cd0148e997eeb68766f18fedf26e0ee53f556101fcd"] = "Lapis",
	["5d7b6c8e1054fdedca9c0f3506d6ba747c8ecf1531530ca93205a00861872737"] = "Lapis",
	["5d8c20bc5fbbd1231f16ca00a4a0bf46bc182c082d94341d3a7fc07445b7f26a"] = "Lapis",
	["603f516c00f0edfed8f70ca3ba018969b2b3db4462a85d069a22a9ac38126c42"] = "Lapis",
	["61131907978412e14570fe6e9aaa6b26b2bff2efc01634802b9246d589c8e673"] = "Lapis",
	["64bb8d19df1bcc52e99bb09022e3b8163f85ca5b3dff3e9f596b013a4c0980fb"] = "Lapis",
	["64c5f9c08e0aefd94af76ad2567bde0aa9f2e9fd5f5654e0d6819ec80983b008"] = "Lapis",
	["695c996a2f9de5beed0f789dd3a5c9369aab294d18c010a6823b413a577ea2ac"] = "Lapis",
	["69f9f793145c44ef452632507bdbdad271850edc99ede9b37f77f9cc9e0c4ac5"] = "Lapis",
	["6a421179404d7565a668352f16f4ec9c759b4ee5625fd0230ebce25ce0a1b254"] = "Lapis",
	["6a639cb9b990978b12a947b954a14616f065205c93cb3ad8e0436f8f8d7b0fcf"] = "Lapis",
	["6aafdff2aa7033ad4f63bc927e3ca797af246bf7583e6e1bf3171ea64f1075b2"] = "Lapis",
	["6c4cd7f54b20b13651970592dc7d04f4fad5248f77611689fe89ec435df245e7"] = "Lapis",
	["72f342fd2e2c2ccb496e904ee96f1797b8e87ceff69d51d0fa10f56b4631570f"] = "Lapis",
	["7354857ea6b192d50cfdb5977953e0548284966efbac4d57a3755a990ab11680"] = "Lapis",
	["765c35b934ed5fb58dc1357e157993f5b069a778d28e395209f1797451cfee30"] = "Lapis",
	["76cab4868fa8c9737671f5bb885a7fcdc4989c2c8bd2965eaedda10747be5d36"] = "Lapis",
	["7c1bc190d092c17ba27415b4295cd7af7547d97f24f5ea71e1782be72cb5ff92"] = "Lapis",
	["7c80948612d87f7b7a5c16e08403dff4897156bdf327fdcfada3c33c9acac758"] = "Lapis",
	["7d3e31a990f8a98ca33e6c952a8d1020eefbc6e7fb9757a6e40479b2273eda19"] = "Lapis",
	["7e9ecf481af75395093d83c3e2420db143a8293dec24a9236c2fe7aa04aca696"] = "Lapis",
	["807feba0cb2db9b02ef6f6794a018235b7ef7c40750533e10f73333a85fe2762"] = "Lapis",
	["82d8e694bf3a3c42c3f9df25f2654191488a70996d1150febd097f527422d717"] = "Lapis",
	["82f81399d65978ede5b2ac3e68b44618d84170ffe8bec0925bf9b1b284635dc5"] = "Lapis",
	["83431f034e75c0ae1ae3520466416594bfa70bb795ad6ff4648de75ec70764c9"] = "Lapis",
	["8534ed3800209838b0fa70bc26f1929dc2b253479b3f42a428eeee8cacb66ef8"] = "Lapis",
	["856d0302104909dbd6b32e70b908c39cd544d62c2f481e25a6e5ec6dd2e16bc4"] = "Lapis",
	["87251a43a9c892be06d8832c0e5d6b74c60a1b26803f66caa18dd0cbd696aac1"] = "Lapis",
	["87c8024ddb8100dfb98dca159534bd92a7aba6cdcdc32fea7b9dcd7052a3f485"] = "Lapis",
	["8cc74c0a29bb43484abfde9e80da66c31a9354603a47331523e32eeca6a7a669"] = "Lapis",
	["8d1647a43b65dc9079bc11d244bdc54a8c923da42a5b6cf8e99a8ef9d922c3f8"] = "Lapis",
	["8e41fdc306f5338b03832ebd60c20166b27905c013a777b536a7ce6b95bb8be6"] = "Lapis",
	["8eef8940273ee8f25c78cd1c5aca114cd60ec65fbbeb038a8051451740251aa8"] = "Lapis",
	["901331226fdb9ccbf95e198017fe2f68a55145d2fdbf238f3e633452b20481f5"] = "Lapis",
	["9201db3a81a9e4119bd206d4a72ffe26e5514e743f9327beb00db90b2344582e"] = "Lapis",
	["94104673d75a6b4276950c2ae5102ee1946c92bfcd72e7a75712dc9c8be5d896"] = "Lapis",
	["94185bab3417c3f8554beeec80f1b30e6a9b30921f9f9bffe325c09c9470a8d6"] = "Lapis",
	["946beafcc216b7e9d4aaabc12ebb23d31c3ec3402897179e894cc10808ecef06"] = "Lapis",
	["9566dd3491d6e31f61dbc8bb2bccfbd023ab70fb9c7318bb8e4e5d94905a0823"] = "Lapis",
	["95b4f44a74b885769176e087f47cda0f7eeee79e14713e53023f7640c8149920"] = "Lapis",
	["9acd4742c1f16ecb35047370fd7f6a8c87ca4d97f6332bf3b7515c014ffe2a90"] = "Lapis",
	["9b3cd1ed61e0a674faa7d2ea35e70b9ce05c628e4ac297327712023e3c713b16"] = "Lapis",
	["9c06c9e6ba3aab12ab9f8dbe56943164e8c2e73a7fef8c9f8d13d288988d8fba"] = "Lapis",
	["9d5a2b308f41d298732444666ee6f42de4a137b05725092c205f219d8567b49c"] = "Lapis",
	["9e144824d19bd5db11d7fd54326a8b89a1bdd6c40f7a4ea13e80ec787012b350"] = "Lapis",
	["a1730795eba98c7b840dbc49488c835153fd5d554759f9e10fd0da898a5f3bf3"] = "Lapis",
	["a2903547ca0a03fe5574ad7e56c9bcf7a6accc0cc5609f245f63f9f094457f64"] = "Lapis",
	["a2bb008691228f06f301539c9a7feb2b143b90afc33713c42d5603ebfa1e3888"] = "Lapis",
	["a41efb05b0ecd0943a81ed4340620f366a3f069d7f95497b37cff7f590570124"] = "Lapis",
	["a42ff71d606f45432c04becfa5597314f9fbf8f173c296bd71b889bdbd5d17f7"] = "Lapis",
	["a533f2825cf6ed861363c2e0e996b3706e0ecacc14f29c95a17358c944f95b4b"] = "Lapis",
	["a576178853fb8ae776f1c0a359cb55618f5d228efb800ab3e20f5bb407f28e0c"] = "Lapis",
	["a6a59f7c46af1f38707f49787e6f76b937d4cd9977c442dde27c6d35a06db505"] = "Lapis",
	["a783135cdb90c068310ff098ea8793099b6798448f7ef313c0dd10037f55e851"] = "Lapis",
	["a804475325617d6154df000f1b0ce093870ba7b69f348e7e133e712321f6105a"] = "Lapis",
	["a85cfdead3a58170ea6ddaad17c8960d50516949012d4a75f5a5e796bb4e9eea"] = "Lapis",
	["aba4ee36f7824ffa59685e69963ed9f082cc404dd40b2675e464ceee48b884c9"] = "Lapis",
	["abc91a60ce9cb8209f6c5bf27a3f9fa73aa8bc06c122fc8ba6bfdef456e87749"] = "Lapis",
	["ac6e962340e63eca70ce2b2fc8913c7a2e3f54a405a51827e60b5c3344ab78c7"] = "Lapis",
	["afc0575ac11760bf8a455abdc73b9029028c38bff2bce653cbbfe3f3abb4aa26"] = "Lapis",
	["b0589af5d603af2da90fc887b8e69db345a08a44215997fe4db2826fa737ce72"] = "Lapis",
	["b0c77d1f249c2a5d008d40a2a7f33d5c8826bf16e5d1cd61202d3d8de820e79f"] = "Lapis",
	["b1492262c3b4b5ac451f0d8e278a9976654fe2f23b1b1983843ba1ff180ae024"] = "Lapis",
	["b23710698ba0e440b860b88f2452c75072563a3a5924b98a4dfa6f20002d5e45"] = "Lapis",
	["b23943dc13e9f9614350d0e9d265248e17d1fd36a4f4d1f7144b5ead670ae28b"] = "Lapis",
	["b39ecfb53061be2a2d094a63bcf105666916914b3aafb112ef8d2adeef8dae67"] = "Lapis",
	["bc1a259c81fc14f56765124a9c2e345f0422d92f676c4f330b3f20954a03aafc"] = "Lapis",
	["bc6a4498146878f0d82e74510baf6af37c8b8791e750256cc4ff3e401ebc4e91"] = "Lapis",
	["be8bf6a4b5234a1c5b7fbbada186d4a33a8193d24cf7b5f7579aadcde8371eaa"] = "Lapis",
	["bfcee3631eb21ef1ed33d7a1c153e06ea79e0f2bd837db3186b5baceeb8d7b95"] = "Lapis",
	["bfe6113e9ea27265fe691264c337caaf3486a8eb1b23dc9f186baa5f128f8be9"] = "Lapis",
	["c047fbad82783de9c781e5069e20e0f56f4b0d38424cb7cdb40ee4a1935c35c0"] = "Lapis",
	["c50c98419b407baab81d361396ec9d29bd3e8914e301bbe317808ce15c0395b4"] = "Lapis",
	["c6faa766c10327b6c8c18bf121b62003ffc93614298ce2a87ed2beade6f2a70b"] = "Lapis",
	["caa92469f7165f98c68f1f6bdb3d6d7561abf0d9fd031444460b9e337ed24f1e"] = "Lapis",
	["cad3eafd53f7c7e29a05e67e1df67e98eae86ec5ff98cc504b216c784545b089"] = "Lapis",
	["cd7b33a65ce3690ff26264d20ccf02cf06d1b92aaa9fc321bbcc2c423a2a7c8d"] = "Lapis",
	["cd9ec3eabda78710ec2ea80c2aa1eae65b9d3432eb04ddb46b8bd7fd437a33c3"] = "Lapis",
	["d11d6b55108ceafc00a65517188dcdaecd4b9fb2434231a7f6b9fc975a0e0845"] = "Lapis",
	["d1c4d044a406a81c4c79b4363ae4d077b74b215d902d782f1b82258bfe5d5577"] = "Lapis",
	["d1ce0486e0cc3695e9bb305c10e7148c738e41130c9401e65c246e7ecd49d6c9"] = "Lapis",
	["d407afe015a20d91d806159dbecaaa643bfed905247489f5355280d4ae7712fa"] = "Lapis",
	["d705b9013b5ad2cd34bfcc15bd57b4fe9cb9adf5fb265088eb76242ecdcb49cb"] = "Lapis",
	["d7f669a33e0bd2a96d9bcae3ca3ee8a9387a0b6393753697a69f731427a5a021"] = "Lapis",
	["d84e7349e2c58b17c7d9c287f4905816cf195ad9b6f335c5bce9e6199dd3f2cc"] = "Lapis",
	["d8785cd6dd966f08a25739be2068f1d5df9769828b02db8098338c3607909c5a"] = "Lapis",
	["d93ce3d34fda4174e01db4100214539675e64f9e3b6356f7f2e5181d548755a1"] = "Lapis",
	["d95f479a4564b2899c96ea628ba664652613bebe63b4a7cef00e9bda2130d4b5"] = "Lapis",
	["d965ef117c1031f62f96a8c43d5fecf9f43e9aa6bb9d6bc5e11f2942d627c22a"] = "Lapis",
	["d979fbc2869978213fc31f680407b7090484af4697f7fb8d1812f49a16bba4b4"] = "Lapis",
	["dab58a409a72acd5cb70ad41e762eeaa9c49a7695c8e4c82f5da82ece9406b8d"] = "Lapis",
	["dd81ce105a70d92fb538b05851a31ac353941bd1a514c4ddbfb38205f92b61d6"] = "Lapis",
	["de4591398c7786769a3d64949dd7f8c256990c03fc377d39b5c5e3b6cb59a219"] = "Lapis",
	["de65192feff53deca574677884549b40416533863ee2a8fdf94b8c516296b56f"] = "Lapis",
	["debd695dc04931f9c041583bce5da2b7f62a9cec665a2c756aeed1eca891b07b"] = "Lapis",
	["dfef771408308b5ad7d41c7f36c8f318c317d889fdc35b2012e884525a6ad8b1"] = "Lapis",
	["e0d3c58ac9b124c091adabcd0a2f00a530969ec8673678c0d03a17aff018f460"] = "Lapis",
	["e1c7240cd483c1e2bf2ef39ce68256ee3986d7a4aa584f6e62f82e65038fd6ba"] = "Lapis",
	["e4315cd1855742ed8a98d9167ef1edf37981af5a0c431440de5f1fcc1e20b537"] = "Lapis",
	["e468e2567e0239b53acb23108b1e29ea73597a06278374e3eb0dc1fb56889b6b"] = "Lapis",
	["e78cd1494b38d51b289c68769cd783b6b17edd796b00e5dbe3536c06c345692f"] = "Lapis",
	["e7a839a47cf2be0edb4c971bbb10f7d47297c2a9b7d08def20e23e6728157bb4"] = "Lapis",
	["e98cfb85491e735831d6ba5e1b2ba6ff99a2ed0a0a42813e2d2786ee33f874c6"] = "Lapis",
	["ec651f0cb9148bd309ff33645c01a7a0d210b3ba1a305718fcbc34f1822a7e7f"] = "Lapis",
	["ee4bd845ebe6c23a3424a5aeae572454dbf8e81d4e34ebe79baa72fe84a2b096"] = "Lapis",
	["f326af5ba299dc22ba026f030cd1e2151dc27dff856233a56061f08bd71cdb95"] = "Lapis",
	["f4b41e971b567cd9efe1df4b2c781fd55ac7e4e995c58ec2615e0977940be009"] = "Lapis",
	["f73c34bdd0f4d5668d2e5ded47fbe13b0bcf5d9e189daebed893f036e36a8dcd"] = "Lapis",
	["f823daf2611fa05c81fd641d48f39254c899b9687d6b415ed87a52f818940eb5"] = "Lapis",
	["ffba4c4f1108311a4e846b839532941f8fe40954fe46ddfaf981e69648e7adef"] = "Lapis",
	["011d64c22ac5a4b77d2cc8cd0a6e9dd0ff5c6391f2ea5a6ad610625efeab604d"] = "ProfileService",
	["0ead29c2d4283260fefca97da726c46f422fec42d734a228d4ca22c26e4d15a9"] = "ProfileService",
	["0eeb3e7c7f55c999a90292c50a8e47085defe9ae9b0c35184f2ada2c9aa70cb4"] = "ProfileService",
	["0f1e40e5e402b59ccb010add33d1d8d69ab45c759cd7b94f4dbc2e927c0fe8d8"] = "ProfileService",
	["18ae8cf67fc7c106cb61ecaff66bcb3ef15c16bac3539bd704d67131cd840da1"] = "ProfileService",
	["22795c9c90f7e24dc2abea4e70e2ad36989656ed171947f0284d2dfcc0d7c5e9"] = "ProfileService",
	["23377bb1226a6f8481f99653ff894340735367d9ca90b6fe54f0b7e8d5fef4e4"] = "ProfileService",
	["30f01ef97d493069e006c9d8f4d06c18ff28e718c586270c04ddb868154efbde"] = "ProfileService",
	["4498733e38257462b4619992d783b21441da43d372d78db76aa88f7f618a753d"] = "ProfileService",
	["48d30d92261cde0fd71061042ebe03a3021fb76e1e7524243ae3f64da61f4622"] = "ProfileService",
	["4f0817349986fda115131337beb18a3e764a30a9424c7888bc53cf0e00c9b2e6"] = "ProfileService",
	["539096ebed9731dd2c37df0145a9d2578294fc29642cf895211e98fa83da3949"] = "ProfileService",
	["5acc7613fde8d85b11f90480ee4226b6ba62b5df2a5050a11ffea56fa181ac75"] = "ProfileService",
	["60f1d088fb8efcf3a9474fd8d92e19ae76ff917f778babb4c185ffecf15582ab"] = "ProfileService",
	["651aadc9efd93c54bb06b8c00aa2ed03a3b116774cce01258d87a30c53ce50fa"] = "ProfileService",
	["6c0105f0ff93a5ee48f360a57199aadd24dfc8b7ebb0590b23e0cd09c0455adc"] = "ProfileService",
	["6d285abcbca44414d101e0ee2112833bbecbcfa380d7c1712c6fb0c92e60bcc9"] = "ProfileService",
	["74b058e5d3331994744680c3a909ac443299320ee66348691a313ea14dd14788"] = "ProfileService",
	["7b063d3f7c53d8b37eb67113b27e61a3794910d08dd1a68fee42307fca450ada"] = "ProfileService",
	["7ba4d1d067b8f17b668e06572b4249a4d848ec026b8e9735f32aedb4a1c2f6b6"] = "ProfileService",
	["812bf8036dd9be989385c417be435deb192d7b800d65f991b285cbea62c1b39f"] = "ProfileService",
	["830a61a45d1772fe0242d131f1166d09de1690e8a9cbc1a00d19d1968e8818b3"] = "ProfileService",
	["917050b5720f1b6b593e68133b107cbe2457b2cd46e4807a9055365e2350b1d3"] = "ProfileService",
	["9928f6d83227757991cd3f9f1a1159d1014a9b7184cc7648046723f4c5b2c4fc"] = "ProfileService",
	["9a9e92373938b3011c68c64af91b05427503659576ccc1d26d035925c386d9d5"] = "ProfileService",
	["a2377230fd8b3fa7d4c121e5d58241bd50f77299865ce3e5938cb94751d452c5"] = "ProfileService",
	["a70d390eed46e7f911c8ee38678ba865e17803cf868427d68f007898219d15c0"] = "ProfileService",
	["b78bb40d4e00c542bc5a719d3e26e60e68ac5340dc41ee571b395bf05c585ba2"] = "ProfileService",
	["bdee156d3ea984139fb0cafe0db72a3172768ca948e9a6465087f92fa460ec0a"] = "ProfileService",
	["c1f5cbb08876ac65270f02409db97a91e67a010a106f526035bd7ec56a340e07"] = "ProfileService",
	["c28d1a4d24b8b2f2eb2b744f3760a5856e1be1c683efd7ba65f7d18a71ec5b39"] = "ProfileService",
	["cf59f89c1a4239ccbe5c17a2a6acc3ed43bd9074a5f5e27c674d76e2e9f7d8bb"] = "ProfileService",
	["d6c8d502c110819a4a750a3b38636e2bcb63e45bfe2c4dc92537e428a4bb5a14"] = "ProfileService",
	["e06fa93fa01ef983a32f482b358ce8f7c0058ff70db5ecc7e09d4145dc871b18"] = "ProfileService",
	["e2d908ebd5fbb419c6006c5eb8a12dd22499f7de78f34f5a244b5390dc44f1e6"] = "ProfileService",
	["e75324190d6e22914974bfe246d59630086b6f5bbb7b3564cd01d409d4c3b6fb"] = "ProfileService",
	["f6e95b1a667d3289fc9df30352baa570facbf1b03cf69f2f6830b8d681d9fc4a"] = "ProfileService",
	["52bbc7cd60603763f7208351eb20c57f194e152e916c89878fa8fadd2d6805f2"] = "ProfileStore",
	["73ad05f9e3595f14e0402b926aedfb42e003167f12a4c471db6054f9b3880e72"] = "ProfileStore",
	["d0d5790fdc526dba91a8b9827d6bf93006585750a77a9cca7e56b8747eabb0b1"] = "ProfileStore",
	["fa6f49869d3d9fb4fb60ad16b4f5e91e8604b5d9c5e1c024787c2c5f9b8560ed"] = "ProfileStore",
	["fc153581d5870463fccae7306edf5862c5e2dfbbc3af988430cde543f1cf1097"] = "ProfileStore",
	["05b1ad1dcc3d67c81974ae02275751f9856ec1f18c0b75da20dc74143eb796ae"] = "Promise",
	["063759c50381e812531b79263217bc9bb68f863b47e223f005ac976ebc9dd871"] = "Promise",
	["07731c619cd22f73e04269fe68bc2f54784d24e2bf1103b8263b0358435d56bb"] = "Promise",
	["0c883872fbf309e3941af181fcc7c931a9cfcdf6338e68cc7b49488f0553cd9a"] = "Promise",
	["0d8fc97ee528a574efbd92a8481e16358b24b9e298fd7bedb81530cae2af8fd4"] = "Promise",
	["116387124f41ea360b337f192cf5f4962e5ca8d0b79856bbf16e6389289f45f4"] = "Promise",
	["138169c0e54179b65e01ab188d053eb5b131fc212200dca1af76d6a19d3c9558"] = "Promise",
	["151befaed7a1436ac822c9c4e2efeef67e969fc7e972a0f5d0a3175bc2bae5f3"] = "Promise",
	["182d28d8c26abc3b085f3a8c5afc711cb6327df07b0f0c1185dd962bc0d9af12"] = "Promise",
	["18cd657be5f876db502bfc81a4a3c94262f85a7511590de5d80185fc4e68d3e7"] = "Promise",
	["1b23c888918694449c8e3a2b166172937f193060be97af14b30b660209abb758"] = "Promise",
	["1b26b09fe76192a23082d3c98c3a42e42c23cd1366036b808b77b2fdf0408b3b"] = "Promise",
	["1bb451d0b4ed7e119d1dfd1a28c1ada4888d24404aa1ce4d4416250934a84a44"] = "Promise",
	["1dd51eaedbc3e8bdd4e209f89b66247956537687c1e405a4e77860dd2d61cbf7"] = "Promise",
	["23c0c17cf7657b7bf8d0d988be5f2e0073ee2b0c58be139768715ffcc012be9d"] = "Promise",
	["241dbbcddf2b15fe229423b59b5b5dd4d636b1dc8ddd19fc617efe893ff378a6"] = "Promise",
	["24986036b1c56e4e6e4532d898c033be123405cfd5f99c43f1364f1323b5bcc2"] = "Promise",
	["261692894dcc0b7f6fb0fd0e436644011cf6766d762b805b0a1752f13832c1e4"] = "Promise",
	["297837c851d4d61a66f3433ec74ceecf96e21e33893f2bff4cfe23006a1eb70c"] = "Promise",
	["2a19b3b1f95dc57705be04f9b7626211c62504feb9e4ab03073eea63161d9f46"] = "Promise",
	["2e9e44c51a7782166140e0bc89157461f2e75934a4ef3c38273b6cf520c45306"] = "Promise",
	["35f8fbc6b2de507fe854d6fe39870720ae5ef857cc8dfd93ea02b2e95290e751"] = "Promise",
	["36218b75a33ffaa9809083ad9be9e492f8aa40374a0f0ccf9b49e7423f00460c"] = "Promise",
	["36c3762cdb35dedb226e32bea27aa40743071916b241201a824eeeaadbd5b5b4"] = "Promise",
	["37f19159064e36a2b1f1eb13591dddba1bfffe1cb41f49a73121d6bbbaaabc5e"] = "Promise",
	["4089d2a7bac144d68406eaf5864dfcfea0d1a9a0f659f8e9b2c0d93b9e8b8392"] = "Promise",
	["41e8568a6796986ce692b18a11a2f3aef49a924c43ae040e47616e1110de6d1a"] = "Promise",
	["497c54bab94ce8b082f01bfb51267aa4dd3123b0960f2977a78e1a8b14eaa905"] = "Promise",
	["4c685cffb2f1df973eb9363efbfc2b60ddc0f6c319e81f59c9adf77ecfb60ecd"] = "Promise",
	["4d07494e6f50cd53e122003ce509347cf667b9d60bae9530995593debe063df5"] = "Promise",
	["4d11af74dcc0cf3ed791b6f292a0bdf0d27194ef4c154a9493ee87e8f6af0668"] = "Promise",
	["4fbf610a840c60c49d4b85434465e51b9fe9c88d200d7f885204908ce7c46147"] = "Promise",
	["5442876f862680375e02dd75edda8e606f7d298e8e4f75e8ff67e17183e8ea11"] = "Promise",
	["55b6b4a77aac25a5ed1fd7555290056989b74a2268d565f0a78268e1cda994a0"] = "Promise",
	["55d89fd7514e83d89e627944a32079987dee566c8c670c31d98749c49a2bbc52"] = "Promise",
	["56be5233d266c83ed34aff06640c07cd1f1dc2798c310e481d204967626fd144"] = "Promise",
	["56c5e177e65b604cf805d41264a14067b19a97c88dc7427755a877bbe8d72d3b"] = "Promise",
	["56d9921aad8c80ee106554bbd53f2dca5584b33c99984492bb1fbc3e70e24259"] = "Promise",
	["5730d41473eea5e957ba2154ceb16299293d5387e28d352fdaf8440d5ea00c71"] = "Promise",
	["58a96e17d1f69f5af986a1cf676008dd1d2a1d77fd6e8d5ef933ebd45aad9e46"] = "Promise",
	["58f3372c3aa2177953cc16424be9756b07c164aefd8811d37d81b4052bc49f58"] = "Promise",
	["5cf6deeb60a03371880acb370f8a736776b48412ea166f375ec1301d09344ba2"] = "Promise",
	["62044631caad991e65870823de38dad8cb662d88ac25c1b8c1192dbe02b2ba23"] = "Promise",
	["647edab410a1f400cfb029a3b699953b198fb9273f43ac5dff5a370afcc1ae08"] = "Promise",
	["670dcbb7ded4db5405ebd7dc84c4d836ad06b646a0ce3d8d24e3f30a16d5a877"] = "Promise",
	["689d5cd97ad374a3abcee27024db7d76ea6d09c31f364e57bb38d3aa5bab7b08"] = "Promise",
	["6962a86a18ab7f72994555647d22a6efdeb2a1327e79752b8fab40799fa82c99"] = "Promise",
	["73bdbcaf12dda45c78a381dddca603881955c057f4e08ea68715555c85d12d02"] = "Promise",
	["7a6444866db35abd474dae5354e22ab387f8dcd186fffed912d2d920e7b01171"] = "Promise",
	["7c61a08d6f20ddf9c1dec9f2479767b2e4adc48ac7e3582fa8dd15313a0d520e"] = "Promise",
	["7d6b68feda3ead87683a6f4832d1a7e8905930208aa9ef9fe029791923d04fa3"] = "Promise",
	["7e29765a1417fbfc081c3be74cfa9e980df0abba7fda2a3cf9a5366d49d9c562"] = "Promise",
	["8180f96f82b8072e75c7035662e698e05a13806ed32aa469393126bb75ca7402"] = "Promise",
	["826456e373f1ef75eb39fc49bcb4ba52ca03ad8563b94de7501659b69ae8d7b9"] = "Promise",
	["87f43e62494b857ca3f71b83bfe6c17a06032fb08b8c827d1a593077618a339d"] = "Promise",
	["8c9b531bc19ff93e0ff4c1c23a539e220a3592e1022925fc469c5e932ace641c"] = "Promise",
	["8d6df24c66ab1a68dbce27ca24b5d254066de9e5a93c3b4fdcada08eb00b725c"] = "Promise",
	["94a4adaea8834dde518efcf247583b8b1d7e2d2a8d36237b54ff2fe0180964ba"] = "Promise",
	["9508cfecdc8501b44df5c666af5e7de9f9cd213dea1ad0210edc74454bb2edc2"] = "Promise",
	["953cd0b35e960c510ee7db6dd496a8022a2945f7f5bc1e5d9472c0c7f9294c5b"] = "Promise",
	["9a175dbd37d1b71f3a14e0e89112de5b73322a567d6588c3123a06384db99799"] = "Promise",
	["9b18ddc8414a765ef2ef096a630d479deb21379645b9e6933ce10f2066f3056a"] = "Promise",
	["9b86b3e2e3129653334fbd3c42a01eda491cab028216a983afb092eec2dfe28c"] = "Promise",
	["9f634b2c97f0f897fac4208f57d48a43bf1fa53f5dbd5c5a442c22539d638693"] = "Promise",
	["a085278e4a1663411f55a2c075127d011e55cc8c837daea8d04234055172577b"] = "Promise",
	["a35e0a5cdbbe7974c794e03d2a8585b7096bfedd1451b46707b38301cbb6da3c"] = "Promise",
	["a710b50881373f6c7a51eff7a228b668061e3a1b3d6796c6e038a1253ff05e4d"] = "Promise",
	["a7cd50661647241001efc2c840e921f2adc36374ad060064ee869e49e7005749"] = "Promise",
	["a80a0cc4a87bd58b80ae1a4a81c18c84360e1091635afd09455b767bab8a4152"] = "Promise",
	["a8bd0021dd581da684da0996ef6da73bd30b6627da5611c1029ec7e9509efed9"] = "Promise",
	["aff7046d24546c1c63e168d1457dd58dfdce8a0e6e84ead2254ed535d0c325b5"] = "Promise",
	["b18d69aa87c9c1b2d899e4fd23d29abd751a0ae5b22303cbc7f383d204c48e61"] = "Promise",
	["b61e0943e56b9b73f50eef72f5fb629d5cb05b83c4aab91e880ec09d3e5823f4"] = "Promise",
	["b64cda8ac3e0108e59806b7758c51f2d6f73ae64c9f244cc158e019300e9198c"] = "Promise",
	["bfe1692ea1b23bea310bb0f357a1982cc01b6b0d9bbd568f1916867996323288"] = "Promise",
	["c3731b5b2207244221318cc9a890b998dd4b9a0ca80ac82aa1b89d15dc6ac14e"] = "Promise",
	["c74810543c4135240b00b1f229a77b214cb86328746bb146e357b654311d223a"] = "Promise",
	["c7d1e27363e0a09bb475224c79fc78ec0eb9e1de43b334000219e3a78131518d"] = "Promise",
	["cfe6c0eb12658c3f8c3eed68d86f32c4de052560f9d0058892bb5093a1f92aac"] = "Promise",
	["d0a6ab99186e399ed32633734a5e3677eb8abf0be07b3a77d32b8143e498efe0"] = "Promise",
	["d0eb9f9dff84c65ad759c7f17344deb701ebac77003ebe9c3c1e5fb5b19d1048"] = "Promise",
	["d1c739c15805c983073be09e695d6f95e87be1af5b54f9ead54c354406555678"] = "Promise",
	["d1d785f78400c8a741c6efd93ed9520adbd28fcccf808345bd7b7d8f7a90c999"] = "Promise",
	["d94c029dc55ec7df4b70080b79e531311bda254e3b5de8235db24814204ca2c5"] = "Promise",
	["dbf7b1e335b5d1a7f70786f5dad9a6641de0abd9accf1dab98358963c1afc6dc"] = "Promise",
	["de36cc75a51155b92cc980888e89af9c58fa145a1f7550867d1b69b391395fc0"] = "Promise",
	["e06c43526742fd11642132b813f7452106fefcfcc39d4dc29da08e70ce361cd4"] = "Promise",
	["e1f780f2615466fb05c75e5a0436435711aff48d8e5bba7688ac852b6582487f"] = "Promise",
	["e3e5d964fb363a86a757cab7f7cc03ada622536bc0f11bf657f2ec2ea79fd9d7"] = "Promise",
	["e5d7199e7bb06d4cac5f0e93fd8da614e05b439f3ab2d61b1eb4aeffe945cfdd"] = "Promise",
	["e9e7ac9ac3a6f7a6527afd42f295f60981e6e435b1afaab8659aa08b6f78bc5d"] = "Promise",
	["ee6dbf869fb259ab28231413ee81a951d9ba42b4b4ee04e497412b422701bd85"] = "Promise",
	["ee8be24f67ddf0e8cd237174d0487e655e3c92e61514767dda58265f886c8169"] = "Promise",
	["ef141626bdad7419a614781f15d06ade5f7c5f31e86f2ace223edd663aed04a9"] = "Promise",
	["f04a3768c10185a404ef28c3de2ac90af90a090dda069769fe04e71eb2531b99"] = "Promise",
	["f60eee93a0d6b9e190101e55118a128a4907f59820acf34c7449e4cebbfb8936"] = "Promise",
	["f78eb6f6c64abd0e6a8eb12c14c99507ed2c2f08c146e2c51a5fc616f934f5b8"] = "Promise",
	["f8b21f574ea6ba9c19d210c212acd958be94cdf21d860b8be00e9f283bb6fd5b"] = "Promise",
	["f922b989bba6ec4f1081bbee63d2346b54fa25aea87747dd11562472f407a1dc"] = "Promise",
	["f97f1b25766abf2a2244e01b5d124d05830bb381066772f0302bf6994e2e9bcc"] = "Promise",
	["fbd82c8c3874d9f40381375cc34245f806badb59ff91f641250f93e3c6509033"] = "Promise",
	["0c7766f421882f0ef8d6565334da19935aa95996ec9b8969813c73c834ef77c0"] = "t",
	["1316408667288e81f0b2d5c25762e866bcf3a7ad9fd6875fb3f85344733fa82a"] = "t",
	["1abef7efded5ad434c0ce338a64095b15dafc947430070c22aa2c0465a9d91b3"] = "t",
	["1cd39441e7d74a24764fd98d828817a415c827679f3b03d4a245fc7c5f7d4a2d"] = "t",
	["1fb465f090e65021706034fa77be31e2779e39c76c33e327c4c9e2bff9656345"] = "t",
	["21422ce740a4a3e0e2cfbd9e78fd6d72f503552596b943117cde8368c8c544b7"] = "t",
	["225ec4e926ef16356b808e9663afa2e195c69e4def2bce5a09513162289aee7e"] = "t",
	["235e5f5195c4d552f8f1d016b112de38ce360d08befbe4e5be19125a8f281c64"] = "t",
	["2c51d4bda4fd5b89c574135d7447681af94232c0a83be4d5a0a6b34a83840362"] = "t",
	["323501d7d5b946e86cbefa371187cc8551cb69834bdff16f83923e1352cc8020"] = "t",
	["3715f196aceaaf7277a11fe48ca8dd9302e317ae7149ff2ebe293e36cde1fc74"] = "t",
	["3bb9075d723d41c1b4b9991de73a4139ff7aea951e58d9ac630a062b75bd9075"] = "t",
	["3c8393c38a55eafa75b1ad10e792c9aa657daec646dee4fa2978285e0f510d83"] = "t",
	["4161cbc3c5e9686a0c33c9e4657c65d898cc6f493baa9a71c08c14193ba4c529"] = "t",
	["477e1b315931b6372316b9b9feac4c91fd8e241d676e82824185773d363b2271"] = "t",
	["65512fbbdbd4b1937012293d7fe2dae81791ac40e734034ebdb85e2a1a946713"] = "t",
	["698b354ecf33af32a5977a470e8966697b1319242b81d2c31c7146937d3d1663"] = "t",
	["735f256169116ff50a0636669b5a098904baa2c434fad616b72706a2047aba5a"] = "t",
	["75635a544ba5e3cd6a2f5a65ee047e226e59566c875858ff6cecdda2b9b73878"] = "t",
	["76a9e07d97819543ca3efb5cb5e32d8d6886587e64bac8e962c2a8ecfcc39749"] = "t",
	["776f932b75ca3d4f7161b32388221f656747e6944c2f34cef7314960823ddfc9"] = "t",
	["7894c072070409354f1b8cee710c376a668a1dbcaca22a4fc10b7964557e9459"] = "t",
	["829fe8b6c5786a6e7b131768b2938470cacdf372a387b8f19829474791c20aeb"] = "t",
	["8962b1688a88381b86aff4c3a9d5a83cd3044fb040e976ef1e653fbe76f17e3d"] = "t",
	["99abf92131afab46b20c67a2a6a777d85c4447f5157bfbff4dad6e8d945c41e4"] = "t",
	["9cc109ad663581c739147604d8647a4d059cbc33f4a49d43f22df3578363cf12"] = "t",
	["a5a0717a69c35ebaae4d708bb514262e450c7543940bac57ec2c9e87164f5c95"] = "t",
	["a6518db3d56d6cc8cd74a2f3acedcfa8bd64d818504d3eb1d70d2ad74bd49cb3"] = "t",
	["abafe758a25c1bc624fd9e090b6a5a180ca0d1eb6cb45fe2dcd8746fb5a15ac3"] = "t",
	["af212d6560b8e85b2f540dcaab96f6549eed7db9a9d574ce410fe96b28fba771"] = "t",
	["b6decaa435b9b1535bc654a5edc78dd10720d505f4b489e8ad430f088b3c9880"] = "t",
	["ba2adcca2148553dbcc4580f399a60ee0d0887bedc5c79fdaec9bdab99dea50c"] = "t",
	["ce5de21a842289a84ace5cbd18e01744c4e4dda69fdba05660d9136d2dfd0cbf"] = "t",
	["e1ca607aff2aabecf19b1624bfb9f18e8550c59893eac27d74e998fb8da89cb3"] = "t",
	["e426e325ad7a20ee3cb7a97ea7e16750a4b653d3412cd4948cab63d6c7df7960"] = "t",
	["f4bb42cb6bb8936f6b3fb570ea5e394df980707626249f49a3d6f00ae503ef89"] = "t",
	["f7e85566fbd205df73de05533b6c4a144353b2c3aef89b83d1d439680595a917"] = "t",
	["f9463fa4ace86eb1d5d36b6a06648cd2591664837b40e2055a2b4c6fe68827bd"] = "t",
	["fbe80d935151ab24f6f7d3525be7209045bfc54a196db5be51e324ce7654a8fc"] = "t",
}
-- END LIBRARY HASHES

-- Libraries we have fingerprints for. A lookalike of one of these that doesn't match gets an L1 warning.
local HASHED: { [string]: boolean } = {}
for _, lib in LIBRARY_HASHES do
	HASHED[lib] = true
end

local SHA_K = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

-- Standard SHA-256 (FIPS 180-4), returned as 64 hex characters.
function Rules.sha256(msg: string): string
	local M = 4294967296
	local rr, xor, band, bnot, rshift = bit32.rrotate, bit32.bxor, bit32.band, bit32.bnot, bit32.rshift
	local len = #msg
	local pad = (55 - len) % 64
	msg = msg .. "\128" .. string.rep("\0", pad) .. string.pack(">I8", len * 8)
	local H = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
	local w = table.create(64, 0)
	for chunk = 1, #msg, 64 do
		for i = 0, 15 do
			w[i + 1] = (string.unpack(">I4", msg, chunk + i * 4))
		end
		for i = 17, 64 do
			local x, y = w[i - 15], w[i - 2]
			local s0 = xor(rr(x, 7), rr(x, 18), rshift(x, 3))
			local s1 = xor(rr(y, 17), rr(y, 19), rshift(y, 10))
			w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % M
		end
		local a, b, c, d, e, f, g, h = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
		for i = 1, 64 do
			local t1 = (h + xor(rr(e, 6), rr(e, 11), rr(e, 25)) + xor(band(e, f), band(bnot(e), g)) + SHA_K[i] + w[i]) % M
			local t2 = (xor(rr(a, 2), rr(a, 13), rr(a, 22)) + xor(band(a, b), band(a, c), band(b, c))) % M
			h, g, f, e, d, c, b, a = g, f, e, (d + t1) % M, c, b, a, (t1 + t2) % M
		end
		H[1], H[2], H[3], H[4] = (H[1] + a) % M, (H[2] + b) % M, (H[3] + c) % M, (H[4] + d) % M
		H[5], H[6], H[7], H[8] = (H[5] + e) % M, (H[6] + f) % M, (H[7] + g) % M, (H[8] + h) % M
	end
	return string.format(string.rep("%08x", 8), table.unpack(H))
end

-- Same steps as normalize() in tools/library_hashes.py: drop a BOM, unify line endings, trim line ends.
local function normalizeSource(src: string): string
	if src:sub(1, 3) == "\239\187\191" then
		src = src:sub(4)
	end
	src = (src:gsub("\r\n", "\n"))
	src = (src:gsub("\r", "\n"))
	src = (src:gsub("[ \t]+\n", "\n"))
	src = (src:gsub("[ \t]+$", ""))
	src = (src:gsub("^\n+", ""))
	src = (src:gsub("\n+$", ""))
	return src
end

-- "verified" if the code matches a released version, "changed" if it doesn't and we know the
-- library's versions, "unknown" if we have no fingerprints for that library.
function Rules.verifyLibrary(lib: string, source: string): string
	if LIBRARY_HASHES[Rules.sha256(normalizeSource(source))] then
		return "verified"
	end
	return if HASHED[lib] then "changed" else "unknown"
end

-- Rules that still run on files that are skipped by name or comment, but not proven safe.
local SECURITY_RULES = { S1 = true, S2 = true, S3 = true, S4 = true, S5 = true }
local BACKDOOR_ONLY = { S4 = true }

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
	only: { [string]: boolean }?,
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
			-- `local n = tonumber(arg)` then `if not n` is a type check too: tonumber gives nil for anything else.
			local num = body:match("local%s+([%a_][%w_]*)%s*=%s*tonumber%s*%(%s*" .. ea .. "%s*%)")
			if num and body:find("%f[%w_]not%s+" .. esc(num) .. "%f[^%w_]") then
				checked = true
			end
			if writesRaw(body, arg) then
				table.insert(out, finding("S2", "high", c.s, line,
					"Remote handler puts a client-sent value (" .. arg .. ") straight into a .Value",
					"Exploiters can send any number. Only accept what the player wants (like an item id), look up the amount on the server, and check it."))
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

-- HttpService has a GetAsync too, and it has nothing to do with saving.
local function onHttpService(c: Ctx, pos: number): boolean
	local before = c.text:sub(math.max(1, pos - 80), pos - 1)
	if before:find("HttpService[\"']%s*%)%s*$") then
		return true
	end
	local name = before:match("([%a_][%w_]*)%s*$")
	return name ~= nil and (name == "HttpService" or c.text:find("local%s+" .. name .. "[^\n=]*=[^\n]*HttpService[\"']%s*%)") ~= nil)
end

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
			if call == "GetAsync" and onHttpService(c, pos :: any) then
				continue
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
		local f = finding("A1", "low", c.s, c.line(p), "Animation loaded on the Humanoid instead of the Animator",
			"Humanoid:LoadAnimation is deprecated and can replicate animations wrongly between client and server. Load it on the Animator inside the Humanoid: humanoid:WaitForChild(\"Animator\"):LoadAnimation(anim).")
		f.fixable = "animator"
		return { f }
	end
	return {}
end)

-- D4: player data saved under the player's name. Names can change, and then the save is lost.
local DATA_METHODS = { GetAsync = true, SetAsync = true, UpdateAsync = true, RemoveAsync = true, IncrementAsync = true }
local PLAYER_NAME = "[%w_]*[pP]la?y?e?r[%w_]*%.D?i?s?p?l?a?y?Name%f[^%w_]"
table.insert(perScript, function(c: Ctx): { Finding }
	if not c.code:find("GetDataStore") and not c.code:find("GetOrderedDataStore") then
		return {}
	end
	-- keys built into a variable first: local key = "save_" .. player.Name
	local nameKeys = {}
	for var, rest in c.code:gmatch("local%s+([%w_]+)%s*=%s*([^\n]*)") do
		if rest:find(PLAYER_NAME) and not rest:find("UserId") then
			nameKeys[var] = true
		end
	end
	for pos, method, args in c.code:gmatch("()[:%.]%s*(%a+Async)%s*(%b())") do
		if DATA_METHODS[method] then
			local first = args:sub(2, -2):match("^%s*([^,]*)") or ""
			local byName = (first:find(PLAYER_NAME) and not first:find("UserId")) or nameKeys[first:match("^%s*([%w_]+)%s*$") or ""]
			if byName then
				return { finding("D4", "medium", c.s, c.line(pos), "Player data is saved under the player's name",
					"Players can change their name, and then their old save is never found again. Use player.UserId in the key. If you already have saves, read the old name key once and copy it to the UserId key.") }
			end
		end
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
	{ id = "L1", group = "Exploits", name = "Changed copy of a trusted library",
		bad = "-- ProfileService.lua (says MAD STUDIO at the top)\n-- but one line was added deep inside,\n-- and it loads a stranger's module by its ID number",
		good = "-- a fresh, unedited copy from the official source\n-- (Shipshape checks it against every released version)" },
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
	{ id = "D4", group = "Saving", name = "Saves keyed by player name",
		bad = "store:SetAsync(player.Name, data)",
		good = "store:SetAsync(\"Player_\" .. player.UserId, data)" },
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
	local lookalikes = {}
	for _, s in scripts do
		local lib = detectLibrary(s.source)
		local map, whole = ignoreMap(s.source)
		local only = nil
		if lib then
			libs[lib] = true
			local status = Rules.verifyLibrary(lib, s.source)
			if status == "verified" then
				table.insert(skipped, { path = s.path, reason = "Trusted library: " .. lib })
				continue
			end
			-- Says it's a library but isn't a released version: the exploit checks still run.
			only = SECURITY_RULES
			if status == "changed" then
				table.insert(lookalikes, { s = s, lib = lib })
			end
		elseif whole then
			-- ignore-file can't hide a backdoor: a bad free model could carry that comment too.
			table.insert(skipped, { path = s.path, reason = "shipshape: ignore-file" })
			only = BACKDOOR_ONLY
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
			only = only,
		})
		ignoreMaps[s.path] = map
	end
	local function add(f: Finding)
		if disabled[f.rule] then
			return
		end
		local map = ignoreMaps[f.path]
		-- Backdoor warnings can't be silenced from inside the code (use Hide in the plugin instead).
		if map and f.rule ~= "S4" and isIgnored(map, f) then
			ignored += 1
		else
			table.insert(findings, f)
		end
	end
	local ownCode = {}
	for _, c in ctxs do
		for _, rule in perScript do
			for _, f in rule(c) do
				if not c.only or c.only[f.rule] then
					add(f)
				end
			end
		end
		if not c.only then
			table.insert(ownCode, c)
		end
	end
	for _, f in projectRules(ownCode) do
		add(f)
	end
	for _, l in lookalikes do
		add(finding("L1", "low", l.s, 1, "Looks like " .. l.lib .. ", but the code was changed",
			"This script says it's " .. l.lib .. " but doesn't match any released version. Backdoors often hide in fake copies of popular modules. "
				.. "If you didn't edit it yourself, replace it with a fresh copy from the official source. Shipshape still runs its exploit checks on it."))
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
		suggestions = Rules.suggest(ownCode, libs, #scripts),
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
	if fixable == "animator" then
		-- humanoid:LoadAnimation(a)  ->  humanoid:WaitForChild("Animator"):LoadAnimation(a)
		local code = views(source)
		local lines = string.split(source, "\n")
		local codeLines = string.split(code, "\n")
		local out = {}
		for ln, cl in codeLines do
			local lower = cl:lower()
			local cols = {}
			local from = 1
			while true do
				local a, b = lower:find("[humanoidtrcel]+[%w_]*%s*:%s*loadanimation%s*%(", from)
				if not a then
					break
				end
				local word = lower:sub(a, b)
				if word:find("^humanoid") or word:find("^animationcontroller") or lower:sub(1, a - 1):match("[%w_]*$") ~= "" then
					local colon = cl:find(":", a, true)
					local before = lower:sub(1, colon - 1):match("([%w_]+)%s*$") or ""
					if before:find("humanoid$") or before:find("animationcontroller$") then
						table.insert(cols, colon)
					end
				end
				from = b + 1
			end
			if #cols > 0 then
				local text = lines[ln]
				table.sort(cols, function(x, y) return x > y end)
				for _, col in cols do
					text = text:sub(1, col - 1) .. ":WaitForChild(\"Animator\")" .. text:sub(col)
				end
				table.insert(out, { line = ln, before = lines[ln], after = text })
			end
		end
		return out
	end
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

-- Shared helpers for add-ons that build on the same lexer (one source of truth for parsing).
Rules.internal = {
	views = views,
	lineStarts = lineStarts,
	lineAt = lineAt,
	esc = esc,
	detectLibrary = detectLibrary,
}

return Rules
