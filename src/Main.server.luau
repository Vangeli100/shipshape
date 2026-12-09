--!nonstrict
--[[
	Shipshape: pre-launch check for Roblox games (Studio plugin entry point).
	Layout inside the plugin:  Shipshape (Folder) > Main (Script, this file) + Rules (ModuleScript)

	Shipshape only reads your scripts. It changes one only when you press "Fix it"
	(undoable with Ctrl+Z), and "Export" adds a report script you can delete.
]]
local Rules = require(script.Parent.Rules)

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local ScriptEditorService = game:GetService("ScriptEditorService")
local Selection = game:GetService("Selection")

local ICON = "" -- set to the uploaded icon's rbxassetid once published
local SCAN_ROOTS = { "Workspace", "ServerScriptService", "ServerStorage", "ReplicatedStorage", "ReplicatedFirst", "StarterPlayer", "StarterGui", "StarterPack", "Lighting", "SoundService" }

-- Brand colours (work on both Studio themes)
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

-- Theme -----------------------------------------------------------------------
local function themeColor(c: Enum.StudioStyleGuideColor, mod: Enum.StudioStyleGuideModifier?): Color3
	return settings().Studio.Theme:GetColor(c, mod or Enum.StudioStyleGuideModifier.Default)
end
local function palette()
	return {
		bg = themeColor(Enum.StudioStyleGuideColor.MainBackground),
		card = themeColor(Enum.StudioStyleGuideColor.InputFieldBackground),
		cardHover = themeColor(Enum.StudioStyleGuideColor.Item, Enum.StudioStyleGuideModifier.Hover),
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

-- Settings (saved per user) -----------------------------------------------------
local hidden: { [string]: boolean } = plugin:GetSetting("hidden") or {}
local autoCheck: boolean = plugin:GetSetting("autoCheck") ~= false
local function hideKey(f): string
	return f.rule .. "|" .. f.path
end

-- Plugin chrome ------------------------------------------------------------------
local toolbar = plugin:CreateToolbar("Shipshape")
local button = toolbar:CreateButton("Shipshape", "Check this game before you launch", ICON, "Check game")
button.ClickableWhenViewportHidden = true

local widget = plugin:CreateDockWidgetPluginGui("ShipshapeWidget",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 380, 560, 300, 320))
widget.Title = "Shipshape"
widget.Name = "Shipshape"

-- Collecting scripts -------------------------------------------------------------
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

local function collect(onProgress: (number) -> ())
	table.clear(instancesByPath)
	local out = {}
	for _, name in SCAN_ROOTS do
		local ok, root = pcall(function()
			return game:GetService(name)
		end)
		if not ok or not root then
			continue
		end
		for _, d in root:GetDescendants() do
			if d:IsA("LuaSourceContainer") then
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
		end
	end
	return out
end

-- UI helpers ---------------------------------------------------------------------
local themed: { () -> () } = {} -- functions that repaint on theme change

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

