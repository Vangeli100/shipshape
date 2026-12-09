--!nonstrict
--[[
	Shipshape: pre-launch check for Roblox games (Studio plugin entry point).
	Layout inside the plugin:  Shipshape (Folder) > Main (Script, this file) + Rules (ModuleScript)

	Shipshape only reads your scripts. It changes one only when you press "Fix it" or "Ignore here"
	(both undoable with Ctrl+Z), and "Export report" adds a report script that is never saved.
]]
local Rules = require(script.Parent.Rules)

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local ScriptEditorService = game:GetService("ScriptEditorService")
local Selection = game:GetService("Selection")

local ICON = "" -- set to the uploaded icon's rbxassetid once published
local SCAN_ROOTS = { "Workspace", "ServerScriptService", "ServerStorage", "ReplicatedStorage", "ReplicatedFirst", "StarterPlayer", "StarterGui", "StarterPack", "Lighting", "SoundService" }

local BRAND = {
	high = Color3.fromRGB(232, 77, 39), -- international orange
	medium = Color3.fromRGB(230, 166, 0), -- signal yellow
	low = Color3.fromRGB(120, 138, 146), -- slate
	safe = Color3.fromRGB(26, 150, 118), -- sea green
}
local SEVERITY_LABEL = { high = "High", medium = "Medium", low = "Low" }

local FONT = Font.new("rbxasset://fonts/families/BuilderSans.json")
local FONT_BOLD = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
local FONT_BLACK = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.ExtraBold)
local FONT_CODE = Font.new("rbxasset://fonts/families/RobotoMono.json")

-- Theme -----------------------------------------------------------------------------------
local function themeColor(c: Enum.StudioStyleGuideColor, mod: Enum.StudioStyleGuideModifier?): Color3
	return settings().Studio.Theme:GetColor(c, mod or Enum.StudioStyleGuideModifier.Default)
end
local function palette()
	return {
		bg = themeColor(Enum.StudioStyleGuideColor.MainBackground),
		card = themeColor(Enum.StudioStyleGuideColor.InputFieldBackground),
		cardHover = themeColor(Enum.StudioStyleGuideColor.Item, Enum.StudioStyleGuideModifier.Hover),
		code = themeColor(Enum.StudioStyleGuideColor.ScriptBackground),
		codeText = themeColor(Enum.StudioStyleGuideColor.ScriptText),
		border = themeColor(Enum.StudioStyleGuideColor.Border),
		text = themeColor(Enum.StudioStyleGuideColor.MainText),
		dim = themeColor(Enum.StudioStyleGuideColor.DimmedText),
		button = themeColor(Enum.StudioStyleGuideColor.Button),
		buttonText = themeColor(Enum.StudioStyleGuideColor.ButtonText),
		accent = themeColor(Enum.StudioStyleGuideColor.DialogMainButton),
		accentText = themeColor(Enum.StudioStyleGuideColor.DialogMainButtonText),
	}
end
local P = palette()

-- Settings ----------------------------------------------------------------------------------
local function placeKey(): string
	return if game.PlaceId ~= 0 then tostring(game.PlaceId) else "local:" .. game.Name
end
local function setting(name: string, default: any): any
	local v = plugin:GetSetting(name)
	if v == nil then
		return default
	end
	return v
end
local hidden: { [string]: boolean } = setting("hidden", {})
local autoCheck: boolean = setting("autoCheck", true)
local groupByScript: boolean = setting("groupByScript", false)
local compact: boolean = setting("compact", false)
local function disabledRules(): { [string]: boolean }
	return setting("disabled:" .. placeKey(), {})
end
local function hideKey(f): string
	return f.rule .. "|" .. f.path
end

-- Plugin chrome --------------------------------------------------------------------------------
local toolbar = plugin:CreateToolbar("Shipshape")
local button = toolbar:CreateButton("Shipshape", "Check this game before you launch", ICON, "Check game")
button.ClickableWhenViewportHidden = true

local widget = plugin:CreateDockWidgetPluginGui("ShipshapeWidget",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 380, 600, 300, 320))
widget.Title = "Shipshape"
widget.Name = "Shipshape"

-- Bindable shortcuts: File > Advanced > Customize Shortcuts, search "Shipshape"
local checkAction = plugin:CreatePluginAction("ShipshapeCheckGame", "Shipshape: Check game", "Check every script in this place", ICON, true)
local checkSelectionAction = plugin:CreatePluginAction("ShipshapeCheckSelection", "Shipshape: Check selection", "Check only the selected scripts and folders", ICON, true)
local toggleAction = plugin:CreatePluginAction("ShipshapeToggle", "Shipshape: Show or hide", "Show or hide the Shipshape window", ICON, true)

-- Collecting scripts -------------------------------------------------------------------------------
local function kindOf(s: LuaSourceContainer): string
	if s:IsA("LocalScript") then
		return "client"
	elseif s:IsA("Script") then
		return if (s :: Script).RunContext == Enum.RunContext.Client then "client" else "server"
	end
	return "module"
end

local instancesByPath: { [string]: LuaSourceContainer } = {}

local function sourceOf(inst: LuaSourceContainer): string?
	-- Prefer the live editor text, so unsaved edits are checked too.
	local doc = ScriptEditorService:FindScriptDocument(inst)
	if doc then
		local ok, text = pcall(function()
			return doc:GetText()
		end)
		if ok then
			return text
		end
	end
	local ok, src = pcall(function()
		return (inst :: any).Source
	end)
	return if ok and type(src) == "string" then src else nil
end

local function collect(roots: { Instance }, onProgress: (number) -> ())
	table.clear(instancesByPath)
	local out = {}
	local seen = {}
	local function take(d: Instance)
		if seen[d] or not d:IsA("LuaSourceContainer") then
			return
		end
		seen[d] = true
		local src = sourceOf(d)
		if src then
			local path = d:GetFullName()
			instancesByPath[path] = d
			table.insert(out, { path = path, kind = kindOf(d), source = src })
			if #out % 60 == 0 then
				onProgress(#out)
				task.wait() -- keep Studio responsive in big games
			end
		end
	end
	for _, root in roots do
		take(root)
		for _, d in root:GetDescendants() do
			take(d)
		end
	end
	return out
end

local function gameRoots(): { Instance }
	local roots = {}
	for _, name in SCAN_ROOTS do
		local ok, root = pcall(function()
			return game:GetService(name)
		end)
		if ok and root then
			table.insert(roots, root)
		end
	end
	return roots
end

-- UI helpers ---------------------------------------------------------------------------------------
local themed: { () -> () } = {}

local function new(class: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(class)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	for _, c in children or {} do
		c.Parent = inst
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

local function corner(r: number)
	return new("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function label(props)
	props.BackgroundTransparency = 1
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextWrapped = if props.TextWrapped == nil then true else props.TextWrapped
	props.FontFace = props.FontFace or FONT
	return new("TextLabel", props)
end

local function autoLabel(order: number, text: string, font: Font, size: number, color: Color3, parent: Instance)
	return label({ LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, FontFace = font,
		TextSize = size, TextColor3 = color, Text = text, Parent = parent })
end

local function pillButton(text: string, primary: boolean, parent: Instance, height: number?)
	local b = new("TextButton", {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, height or 28),
		FontFace = FONT_BOLD,
		TextSize = if (height or 28) < 28 then 13 else 14,
		Text = text,
		AutoButtonColor = true,
		BackgroundColor3 = if primary then P.accent else P.button,
		TextColor3 = if primary then P.accentText else P.buttonText,
		Parent = parent,
	}, { corner(6), new("UIPadding", { PaddingLeft = UDim.new(0, 11), PaddingRight = UDim.new(0, 11) }) })
	return b
end

local function hlist(parent: Instance, props)
	props.BackgroundTransparency = 1
	props.Parent = parent
	return new("Frame", props, { new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Center }) })
end