local function pillButton(text: string, primary: boolean, parent: Instance)
	local b = new("TextButton", {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 28),
		FontFace = FONT_BOLD,
		TextSize = 14,
		Text = text,
		AutoButtonColor = true,
		Parent = parent,
	}, { corner(6), new("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }) })
	local function paint()
		b.BackgroundColor3 = if primary then P.accent else P.button
		b.TextColor3 = if primary then P.accentText else P.buttonText
	end
	paint()
	table.insert(themed, paint)
	return b
end

-- Layout -------------------------------------------------------------------------
local root = new("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = widget })
table.insert(themed, function()
	root.BackgroundColor3 = P.bg
end)

local header = new("Frame", { Size = UDim2.new(1, 0, 0, 118), BackgroundTransparency = 1, Parent = root },
	{ new("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingTop = UDim.new(0, 12) }) })

local scoreLabel = label({ Size = UDim2.fromOffset(96, 58), FontFace = FONT_BLACK, TextSize = 54, Text = "–", TextXAlignment = Enum.TextXAlignment.Left, Parent = header })
local verdict = label({ Position = UDim2.fromOffset(100, 4), Size = UDim2.new(1, -100, 0, 22), FontFace = FONT_BOLD, TextSize = 18, Text = "Ready when you are", Parent = header })
local summary = label({ Position = UDim2.fromOffset(100, 30), Size = UDim2.new(1, -100, 0, 34), TextSize = 13, TextYAlignment = Enum.TextYAlignment.Top,
	Text = "Finds exploitable remotes, broken purchases and unsafe saves before players do.", Parent = header })

local actions = new("Frame", { Position = UDim2.fromOffset(0, 70), Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, Parent = header },
	{ new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
local scanButton = pillButton("Check game", true, actions)
scanButton.LayoutOrder = 1
local autoButton = pillButton("", false, actions)
local exportButton = pillButton("Export", false, actions)
autoButton.LayoutOrder, exportButton.LayoutOrder = 2, 3

-- Filters + search
local filterBar = new("Frame", { Position = UDim2.fromOffset(0, 118), Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, Parent = root },
	{ new("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14) }),
	  new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Center }) })

local search = new("TextBox", {
	Position = UDim2.fromOffset(14, 154), Size = UDim2.new(1, -28, 0, 28), FontFace = FONT, TextSize = 14, Text = "",
	PlaceholderText = "Search issues or scripts…", ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left, Parent = root,
}, { corner(6), new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }), new("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }) })
table.insert(themed, function()
	search.BackgroundColor3 = P.card
	search.TextColor3 = P.text
	search.PlaceholderColor3 = P.dim;
	(search:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = P.border
end)

local list = new("ScrollingFrame", {
	Position = UDim2.fromOffset(0, 190), Size = UDim2.new(1, 0, 1, -224), BackgroundTransparency = 1, BorderSizePixel = 0,
	ScrollBarThickness = 6, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Parent = root,
}, { new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
     new("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingBottom = UDim.new(0, 12) }) })

local footer = label({ Position = UDim2.new(0, 14, 1, -30), Size = UDim2.new(1, -28, 0, 26), TextSize = 12, TextWrapped = false,
	TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = root })
local showHiddenButton = new("TextButton", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 1, -30), Size = UDim2.fromOffset(0, 26),
	AutomaticSize = Enum.AutomaticSize.X, BackgroundTransparency = 1, FontFace = FONT_BOLD, TextSize = 12, Text = "", Parent = root })

-- State ------------------------------------------------------------------------------
local report = nil
local filter = "all"
local showHidden = false
local busy = false
local lastChecked = 0
local filterChips: { [string]: TextButton } = {}

local VERDICTS = {
	{ min = 85, text = "Ready to launch", color = BRAND.safe },
	{ min = 60, text = "Fix these before launch", color = BRAND.medium },
	{ min = 0, text = "Not safe to launch yet", color = BRAND.high },
}

local render -- forward declaration
local run

local function chip(id: string, order: number)
	local c = new("TextButton", { LayoutOrder = order, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), FontFace = FONT_BOLD,
		TextSize = 12, AutoButtonColor = true, Text = "", Parent = filterBar },
		{ corner(12), new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }) })
	c.Activated:Connect(function()
		filter = id
		render()
	end)
	filterChips[id] = c
end
chip("all", 1)
chip("high", 2)
chip("medium", 3)
chip("low", 4)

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

local function applyFix(f)
	local inst = instancesByPath[f.path]
	if not inst or not f.fixable then
		return
	end
	local recording = ChangeHistoryService:TryBeginRecording("Shipshape: " .. f.fixable)
	local ok, err = pcall(function()
		ScriptEditorService:UpdateSourceAsync(inst, function(old)
			return Rules.quickFix(old, f.fixable) or old
		end)
	end)
	if recording then
		ChangeHistoryService:FinishRecording(recording, if ok then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel)
	end
	if not ok then
		warn("[Shipshape] Couldn't fix " .. f.path .. ": " .. tostring(err))
	end
	run()
end

local function card(i: number, f)
	local isHidden = hidden[hideKey(f)] == true
	local b = new("TextButton", { LayoutOrder = i, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Text = "",
		AutoButtonColor = false, BackgroundColor3 = P.card, Parent = list }, { corner(8) })
	b.MouseEnter:Connect(function()
		b.BackgroundColor3 = P.cardHover
	end)
	b.MouseLeave:Connect(function()
		b.BackgroundColor3 = P.card
	end)
	-- severity bar
	new("Frame", { Size = UDim2.new(0, 4, 1, 0), BackgroundColor3 = BRAND[f.severity], BorderSizePixel = 0, Parent = b }, { corner(2) })
	local body = new("Frame", { Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -24, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, Parent = b },
		{ new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		  new("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10) }) })
	local short = f.path:match("([^%.]+)$") or f.path
	label({ LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, FontFace = FONT_BOLD, TextSize = 12,
		TextColor3 = BRAND[f.severity], Text = SEVERITY_LABEL[f.severity] .. "  ·  " .. f.rule .. (if isHidden then "  ·  hidden" else ""), Parent = body })
	label({ LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, FontFace = FONT_BOLD, TextSize = 15,
		TextColor3 = P.text, Text = f.title, Parent = body })
	label({ LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, FontFace = FONT_CODE, TextSize = 12,
		TextColor3 = P.dim, Text = short .. (if f.line then "  line " .. f.line else ""), Parent = body })
	label({ LayoutOrder = 4, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextSize = 13,
		TextColor3 = P.dim, Text = f.fix, Parent = body })

	local row = new("Frame", { LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, Parent = body },
		{ new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	local open = pillButton("Open", false, row)
	open.Size = UDim2.fromOffset(0, 24)
	open.Activated:Connect(function()
		local inst = instancesByPath[f.path]
		if inst then
			plugin:OpenScript(inst, f.line or 1)
			Selection:Set({ inst })
		end
	end)
	if f.fixable then
		local fix = pillButton("Fix it", true, row)
		fix.Size = UDim2.fromOffset(0, 24)
		fix.Activated:Connect(function()
			applyFix(f)
		end)
	end
	local hide = pillButton(if isHidden then "Unhide" else "Hide in this script", false, row)
	hide.Size = UDim2.fromOffset(0, 24)
	hide.Activated:Connect(function()
		hidden[hideKey(f)] = if isHidden then nil else true
		plugin:SetSetting("hidden", hidden)
		render()
	end)

	b.Activated:Connect(function()
		local inst = instancesByPath[f.path]
		if inst then
			plugin:OpenScript(inst, f.line or 1)
		end
	end)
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

function render()
	P = palette()
	for _, f in themed do
		f()
	end
	autoButton.Text = if autoCheck then "Auto: on" else "Auto: off"
	for _, c in list:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local counts = { all = 0, high = 0, medium = 0, low = 0 }
	local hiddenCount = 0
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
	end
	for id, c in filterChips do
		local active = filter == id
		local name = if id == "all" then "All" else SEVERITY_LABEL[id]
		c.Text = name .. "  " .. counts[id]
		c.BackgroundColor3 = if active then (if id == "all" then P.accent else BRAND[id]) else P.button
		c.TextColor3 = if active then Color3.new(1, 1, 1) else P.buttonText
	end
	if not report then
		scoreLabel.TextColor3 = P.dim
		verdict.TextColor3, summary.TextColor3, footer.TextColor3 = P.text, P.dim, P.dim
		return
	end

	-- score: count only what's visible to the user (hidden issues don't lower it)
	local penalty, lowPenalty = 0, 0
	for _, f in report.findings do
		if not hidden[hideKey(f)] then
			if f.severity == "low" then
				lowPenalty = math.min(lowPenalty + 2, 10)
			else
				penalty += if f.severity == "high" then 15 else 6
			end
		end
	end
	local score = math.max(0, 100 - penalty - lowPenalty)
	scoreLabel.Text = tostring(score)
	for _, v in VERDICTS do
		if score >= v.min then
			scoreLabel.TextColor3 = v.color
			verdict.Text = v.text
			break
		end
	end
	verdict.TextColor3, summary.TextColor3, footer.TextColor3 = P.text, P.dim, P.dim
	summary.Text = if counts.all == 0
		then ("%d scripts checked %s. Still playtest with friends before launch."):format(report.scanned, ago())
		else ("%d scripts checked %s."):format(report.scanned, ago())

	local shown = 0
	for i, f in report.findings do
		if visible(f) then
			shown += 1
			card(i, f)
		end
	end
	if shown == 0 and counts.all > 0 then
		label({ Size = UDim2.new(1, 0, 0, 40), TextSize = 13, TextColor3 = P.dim, Text = "Nothing matches this filter.", Parent = list })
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
	footer.Text = foot
	footer.Size = UDim2.new(1, if hiddenCount > 0 then -150 else -28, 0, 26)
	showHiddenButton.Visible = hiddenCount > 0
	showHiddenButton.TextColor3 = P.accent
	showHiddenButton.Text = (if showHidden then "Hide " else "Show ") .. hiddenCount .. " hidden"
end

function run()
	if busy then
		return
	end
	busy = true
	scanButton.Text = "Checking…"
	local scripts = collect(function(n)
		scanButton.Text = ("Checking… %d"):format(n)
	end)
	report = Rules.scan(scripts)
	lastChecked = os.clock()
	scanButton.Text = "Check again"
	busy = false
	render()
end

local function exportReport()
	if not report then
		run()
	end
	local lines = { ("Shipshape %s report: score %s, %d scripts"):format(Rules.VERSION, scoreLabel.Text, report.scanned), "" }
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

-- Wiring -----------------------------------------------------------------------------
scanButton.Activated:Connect(run)
exportButton.Activated:Connect(exportReport)
autoButton.Activated:Connect(function()
	autoCheck = not autoCheck
	plugin:SetSetting("autoCheck", autoCheck)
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
			run()
		end
	end)
end)

button.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)
widget:GetPropertyChangedSignal("Enabled"):Connect(function()
	button:SetActive(widget.Enabled)
	if widget.Enabled and not report then
		run()
	end
end)

render()
if widget.Enabled then
	run()
end