-- Layout ----------------------------------------------------------------------------------------------
local root = new("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = widget })

local header = new("Frame", { Size = UDim2.new(1, 0, 0, 112), BackgroundTransparency = 1, Parent = root },
	{ new("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingTop = UDim.new(0, 12) }) })
local scoreLabel = label({ Size = UDim2.fromOffset(96, 58), FontFace = FONT_BLACK, TextSize = 54, Text = "–", Parent = header })
local verdict = label({ Position = UDim2.fromOffset(100, 4), Size = UDim2.new(1, -100, 0, 22), FontFace = FONT_BOLD, TextSize = 18,
	Text = "Ready when you are", TextTruncate = Enum.TextTruncate.AtEnd, TextWrapped = false, Parent = header })
local summary = label({ Position = UDim2.fromOffset(100, 28), Size = UDim2.new(1, -100, 0, 36), TextSize = 13,
	TextYAlignment = Enum.TextYAlignment.Top, Text = "Finds exploitable remotes, broken purchases and unsafe saves before players do.", Parent = header })

local actions = hlist(header, { Position = UDim2.fromOffset(0, 70), Size = UDim2.new(1, 0, 0, 30) })
local scanButton = pillButton("Check game", true, actions)
scanButton.LayoutOrder = 1
local moreButton = pillButton("More ▾", false, actions)
moreButton.LayoutOrder = 3
local rulesButton = pillButton("Rules", false, actions)
rulesButton.LayoutOrder = 2

local filterBar = hlist(root, { Position = UDim2.fromOffset(14, 114), Size = UDim2.new(1, -28, 0, 28) })
local search = new("TextBox", {
	Position = UDim2.fromOffset(14, 148), Size = UDim2.new(1, -28, 0, 28), FontFace = FONT, TextSize = 14, Text = "",
	PlaceholderText = "Search issues or scripts…", ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left, Parent = root,
}, { corner(6), new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }), new("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }) })

local function scroller(top: number)
	return new("ScrollingFrame", {
		Position = UDim2.fromOffset(0, top), Size = UDim2.new(1, 0, 1, -top - 32), BackgroundTransparency = 1, BorderSizePixel = 0,
		ScrollBarThickness = 6, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Parent = root,
	}, { new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	     new("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingBottom = UDim.new(0, 12) }) })
end
local list = scroller(184)
local rulesView = scroller(114)
rulesView.Visible = false

local footer = label({ Position = UDim2.new(0, 14, 1, -30), Size = UDim2.new(1, -28, 0, 26), TextSize = 12, TextWrapped = false,
	TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = root })
local showHiddenButton = new("TextButton", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 1, -30), Size = UDim2.fromOffset(0, 26),
	AutomaticSize = Enum.AutomaticSize.X, BackgroundTransparency = 1, FontFace = FONT_BOLD, TextSize = 12, Text = "", Parent = root })

-- State --------------------------------------------------------------------------------------------------
local report = nil
local scope = "game" -- or "selection"
local filter = "all"
local showHidden = false
local showRules = false
local busy = false
local lastChecked = 0
local previousKeys: { [string]: boolean }? = nil -- findings from the check before this one
local newKeys: { [string]: boolean } = {}
local delta: number? = nil
local expanded: { [string]: boolean } = {} -- "Why?" panels open
local collapsed: { [string]: boolean } = {} -- script groups folded
local filterChips: { [string]: TextButton } = {}

local VERDICTS = {
	{ min = 85, text = "Ready to launch", color = BRAND.safe },
	{ min = 60, text = "Fix these before launch", color = BRAND.medium },
	{ min = 0, text = "Not safe to launch yet", color = BRAND.high },
}

local render, run

for i, id in { "all", "high", "medium", "low" } do
	local c = new("TextButton", { LayoutOrder = i, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), FontFace = FONT_BOLD,
		TextSize = 12, AutoButtonColor = true, Text = "", Parent = filterBar },
		{ corner(12), new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }) })
	c.Activated:Connect(function()
		filter = id
		render()
	end)
	filterChips[id] = c
end

local function visible(f): boolean
	if hidden[hideKey(f)] and not showHidden then
		return false
	end
	if filter ~= "all" and f.severity ~= filter then
		return false
	end
	local q = search.Text:lower()
	if q ~= "" then
		local hay = (f.title .. " " .. f.path .. " " .. f.rule .. " " .. f.fix):lower()
		if not hay:find(q, 1, true) then
			return false
		end
	end
	return true
end

local function editScript(f, name: string, transform: (string) -> string?)
	local inst = instancesByPath[f.path]
	if not inst then
		return
	end
	local recording = ChangeHistoryService:TryBeginRecording("Shipshape: " .. name)
	local ok, err = pcall(function()
		ScriptEditorService:UpdateSourceAsync(inst, function(old)
			return transform(old) or old
		end)
	end)
	if recording then
		ChangeHistoryService:FinishRecording(recording, if ok then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel)
	end
	if not ok then
		warn("[Shipshape] Couldn't change " .. f.path .. ": " .. tostring(err))
	end
	run(scope)
end

local function openScript(f)
	local inst = instancesByPath[f.path]
	if inst then
		plugin:OpenScript(inst, f.line or 1)
		Selection:Set({ inst })
	end
end

local function codeBlock(order: number, title: string, code: string, color: Color3, parent: Instance)
	local box = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = P.code, Parent = parent }, {
		corner(6), new("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
		new("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	autoLabel(1, title, FONT_BOLD, 12, color, box)
	autoLabel(2, (code:gsub("\t", "    ")), FONT_CODE, 12, P.codeText, box)
end

local function card(order: number, f, parent: Instance)
	local key = Rules.findingKey(f)
	local isHidden = hidden[hideKey(f)] == true
	local b = new("TextButton", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Text = "",
		AutoButtonColor = false, BackgroundColor3 = P.card, Parent = parent }, { corner(8) })
	b.MouseEnter:Connect(function()
		b.BackgroundColor3 = P.cardHover
	end)
	b.MouseLeave:Connect(function()
		b.BackgroundColor3 = P.card
	end)
	b.Activated:Connect(function()
		openScript(f)
	end)
	new("Frame", { Size = UDim2.new(0, 4, 1, 0), BackgroundColor3 = BRAND[f.severity], BorderSizePixel = 0, Parent = b }, { corner(2) })
	local body = new("Frame", { Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -24, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, Parent = b },
		{ new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		  new("UIPadding", { PaddingTop = UDim.new(0, if compact then 7 else 10), PaddingBottom = UDim.new(0, if compact then 7 else 10) }) })

	local tags = SEVERITY_LABEL[f.severity] .. "  ·  " .. f.rule
	if newKeys[key] then
		tags ..= "  ·  New"
	end
	if isHidden then
		tags ..= "  ·  Hidden"
	end
	autoLabel(1, tags, FONT_BOLD, 12, BRAND[f.severity], body)
	autoLabel(2, f.title, FONT_BOLD, if compact then 14 else 15, P.text, body)
	local short = f.path:match("([^%.]+)$") or f.path
	if not (groupByScript and compact) then
		autoLabel(3, short .. (if f.line then "  line " .. f.line else ""), FONT_CODE, 12, P.dim, body)
	end
	if compact then
		return
	end
	autoLabel(4, f.fix, FONT, 13, P.dim, body)

	local info = Rules.RULE_BY_ID[f.rule]
	if expanded[key] and info then
		codeBlock(5, "Risky", info.bad, BRAND.high, body)
		codeBlock(6, "Safer", info.good, BRAND.safe, body)
	end

	local row = hlist(body, { LayoutOrder = 7, Size = UDim2.new(1, 0, 0, 26) })
	local function act(text: string, primary: boolean, fn: () -> ())
		local a = pillButton(text, primary, row, 24)
		a.Activated:Connect(fn)
	end
	act("Open", false, function()
		openScript(f)
	end)
	if f.fixable then
		act("Fix it", true, function()
			editScript(f, "fix " .. f.rule, function(old)
				return Rules.quickFix(old, f.fixable)
			end)
		end)
	end
	if info then
		act(if expanded[key] then "Hide example" else "Why?", false, function()
			expanded[key] = not expanded[key] or nil
			render()
		end)
	end
	if f.line then
		act("Ignore here", false, function()
			editScript(f, "ignore " .. f.rule, function(old)
				return Rules.insertIgnore(old, f.line, f.rule)
			end)
		end)
	end
	act(if isHidden then "Unhide" else "Hide", false, function()
		hidden[hideKey(f)] = if isHidden then nil else true
		plugin:SetSetting("hidden", hidden)
		render()
	end)
end

local function groupHeader(order: number, path: string, count: number, worst: string)
	local isCollapsed = collapsed[path] == true
	local h = new("TextButton", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, Text = "", Parent = list })
	label({ Size = UDim2.new(1, -40, 1, 0), FontFace = FONT_BOLD, TextSize = 14, TextColor3 = P.text, TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtStart, Text = (if isCollapsed then "▸  " else "▾  ") .. path, Parent = h })
	label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0, 40, 1, 0), FontFace = FONT_BOLD, TextSize = 13,
		TextColor3 = BRAND[worst], TextXAlignment = Enum.TextXAlignment.Right, Text = tostring(count), Parent = h })
	h.Activated:Connect(function()
		collapsed[path] = not isCollapsed or nil
		render()
	end)
	return isCollapsed
end

local function ago(): string
	local s = os.clock() - lastChecked
	if s < 5 then
		return "just now"
	elseif s < 60 then
		return math.floor(s) .. "s ago"
	end
	return math.floor(s / 60) .. "m ago"
end

local function renderRules()
	for _, c in rulesView:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local off = disabledRules()
	autoLabel(0, "Turn checks on or off for this place. Turned-off checks don't count towards the score.", FONT, 13, P.dim, rulesView)
	local group = nil
	for i, r in Rules.RULES do
		if r.group ~= group then
			group = r.group
			autoLabel(i * 2, group, FONT_BOLD, 15, P.text, rulesView)
		end
		local on = not off[r.id]
		local row = new("TextButton", { LayoutOrder = i * 2 + 1, Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = P.card, AutoButtonColor = true,
			Text = "", Parent = rulesView }, { corner(6) })
		label({ Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -80, 1, 0), FontFace = FONT, TextSize = 13, TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd, TextColor3 = if on then P.text else P.dim, Text = r.id .. "   " .. r.name, Parent = row })
		label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 0), Size = UDim2.new(0, 60, 1, 0), FontFace = FONT_BOLD,
			TextSize = 13, TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = if on then BRAND.safe else P.dim, Text = if on then "On" else "Off", Parent = row })
		row.Activated:Connect(function()
			local now = disabledRules()
			now[r.id] = if on then true else nil
			plugin:SetSetting("disabled:" .. placeKey(), now)
			renderRules()
			if report then
				run(scope)
			end
		end)
	end
end

function render()
	P = palette()
	root.BackgroundColor3 = P.bg
	search.BackgroundColor3, search.TextColor3, search.PlaceholderColor3 = P.card, P.text, P.dim;
	(search:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = P.border
	for _, b in { moreButton, rulesButton } do
		b.BackgroundColor3, b.TextColor3 = P.button, P.buttonText
	end
	scanButton.BackgroundColor3, scanButton.TextColor3 = P.accent, P.accentText
	rulesButton.Text = if showRules then "Back to issues" else "Rules"
	verdict.TextColor3, summary.TextColor3, footer.TextColor3 = P.text, P.dim, P.dim

	rulesView.Visible = showRules
	list.Visible, filterBar.Visible, search.Visible = not showRules, not showRules, not showRules
	if showRules then
		renderRules()
	end

	for _, c in list:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local counts = { all = 0, high = 0, medium = 0, low = 0 }
	local hiddenCount = 0
	local shownForScore = {}
	if report then
		for _, f in report.findings do
			if hidden[hideKey(f)] then
				hiddenCount += 1
				if not showHidden then
					continue
				end
			end
			counts.all += 1
			counts[f.severity] += 1
		end
		for _, f in report.findings do
			if not hidden[hideKey(f)] then
				table.insert(shownForScore, f)
			end
		end
	end
	for id, c in filterChips do
		local active = filter == id
		c.Text = (if id == "all" then "All" else SEVERITY_LABEL[id]) .. "  " .. counts[id]
		c.BackgroundColor3 = if active then (if id == "all" then P.accent else BRAND[id]) else P.button
		c.TextColor3 = if active then Color3.new(1, 1, 1) else P.buttonText
	end
	if not report then
		scoreLabel.TextColor3 = P.dim
		footer.Text = "Tip: bind “Shipshape: Check game” to a key in File › Advanced › Customize Shortcuts."
		showHiddenButton.Visible = false
		return
	end

	local score = Rules.score(shownForScore)
	scoreLabel.Text = tostring(score)
	for _, v in VERDICTS do
		if score >= v.min then
			scoreLabel.TextColor3 = v.color
			verdict.Text = v.text
			break
		end
	end
	local what = if scope == "selection" then ("%d selected script%s"):format(report.scanned, if report.scanned == 1 then "" else "s")
		else ("%d scripts"):format(report.scanned)
	local change = ""
	if delta and delta ~= 0 then
		change = if delta > 0 then ("  ▲ %d since last check"):format(delta) else ("  ▼ %d since last check"):format(-delta)
	end
	local fresh = 0
	for _ in newKeys do
		fresh += 1
	end
	summary.Text = ("Checked %s %s.%s%s"):format(what, ago(), change, if fresh > 0 then ("\n%d new issue%s"):format(fresh, if fresh == 1 then "" else "s") else "")

	-- issue list
	local order = 0
	local shown = 0
	if groupByScript then
		local byPath, paths = {}, {}
		for _, f in report.findings do
			if visible(f) then
				if not byPath[f.path] then
					byPath[f.path] = {}
					table.insert(paths, f.path)
				end
				table.insert(byPath[f.path], f)
			end
		end
		local rank = { high = 1, medium = 2, low = 3 }
		table.sort(paths, function(a, b)
			local sa, sb = rank[byPath[a][1].severity], rank[byPath[b][1].severity]
			if sa ~= sb then
				return sa < sb
			end
			return #byPath[a] > #byPath[b]
		end)
		for _, path in paths do
			order += 1
			local items = byPath[path]
			if not groupHeader(order, path:match("[^%.]+%.[^%.]+$") or path, #items, items[1].severity) then
				for _, f in items do
					order += 1
					shown += 1
					card(order, f, list)
				end
			else
				shown += #items
			end
		end
	else
		for _, f in report.findings do
			if visible(f) then
				order += 1
				shown += 1
				card(order, f, list)
			end
		end
	end
	if shown == 0 then
		local msg = if counts.all == 0 then "No issues found. Still playtest with friends before launch."
			else "Nothing matches this filter."
		autoLabel(1, msg, FONT, 13, P.dim, list)
	end

	local bits = {}
	for _, s in report.skipped do
		local reason = if s.reason:find("^Trusted library") then "trusted library" else s.reason
		table.insert(bits, (s.path:match("([^%.]+)$") or s.path) .. " (" .. reason .. ")")
	end
	local foot = if #bits > 0 then "Skipped: " .. table.concat(bits, ", ") else ""
	if report.ignored > 0 then
		foot ..= (if foot ~= "" then "  ·  " else "") .. report.ignored .. " ignored by comments"
	end
	local offCount = 0
	for _ in disabledRules() do
		offCount += 1
	end
	if offCount > 0 then
		foot ..= (if foot ~= "" then "  ·  " else "") .. offCount .. " check" .. (if offCount == 1 then "" else "s") .. " off"
	end
	footer.Text = foot
	footer.Size = UDim2.new(1, if hiddenCount > 0 then -150 else -28, 0, 26)
	showHiddenButton.Visible = hiddenCount > 0 and not showRules
	showHiddenButton.TextColor3 = P.accent
	showHiddenButton.Text = (if showHidden then "Hide " else "Show ") .. hiddenCount .. " hidden"
end

function run(newScope: string?)
	if busy then
		return
	end
	busy = true
	scope = newScope or "game"
	local roots = gameRoots()
	if scope == "selection" then
		roots = Selection:Get()
		if #roots == 0 then
			busy = false
			summary.Text = "Select some scripts or folders in the Explorer first."
			return
		end
	end
	scanButton.Text = "Checking…"
	local scripts = collect(roots, function(n)
		scanButton.Text = ("Checking… %d"):format(n)
	end)
	local result = Rules.scan(scripts, { disabled = disabledRules() })

	-- what's new since the last check of the same scope
	table.clear(newKeys)
	local keys = {}
	for _, f in result.findings do
		local k = Rules.findingKey(f)
		keys[k] = true
		if previousKeys and not previousKeys[k] then
			newKeys[k] = true
		end
	end
	if scope == "game" then
		previousKeys = keys
		local historyKey = "lastScore:" .. placeKey()
		local last = plugin:GetSetting(historyKey)
		delta = if type(last) == "number" then result.score - last else nil
		plugin:SetSetting(historyKey, result.score)
	else
		delta = nil
	end

	report = result
	lastChecked = os.clock()
	scanButton.Text = "Check again"
	busy = false
	render()
end

local function exportReport()
	if not report then
		run("game")
	end
	local lines = { ("Shipshape %s report for %s: score %s, %d scripts checked"):format(Rules.VERSION, game.Name, scoreLabel.Text, report.scanned), "" }
	for _, f in report.findings do
		if not hidden[hideKey(f)] then
			table.insert(lines, ("[%s %s] %s:%s  %s"):format(SEVERITY_LABEL[f.severity], f.rule, f.path, tostring(f.line or "-"), f.title))
			table.insert(lines, "    " .. f.fix)
		end
	end
	local body = table.concat(lines, "\n"):gsub("%]%]", "] ]")
	local recording = ChangeHistoryService:TryBeginRecording("Shipshape: export report")
	local old = game:GetService("ServerStorage"):FindFirstChild("ShipshapeReport")
	if old then
		old:Destroy()
	end
	local s = Instance.new("ModuleScript")
	s.Name = "ShipshapeReport"
	s.Archivable = false -- never saved with the place
	s.Source = "--[[\n" .. body .. "\n]]\nreturn nil\n"
	s.Parent = game:GetService("ServerStorage")
	if recording then
		ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
	end
	plugin:OpenScript(s)
end

-- "More" menu (rebuilt each time so the ticks are current) ------------------------------------------
local menu = plugin:CreatePluginMenu("ShipshapeMore", "Shipshape")
local function tick(on: boolean, text: string): string
	return (if on then "✓  " else "     ") .. text
end
local function showMenu()
	menu:Clear()
	local items = {
		{ id = "selection", text = "Check selected scripts only" },
		{ id = "group", text = tick(groupByScript, "Group by script") },
		{ id = "compact", text = tick(compact, "Compact view") },
		{ id = "auto", text = tick(autoCheck, "Auto-check while typing") },
		{ id = "export", text = "Export report" },
		{ id = "unhide", text = "Unhide everything" },
	}
	local byAction = {}
	for _, it in items do
		local a = menu:AddNewAction("Shipshape_" .. it.id, it.text)
		byAction[a] = it.id
	end
	local picked = menu:ShowAsync()
	local id = picked and byAction[picked]
	if id == "selection" then
		run("selection")
	elseif id == "group" then
		groupByScript = not groupByScript
		plugin:SetSetting("groupByScript", groupByScript)
		render()
	elseif id == "compact" then
		compact = not compact
		plugin:SetSetting("compact", compact)
		render()
	elseif id == "auto" then
		autoCheck = not autoCheck
		plugin:SetSetting("autoCheck", autoCheck)
	elseif id == "export" then
		exportReport()
	elseif id == "unhide" then
		table.clear(hidden)
		plugin:SetSetting("hidden", hidden)
		render()
	end
end

-- Wiring -------------------------------------------------------------------------------------------------
scanButton.Activated:Connect(function()
	run("game")
end)
moreButton.Activated:Connect(showMenu)
rulesButton.Activated:Connect(function()
	showRules = not showRules
	render()
end)
showHiddenButton.Activated:Connect(function()
	showHidden = not showHidden
	render()
end)
search:GetPropertyChangedSignal("Text"):Connect(function()
	if report then
		render()
	end
end)
settings().Studio.ThemeChanged:Connect(render)

checkAction.Triggered:Connect(function()
	widget.Enabled = true
	run("game")
end)
checkSelectionAction.Triggered:Connect(function()
	widget.Enabled = true
	run("selection")
end)
toggleAction.Triggered:Connect(function()
	widget.Enabled = not widget.Enabled
end)

-- Auto-check: re-run 1.5 s after you stop typing, while the window is open
local pending = 0
ScriptEditorService.TextDocumentDidChange:Connect(function()
	if not (autoCheck and widget.Enabled and report) then
		return
	end
	pending += 1
	local mine = pending
	task.delay(1.5, function()
		if mine == pending then
			run(scope)
		end
	end)
end)

button.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)
widget:GetPropertyChangedSignal("Enabled"):Connect(function()
	button:SetActive(widget.Enabled)
	if widget.Enabled and not report then
		run("game")
	end
end)

render()
if widget.Enabled then
	run("game")
end
