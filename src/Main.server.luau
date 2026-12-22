--!nonstrict
--[[
	Shipshape: pre-launch check for Roblox games (Studio plugin entry point).
	Layout inside the plugin:  Shipshape (Folder) > Main (Script, this file) + Rules (ModuleScript)

	Shipshape only reads your scripts. It changes one only when you press "Fix it" or "Ignore here"
	(both undoable with Ctrl+Z, or Cmd+Z on a Mac), and "Export report" adds a report script that is never saved.
	It never checks on its own: when scripts change after a check it shows a notice, and you decide.
]]
local Rules = require(script.Parent.Rules)
-- Shipshape Pro ships as its own plugin with extra modules next to Rules. The free plugin doesn't include them.
local ProModule = script.Parent:FindFirstChild("Pro")
local Pro = if ProModule then require(ProModule).setup(Rules, require(script.Parent.Taint), require(script.Parent.ProRules)) else nil
if Pro then
	for _, r in Pro.RULES do
		table.insert(Rules.RULES, r)
		Rules.RULE_BY_ID[r.id] = r
	end
end
local PRODUCT = if Pro then "Shipshape Pro" else "Shipshape"
local ProFix = if Pro and script.Parent:FindFirstChild("ProFix") then require(script.Parent.ProFix) else nil
local ProTeam = if Pro and script.Parent:FindFirstChild("ProTeam") then require(script.Parent.ProTeam) else nil

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local ScriptEditorService = game:GetService("ScriptEditorService")
local Selection = game:GetService("Selection")
local TweenService = game:GetService("TweenService")

-- Undo is Cmd+Z on a Mac and Ctrl+Z on Windows. Plugins can't read the OS, so this is "auto" until the
-- person presses Cmd (the Super key) in the widget, or picks Mac or Windows in Settings.
local keyboard: string = (function()
	local v = plugin:GetSetting("keyboard")
	return if v == "mac" or v == "windows" then v else "auto"
end)()
local function undoKey(): string
	return if keyboard == "mac" then "Cmd+Z" elseif keyboard == "windows" then "Ctrl+Z" else "Ctrl+Z (Cmd+Z on Mac)"
end
local ICON = "rbxassetid://133310152038260" -- brand/icon-64.png, uploaded 2026-12-08
if Pro then
	ICON = "rbxassetid://125393805932649" -- shipshape-pro/brand/icon-pro-64.png (gold plus badge), uploaded 2026-12-20
end
local SCAN_ROOTS = { "Workspace", "ServerScriptService", "ServerStorage", "ReplicatedStorage", "ReplicatedFirst", "StarterPlayer", "StarterGui", "StarterPack", "Lighting", "SoundService" }
local REPORT_NAME = "ShipshapeReport"

local BRAND = {
	high = Color3.fromRGB(232, 77, 39), -- international orange
	medium = Color3.fromRGB(230, 166, 0), -- signal yellow
	low = Color3.fromRGB(120, 138, 146), -- slate
	safe = Color3.fromRGB(26, 150, 118), -- sea green
	navy = Color3.fromRGB(15, 42, 61),
	red = Color3.fromRGB(184, 52, 42),
	white = Color3.fromRGB(243, 246, 247),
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
	local p = {
		bg = themeColor(Enum.StudioStyleGuideColor.MainBackground),
		card = themeColor(Enum.StudioStyleGuideColor.InputFieldBackground),
		cardHover = themeColor(Enum.StudioStyleGuideColor.Item, Enum.StudioStyleGuideModifier.Hover),
		code = themeColor(Enum.StudioStyleGuideColor.ScriptBackground),
		codeText = themeColor(Enum.StudioStyleGuideColor.ScriptText),
		border = themeColor(Enum.StudioStyleGuideColor.Border),
		text = themeColor(Enum.StudioStyleGuideColor.MainText),
		-- Studio's dimmed text is faint on cards; lift it a little toward the main text so long notes stay readable.
		dim = themeColor(Enum.StudioStyleGuideColor.DimmedText):Lerp(themeColor(Enum.StudioStyleGuideColor.MainText), 0.22),
		button = themeColor(Enum.StudioStyleGuideColor.Button),
		buttonText = themeColor(Enum.StudioStyleGuideColor.ButtonText),
		accent = themeColor(Enum.StudioStyleGuideColor.DialogMainButton),
		accentText = themeColor(Enum.StudioStyleGuideColor.DialogMainButtonText),
		track = themeColor(Enum.StudioStyleGuideColor.ScrollBarBackground),
	}
	-- Studio's light theme uses the same white for the background, cards and buttons, so buttons looked like plain text.
	local function apart(c: Color3, amount: number): Color3
		local d = math.abs(c.R - p.bg.R) + math.abs(c.G - p.bg.G) + math.abs(c.B - p.bg.B)
		return if d < 0.06 then p.bg:Lerp(p.text, amount) else c
	end
	p.card, p.cardHover, p.button, p.track = apart(p.card, 0.035), apart(p.cardHover, 0.06), apart(p.button, 0.1), apart(p.track, 0.1)
	return p
end
-- Shipshape Pro has its own look: a navy header and a gold accent instead of Studio's blue.
local PRO_GOLD = Color3.fromRGB(242, 196, 92)
if Pro then
	local basePalette = palette
	-- Pro is always navy and gold, in light and dark Studio, so it never looks like the free version.
	palette = function()
		local p = basePalette()
		local rgb = Color3.fromRGB
		p.bg, p.card, p.cardHover = rgb(10, 26, 40), rgb(19, 43, 62), rgb(27, 56, 79)
		p.code, p.codeText, p.border = rgb(7, 19, 30), rgb(222, 230, 237), rgb(36, 66, 90)
		p.text, p.dim = rgb(240, 244, 247), rgb(164, 184, 200)
		p.button, p.buttonText, p.track = rgb(29, 59, 83), rgb(240, 244, 247), rgb(29, 56, 78)
		p.accent, p.accentText = PRO_GOLD, BRAND.navy
		return p
	end
end
local P = palette()

-- Motion -----------------------------------------------------------------------------------
local QUICK = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SMOOTH = TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local motionOn = plugin:GetSetting("motion") ~= false -- Settings › Animations
local INSTANT = TweenInfo.new(0)
local function tween(obj: Instance, info: TweenInfo, props: { [string]: any })
	local t = TweenService:Create(obj, if motionOn then info else INSTANT, props)
	t:Play()
	return t
end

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
local autoCheck: boolean = setting("autoCheckWhileTyping", false) -- off unless you turn it on
local groupByScript: boolean = setting("groupByScript", false)
local compact: boolean = setting("compact", false)
local showSuggestions: boolean = setting("showSuggestions", true)
local showChecklist: boolean = setting("showChecklist", true)
local showHidden: boolean = setting("showHidden", false)
local previewFixes: boolean = setting("previewFixes", true)
local zoom: number = setting("zoom", 1) -- 1, 1.15 or 1.3
local checkOnOpen: boolean = setting("checkOnOpen", false)
local tab: string = setting("tab", "issues") -- "issues" | "tools" (Pro) | "checks" | "settings"
if tab == "tools" and not Pro then
	tab = "issues"
end
-- Shipshape Pro can keep these in the game, so the whole team has the same ones.
local function disabledRules(): { [string]: boolean }
	local team = if ProTeam then ProTeam.load() else nil
	return if team then team.disabled else setting("disabled:" .. placeKey(), {})
end
local function saveDisabled(rules: { [string]: boolean })
	local team = if ProTeam then ProTeam.load() else nil
	if team then
		team.disabled = rules
		ProTeam.save(team)
	else
		plugin:SetSetting("disabled:" .. placeKey(), rules)
	end
end
local function hideKey(f): string
	return f.rule .. "|" .. f.path
end

-- Plugin chrome --------------------------------------------------------------------------------
local toolbar = plugin:CreateToolbar(PRODUCT)
local button = toolbar:CreateButton(PRODUCT, "Open " .. PRODUCT .. " to check this game before you launch", ICON, PRODUCT)
button.ClickableWhenViewportHidden = true
local ProUI = if Pro and script.Parent:FindFirstChild("ProUI") then require(script.Parent.ProUI) else nil
if ProUI and game:GetService("RunService"):IsRunning() and game:GetService("RunService"):IsServer() then
	pcall(ProUI.serverSetup) -- lets the exploit tester see server errors during a playtest
end

local widget = plugin:CreateDockWidgetPluginGui("ShipshapeWidget",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 380, 600, 300, 340))
widget.Title = PRODUCT
widget.Name = "Shipshape"

-- Bindable shortcuts: File > Advanced > Customize Shortcuts, search "Shipshape"
local checkAction = plugin:CreatePluginAction("ShipshapeCheckGame", "Shipshape: Check game", "Check every script in this place", ICON, true)
local checkSelectionAction = plugin:CreatePluginAction("ShipshapeCheckSelection", "Shipshape: Check selection", "Check only the selected scripts and folders", ICON, true)
local nextAction = plugin:CreatePluginAction("ShipshapeNextIssue", "Shipshape: Open next issue",
	"Open the next issue in the list at its line. Bind it to a key in File > Advanced > Customize Shortcuts.", ICON, true)
local toggleAction = plugin:CreatePluginAction("ShipshapeToggle", "Shipshape: Show or hide", "Show or hide the Shipshape window", ICON, true)
local exportAction = plugin:CreatePluginAction("ShipshapeExport", "Shipshape: Export report", "Open a text report of the last check (never saved with the place)", ICON, true)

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
	-- The live editor text, so unsaved edits are checked too. (A document's GetText can be out of date
	-- when another tool, like Rojo, changed an open script.)
	local live, text = pcall(function()
		return ScriptEditorService:GetEditorSource(inst)
	end)
	if live and type(text) == "string" then
		return text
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
		if seen[d] or not d:IsA("LuaSourceContainer") or d.Name == REPORT_NAME then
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

local function inScanRoots(inst: Instance): boolean
	for _, root in gameRoots() do
		if inst:IsDescendantOf(root) then
			return true
		end
	end
	return false
end

-- UI helpers ---------------------------------------------------------------------------------------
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

-- Buttons fade their colour on hover and press instead of snapping.
local function hoverable(b: GuiButton, base: () -> Color3, hover: () -> Color3)
	b.AutoButtonColor = false
	b.MouseEnter:Connect(function()
		tween(b, QUICK, { BackgroundColor3 = hover() })
	end)
	b.MouseLeave:Connect(function()
		tween(b, QUICK, { BackgroundColor3 = base() })
	end)
	b.MouseButton1Down:Connect(function()
		tween(b, QUICK, { BackgroundColor3 = base():Lerp(Color3.new(0, 0, 0), 0.15) })
	end)
	b.MouseButton1Up:Connect(function()
		tween(b, QUICK, { BackgroundColor3 = hover() })
	end)
end

local function pillButton(text: string, primary: boolean, parent: Instance, height: number?)
	local b = new("TextButton", {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, height or 28),
		FontFace = FONT_BOLD,
		TextSize = if (height or 28) < 28 then 13 else 14,
		Text = text,
		BackgroundColor3 = if primary then P.accent else P.button,
		TextColor3 = if primary then P.accentText else P.buttonText,
		Parent = parent,
	}, { corner(6), new("UIPadding", { PaddingLeft = UDim.new(0, 11), PaddingRight = UDim.new(0, 11) }) })
	local function base()
		return if primary then P.accent else P.button
	end
	hoverable(b, base, function()
		return base():Lerp(Color3.new(1, 1, 1), 0.12)
	end)
	return b
end

local function hlist(parent: Instance, props)
	props.BackgroundTransparency = 1
	props.Parent = parent
	return new("Frame", props, { new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Center, Wraps = true }) })
end

-- The Shipshape mark (load line on the waterline), drawn with frames so it needs no uploaded image.
local function mark(size: number, parent: Instance, props: { [string]: any }?)
	local r = UDim.new(0, math.round(size * 0.22))
	local m = new("Frame", { Size = UDim2.fromOffset(size, size), BackgroundColor3 = BRAND.red, BorderSizePixel = 0, Parent = parent },
		{ new("UICorner", { CornerRadius = r }) })
	-- navy top half: rounded top corners, square where it meets the waterline
	new("Frame", { Size = UDim2.new(1, 0, 0.54, 0), BackgroundColor3 = BRAND.navy, BorderSizePixel = 0, Parent = m }, { new("UICorner", { CornerRadius = r }) })
	new("Frame", { Position = UDim2.fromScale(0, 0.3), Size = UDim2.new(1, 0, 0.24, 0), BackgroundColor3 = BRAND.navy, BorderSizePixel = 0, Parent = m })
	local ring = size * 0.435
	new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.54), Size = UDim2.fromOffset(ring, ring),
		BackgroundTransparency = 1, Parent = m }, { new("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		new("UIStroke", { Color = BRAND.white, Thickness = math.max(1, size * 0.065) }) })
	new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.54), Size = UDim2.new(0.72, 0, 0.065, 0),
		BackgroundColor3 = BRAND.white, BorderSizePixel = 0, Parent = m })
	for k, v in props or {} do
		(m :: any)[k] = v
	end
	return m
end

-- Layout ----------------------------------------------------------------------------------------------
local root = new("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, ClipsDescendants = true, Parent = widget })
-- Zoom: a UIScale on root, with root sized up so the scaled UI still fills the widget exactly.
local rootScale = new("UIScale", { Scale = zoom, Parent = root })
local function applyZoom()
	rootScale.Scale = zoom
	root.Size = UDim2.fromScale(1 / zoom, 1 / zoom)
end
applyZoom()

-- Pro: a navy band across the top with the name and a gold Pro badge, so it never looks like the free plugin.
local STRIP = if Pro then 28 else 0 -- name row above the score
local BAND = if Pro then 12 else 0 -- navy under the gauge
local header = new("Frame", { Size = UDim2.new(1, 0, 0, 78 + STRIP + BAND), BackgroundColor3 = BRAND.navy, BackgroundTransparency = if Pro then 0 else 1,
	BorderSizePixel = 0, Parent = root },
	{ new("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingTop = UDim.new(0, 14 + STRIP) }) })
if Pro then
	new("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 2), BackgroundColor3 = PRO_GOLD,
		BorderSizePixel = 0, ZIndex = 2, Parent = header })
end
local scoreTile = new("Frame", { Size = UDim2.fromOffset(64, 52), BackgroundColor3 = BRAND.safe, BackgroundTransparency = 1, Parent = header }, { corner(12) })
local scoreLabel = label({ Size = UDim2.fromScale(1, 1), FontFace = FONT_BLACK, TextSize = 34, Text = "", TextXAlignment = Enum.TextXAlignment.Center, Parent = scoreTile })
local verdict = label({ Position = UDim2.fromOffset(78, 3), Size = UDim2.new(1, -196, 0, 22), FontFace = FONT_BOLD, TextSize = 17,
	Text = "Not checked yet", TextTruncate = Enum.TextTruncate.AtEnd, TextWrapped = false, Parent = header })
local summary = label({ Position = UDim2.fromOffset(78, 26), Size = UDim2.new(1, -196, 0, 30), TextSize = 12,
	TextYAlignment = Enum.TextYAlignment.Top, Text = "", Parent = header })
local scanButton = pillButton("Check game", true, header, 32)
scanButton.AnchorPoint = Vector2.new(1, 0)
scanButton.Position = UDim2.new(1, 0, 0, 10)

if Pro then
	local strip = hlist(root, { Position = UDim2.fromOffset(14, 10), Size = UDim2.new(1, -28, 0, 20), ZIndex = 3 })
	mark(18, strip, { LayoutOrder = 1 })
	label({ LayoutOrder = 2, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 20), FontFace = FONT_BOLD, TextSize = 14,
		TextWrapped = false, TextColor3 = BRAND.white, Text = "Shipshape", Parent = strip })
	new("TextLabel", { LayoutOrder = 3, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), FontFace = FONT_BLACK, TextSize = 12,
		BackgroundColor3 = PRO_GOLD, TextColor3 = BRAND.navy, Text = "PRO", Parent = strip },
		{ corner(5), new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }) })
end

-- Score gauge: fills to the score; slides back and forth while a check runs.
local gauge = new("Frame", { Position = UDim2.new(0, 14, 0, 78), Size = UDim2.new(1, -28, 0, 4), BorderSizePixel = 0, ClipsDescendants = true, Parent = root },
	{ corner(2) })
local gaugeFill = new("Frame", { Size = UDim2.fromScale(0, 1), BorderSizePixel = 0, Parent = gauge }, { corner(2) })

-- Tabs: Issues / Checks / Settings, with an underline that slides to the open tab.
local TAB_Y = 88 -- moved down by layout() when the window is narrow
local tabBar = new("Frame", { Position = UDim2.fromOffset(14, TAB_Y), Size = UDim2.new(1, -28, 0, 32), BackgroundTransparency = 1, Parent = root },
	{ new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, if ProUI then 15 else 18), SortOrder = Enum.SortOrder.LayoutOrder }) })
local tabLine = new("Frame", { Position = UDim2.fromOffset(0, TAB_Y + 31), Size = UDim2.new(1, 0, 0, 1), BorderSizePixel = 0, Parent = root })
local tabMarker = new("Frame", { Position = UDim2.fromOffset(14, TAB_Y + 29), Size = UDim2.fromOffset(40, 3), BorderSizePixel = 0, ZIndex = 2, Parent = root }, { corner(2) })
local tabButtons: { [string]: TextButton } = {}
local TAB_IDS = if ProUI then { "issues", "tools", "checks", "settings" } else { "issues", "checks", "settings" }
for i, id in TAB_IDS do
	tabButtons[id] = new("TextButton", { LayoutOrder = i, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 30), BackgroundTransparency = 1,
		FontFace = FONT_BOLD, TextSize = 14, Text = "", Parent = tabBar })
end

local filterBar = hlist(root, { Position = UDim2.fromOffset(14, 130), Size = UDim2.new(1, -28, 0, 28), ClipsDescendants = true })
do
	local l = filterBar:FindFirstChildOfClass("UIListLayout")
	l.Wraps = false
	l.Padding = UDim.new(0, 5)
end
local search = new("TextBox", {
	Position = UDim2.fromOffset(14, 164), Size = UDim2.new(1, -28, 0, 28), FontFace = FONT, TextSize = 14, Text = "",
	PlaceholderText = "Search issues or scripts…", ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left, Parent = root,
}, { corner(6), new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 30) }), new("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }) })
local clearSearch = new("TextButton", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 24, 0.5, 0), Size = UDim2.fromOffset(22, 22),
	BackgroundTransparency = 1, FontFace = FONT_BOLD, TextSize = 16, Text = "×", Visible = false, Parent = search })

local LIST_TOP = 200
local PAGE_TOP = 130
local narrow = false -- Checks and Settings start right under the tabs
local FOOT = 32 -- room kept under the lists for the status line; shrinks to 6 when it's empty
local function scroller(top: number)
	return new("ScrollingFrame", {
		Position = UDim2.fromOffset(0, top), Size = UDim2.new(1, 0, 1, -top - FOOT), BackgroundTransparency = 1, BorderSizePixel = 0,
		ScrollBarThickness = 6, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Parent = root,
	}, { new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	     new("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingBottom = UDim.new(0, 12), PaddingTop = UDim.new(0, 2) }) })
end
local list = scroller(LIST_TOP)
local rulesView = scroller(PAGE_TOP)
rulesView.Visible = false
local settingsView = scroller(PAGE_TOP)
settingsView.Visible = false
local toolsView = new("Frame", { Position = UDim2.fromOffset(0, PAGE_TOP), Size = UDim2.new(1, 0, 1, -PAGE_TOP), BackgroundTransparency = 1,
	Visible = false, Parent = root })

-- "Scripts changed" notice: slides down over the top of the list.
local noticeClip = new("Frame", { Position = UDim2.fromOffset(0, LIST_TOP - 2), Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1,
	ClipsDescendants = true, ZIndex = 5, Visible = false, Parent = root })
local notice = new("TextButton", { Position = UDim2.new(0, 14, 0, -46), Size = UDim2.new(1, -28, 0, 38), Text = "", ZIndex = 5, Parent = noticeClip },
	{ corner(8), new("UIStroke", { Thickness = 1, Transparency = 0.4 }) })
local noticeDot = new("Frame", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 12, 0.5, 0), Size = UDim2.fromOffset(8, 8),
	BackgroundColor3 = BRAND.medium, ZIndex = 6, Parent = notice }, { new("UICorner", { CornerRadius = UDim.new(0.5, 0) }) })
local noticeText = label({ Position = UDim2.fromOffset(28, 0), Size = UDim2.new(1, -130, 1, 0), FontFace = FONT_BOLD, TextSize = 13, TextWrapped = false,
	TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = 6, Text = "", Parent = notice })
label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 0), Size = UDim2.new(0, 100, 1, 0), FontFace = FONT_BOLD, TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = BRAND.medium, ZIndex = 6, Text = "Check again", Parent = notice })

-- Narrow windows (under 360 px) put Check game on its own row so the verdict has room.
local function layout()
	narrow = root.AbsoluteSize.X > 0 and root.AbsoluteSize.X / zoom < 360
	local push = if narrow then 40 else 0
	header.Size = UDim2.new(1, 0, 0, 78 + push + STRIP + BAND)
	if narrow then
		scanButton.AnchorPoint = Vector2.new(0, 0)
		scanButton.AutomaticSize = Enum.AutomaticSize.None
		scanButton.Size = UDim2.new(1, 0, 0, 32)
		scanButton.Position = UDim2.fromOffset(0, 62)
	else
		scanButton.AnchorPoint = Vector2.new(1, 0)
		scanButton.AutomaticSize = Enum.AutomaticSize.X
		scanButton.Size = UDim2.fromOffset(0, 32)
		scanButton.Position = UDim2.new(1, 0, 0, 10)
	end
	gauge.Position = UDim2.new(0, 14, 0, 78 + push + STRIP)
	push += STRIP + BAND
	TAB_Y = 88 + push
	tabBar.Position = UDim2.fromOffset(14, TAB_Y)
	tabLine.Position = UDim2.fromOffset(0, TAB_Y + 31)
	filterBar.Position = UDim2.fromOffset(14, 130 + push)
	search.Position = UDim2.fromOffset(14, 164 + push)
	LIST_TOP = 200 + push
	PAGE_TOP = 130 + push
	for _, v in { rulesView, settingsView } do
		v.Position = UDim2.fromOffset(0, PAGE_TOP)
		v.Size = UDim2.new(1, 0, 1, -PAGE_TOP - FOOT)
	end
	toolsView.Position = UDim2.fromOffset(0, PAGE_TOP)
	toolsView.Size = UDim2.new(1, 0, 1, -PAGE_TOP)
	noticeClip.Position = UDim2.fromOffset(0, LIST_TOP - 2)
end

-- Toast: short confirmation after an action, slides up from the bottom.
local toast = new("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 1, 8), Size = UDim2.new(1, -28, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y, ZIndex = 10, Parent = root }, {
	corner(8), new("UIListLayout", { Padding = UDim.new(0, 7), SortOrder = Enum.SortOrder.LayoutOrder }),
	new("UIPadding", { PaddingTop = UDim.new(0, 9), PaddingBottom = UDim.new(0, 9), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }) })
local toastText = label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, FontFace = FONT_BOLD, TextSize = 13, ZIndex = 11,
	TextColor3 = BRAND.white, Text = "", Parent = toast })
-- Studio keeps script edits out of its normal undo list, so Ctrl+Z only works while that script is open in front.
-- This button puts the old code back either way.
local undoButton = new("TextButton", { LayoutOrder = 2, Size = UDim2.fromOffset(64, 26), FontFace = FONT_BOLD, TextSize = 13, ZIndex = 11,
	Text = "Undo", BackgroundColor3 = BRAND.white, TextColor3 = BRAND.navy, Visible = false, Parent = toast }, { corner(6) })

local footer = label({ Position = UDim2.new(0, 14, 1, -30), Size = UDim2.new(1, -28, 0, 26), TextSize = 12, TextWrapped = false,
	TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = root })
local showHiddenButton = new("TextButton", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 1, -30), Size = UDim2.fromOffset(0, 26),
	AutomaticSize = Enum.AutomaticSize.X, BackgroundTransparency = 1, FontFace = FONT_BOLD, TextSize = 12, Text = "", Parent = root })

-- State --------------------------------------------------------------------------------------------------
local report = nil
local scope = "game" -- or "selection"
local filter = "all"
local busy = false
local animateNext = false -- fade cards in on the next render (after a check)
local lastChecked = 0
local previousKeys: { [string]: boolean }? = nil
local newKeys: { [string]: boolean } = {}
local delta: number? = nil
local expanded: { [string]: boolean } = {}
local collapsed: { [string]: boolean } = {}
local filterChips: { [string]: TextButton } = {}
local changed: { [string]: string } = {} -- path -> "edited" | "added" | "removed" since the last check
local ignoreChangesUntil = 0
local shownScore = 0
local scoreValue = new("NumberValue", { Value = 0 })
local scoreTween: Tween? = nil
local shimmer: Tween? = nil

local VERDICTS = {
	{ min = 85, text = "No big risks found", color = BRAND.safe },
	{ min = 60, text = "Fix these before launch", color = BRAND.medium },
	{ min = 0, text = "Not safe to launch yet", color = BRAND.high },
}
local function verdictFor(score: number)
	for _, v in VERDICTS do
		if score >= v.min then
			return v
		end
	end
	return VERDICTS[#VERDICTS]
end

local render, run, rescore, popup
local proTools = nil -- the Pro Tools tab, once mounted

scoreValue.Changed:Connect(function(v)
	scoreLabel.Text = tostring(math.round(v))
end)

local function animateScore(to: number)
	if scoreTween then
		scoreTween:Cancel()
	end
	scoreValue.Value = shownScore
	shownScore = to
	scoreTween = tween(scoreValue, TweenInfo.new(0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Value = to })
	local v = verdictFor(to)
	tween(scoreLabel, SMOOTH, { TextColor3 = v.color })
	tween(scoreTile, SMOOTH, { BackgroundColor3 = v.color, BackgroundTransparency = 0.86 })
	gaugeFill.Position = UDim2.fromScale(0, 0)
	tween(gaugeFill, TweenInfo.new(0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Size = UDim2.fromScale(to / 100, 1), BackgroundColor3 = v.color })
end

local function startLoading()
	if shimmer then
		shimmer:Cancel()
	end
	gaugeFill.BackgroundColor3 = P.accent
	gaugeFill.Size = UDim2.fromScale(0.3, 1)
	gaugeFill.Position = UDim2.fromScale(-0.3, 0)
	shimmer = tween(gaugeFill, TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1), { Position = UDim2.fromScale(1, 0) })
	tween(scoreLabel, QUICK, { TextTransparency = 0.6 })
end

local function stopLoading()
	if shimmer then
		shimmer:Cancel()
		shimmer = nil
	end
	tween(scoreLabel, QUICK, { TextTransparency = 0 })
end

local toastSeq = 0
local function showToast(text: string, color: Color3?, canUndo: boolean?)
	toastSeq += 1
	local mine = toastSeq
	toastText.Text = text
	undoButton.Visible = canUndo == true
	toast.BackgroundColor3 = color or BRAND.navy
	toast.Position = UDim2.new(0.5, 0, 1, 8)
	task.defer(function()
		local h = toast.AbsoluteSize.Y / zoom
		tween(toast, SMOOTH, { Position = UDim2.new(0.5, 0, 1, -h - 36) })
		task.delay(if canUndo then 10 else 2.8, function()
			if mine == toastSeq then
				tween(toast, SMOOTH, { Position = UDim2.new(0.5, 0, 1, 8) })
			end
		end)
	end)
end

local function setNoticeVisible(on: boolean)
	if on then
		noticeClip.Visible = true
		tween(notice, SMOOTH, { Position = UDim2.new(0, 14, 0, 4) })
		tween(list, SMOOTH, { Position = UDim2.fromOffset(0, LIST_TOP + 44), Size = UDim2.new(1, 0, 1, -LIST_TOP - 44 - FOOT) })
	else
		tween(notice, SMOOTH, { Position = UDim2.new(0, 14, 0, -46) })
		tween(list, SMOOTH, { Position = UDim2.fromOffset(0, LIST_TOP), Size = UDim2.new(1, 0, 1, -LIST_TOP - FOOT) })
		task.delay(0.36, function()
			if next(changed) == nil then
				noticeClip.Visible = false
			end
		end)
	end
end

local noticePulse: Tween? = nil
local function refreshNotice()
	local n, first = 0, nil
	for path in changed do
		n += 1
		first = first or path
	end
	local how = if first then changed[first] else "edited"
	if n == 0 or not report or tab ~= "issues" then
		if noticePulse then
			noticePulse:Cancel()
			noticePulse = nil
		end
		setNoticeVisible(false)
		scanButton.Text = if report then "Check again" else "Check game"
		return
	end
	local name = first:match("([^%.]+)$") or first
	noticeText.Text = if n == 1 then ("New update: %s was %s"):format(name, how) else ("New update: %d scripts changed"):format(n)
	scanButton.Text = "Check again  •"
	if not noticeClip.Visible or notice.Position.Y.Offset < 0 then
		setNoticeVisible(true)
	end
	if not noticePulse then
		noticeDot.BackgroundTransparency = 0
		noticePulse = tween(noticeDot, TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { BackgroundTransparency = 0.7 })
	end
end

for i, id in { "all", "high", "medium", "low" } do
	local c = new("TextButton", { LayoutOrder = i, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), FontFace = FONT_BOLD,
		TextSize = 12, AutoButtonColor = true, Text = "", Parent = filterBar },
		{ corner(12), new("UIPadding", { PaddingLeft = UDim.new(0, 9), PaddingRight = UDim.new(0, 9) }) })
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

-- Plugin menus: action ids must be unique, so each opening gets fresh ids.
local popupMenu = plugin:CreatePluginMenu("ShipshapePopup", "Shipshape")
local popupCount = 0
function popup(items: { { text: string, fn: () -> () } })
	popupMenu:Clear()
	popupCount += 1
	local byAction = {}
	for i, it in items do
		local a = popupMenu:AddNewAction(("ShipshapeP%d_%d"):format(popupCount, i), it.text)
		byAction[a] = it.fn
	end
	local picked = popupMenu:ShowAsync()
	local fn = picked and byAction[picked]
	if fn then
		fn()
	end
end

local function shortName(path: string): string
	return path:match("([^%.]+)$") or path
end

-- What the last Fix it, Fix all or Ignore here changed: { { inst, old, new } }
local lastEdit = {}

local function undoLastEdit()
	local edits = lastEdit
	lastEdit = {}
	local undone, skipped = 0, 0
	ignoreChangesUntil = os.clock() + 1
	for _, e in edits do
		-- Leave a script alone if it was edited after the fix, or is gone.
		local restored = false
		if e.inst:IsDescendantOf(game) then
			pcall(function()
				ScriptEditorService:UpdateSourceAsync(e.inst, function(now)
					restored = now == e.new
					return if restored then e.old else now
				end)
			end)
		end
		if restored then
			undone += 1
		else
			skipped += 1
		end
	end
	ignoreChangesUntil = os.clock() + 1
	run(scope, true)
	if skipped > 0 then
		showToast(("Put back %d of %d. The rest changed after the fix, so I left them alone."):format(undone, undone + skipped), BRAND.medium)
	else
		showToast("Undone. Your old code is back.", BRAND.safe)
	end
end
undoButton.Activated:Connect(function()
	if undoButton.Visible and #lastEdit > 0 then
		undoLastEdit()
	end
end)

local function editScript(f, name: string, transform: (string) -> string?, done: string)
	local inst = instancesByPath[f.path]
	if not inst then
		showToast("Couldn't find " .. shortName(f.path) .. ". Check again first.", BRAND.high)
		return
	end
	local before = shownScore
	ignoreChangesUntil = os.clock() + 1
	local recording = ChangeHistoryService:TryBeginRecording("Shipshape: " .. name)
	local edit = nil
	local ok, err = pcall(function()
		ScriptEditorService:UpdateSourceAsync(inst, function(old)
			local src = transform(old) or old
			edit = { inst = inst, old = old, new = src }
			return src
		end)
	end)
	if recording then
		ChangeHistoryService:FinishRecording(recording, if ok then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel)
	end
	if not ok then
		warn("[Shipshape] Couldn't change " .. f.path .. ": " .. tostring(err))
		showToast("Couldn't change " .. shortName(f.path) .. ".", BRAND.high)
		return
	end
	ignoreChangesUntil = os.clock() + 1
	run(scope, true)
	local after = shownScore
	local change = if after ~= before then ("  Score %d → %d."):format(before, after) else ""
	lastEdit = if edit and edit.old ~= edit.new then { edit } else {}
	showToast(done .. "." .. change, BRAND.safe, #lastEdit > 0)
end

-- Applies every 1-click fix in one undo step.
local function applyFixes(fixes)
	local byPath, scripts = {}, 0
	for _, f in fixes do
		if not byPath[f.path] then
			byPath[f.path] = {}
			scripts += 1
		end
		byPath[f.path][f.fixable] = true
	end
	local before = shownScore
	ignoreChangesUntil = os.clock() + 1
	local recording = ChangeHistoryService:TryBeginRecording("Shipshape: fix all")
	local failed = 0
	local edits = {}
	for path, kinds in byPath do
		local inst = instancesByPath[path]
		local ok = inst and pcall(function()
			ScriptEditorService:UpdateSourceAsync(inst, function(old)
				local src = old
				for kind in kinds do
					src = Rules.quickFix(src, kind) or src
				end
				-- never change how many lines a script has: a fix only rewrites inside lines
				if #string.split(src, "\n") ~= #string.split(old, "\n") then
					return old
				end
				edits[path] = if src ~= old then { inst = inst, old = old, new = src } else nil
				return src
			end)
		end)
		if not ok then
			failed += 1
		end
	end
	if recording then
		ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
	end
	ignoreChangesUntil = os.clock() + 1
	run(scope, true)
	local after = shownScore
	local change = if after ~= before then ("  Score %d → %d."):format(before, after) else ""
	local text = ("Fixed %d issue%s in %d script%s.%s"):format(#fixes, if #fixes == 1 then "" else "s", scripts, if scripts == 1 then "" else "s", change)
	lastEdit = {}
	for _, e in edits do
		table.insert(lastEdit, e)
	end
	if failed > 0 then
		text ..= (" %d script%s couldn't be changed."):format(failed, if failed == 1 then "" else "s")
	end
	showToast(text, if failed > 0 then BRAND.medium else BRAND.safe, #lastEdit > 0)
end

local function clear(frame: Instance)
	for _, c in frame:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

-- Preview sheet: shows the exact lines a fix will change before anything is edited.
local sheet = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 1,
	Text = "", AutoButtonColor = false, ZIndex = 30, Visible = false, Parent = root })
local sheetCard = new("Frame", { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 20), Size = UDim2.new(1, -16, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y, ZIndex = 31, Parent = sheet }, {
	corner(12), new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	new("UIPadding", { PaddingTop = UDim.new(0, 14), PaddingBottom = UDim.new(0, 14), PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14) }) })
local function closeSheet()
	tween(sheet, QUICK, { BackgroundTransparency = 1 })
	tween(sheetCard, SMOOTH, { Position = UDim2.new(0.5, 0, 1, sheetCard.AbsoluteSize.Y / zoom + 20) })
	task.delay(if motionOn then 0.3 else 0, function()
		sheet.Visible = false
	end)
end
sheet.Activated:Connect(closeSheet)

-- Seeing the Cmd key once is enough to know this is a Mac.
root.InputBegan:Connect(function(input)
	if keyboard == "auto" and (input.KeyCode == Enum.KeyCode.LeftSuper or input.KeyCode == Enum.KeyCode.RightSuper) then
		keyboard = "mac"
		plugin:SetSetting("keyboard", "mac")
	end
end)

-- changes: { { path, line, before, after } }
local function openSheet(title: string, note: string, changes, applyText: string, onApply: () -> (), hasLimits: boolean?)
	clear(sheetCard)
	sheetCard.BackgroundColor3 = P.bg
	local function z(inst)
		for _, d in inst:GetDescendants() do
			if d:IsA("GuiObject") then
				d.ZIndex = 32
			end
		end
		if inst:IsA("GuiObject") then
			inst.ZIndex = 32
		end
	end
	z(autoLabel(1, title, FONT_BOLD, 16, P.text, sheetCard))
	z(autoLabel(2, note, FONT, 12, P.dim, sheetCard))
	local scroll
	if #changes <= 3 then
		scroll = new("Frame", { LayoutOrder = 3, Size = UDim2.new(1, 6, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
			Parent = sheetCard }, { new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	else
		scroll = new("ScrollingFrame", { LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 230), BackgroundTransparency = 1,
			BorderSizePixel = 0, ScrollBarThickness = 4, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Parent = sheetCard },
			{ new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	end
	for i, ch in changes do
		local box = new("Frame", { LayoutOrder = i, Size = UDim2.new(1, -6, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = P.code, Parent = scroll }, {
			corner(6), new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }),
			new("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }) })
		autoLabel(1, shortName(ch.path) .. "  ·  line " .. ch.line, FONT_BOLD, 11, P.dim, box)
		if ch.before then
			autoLabel(2, "−  " .. (ch.before:gsub("^%s+", "")), FONT_CODE, 12, BRAND.high, box)
		end
		autoLabel(3, "+  " .. (ch.after:gsub("^%s+", "")), FONT_CODE, 12, BRAND.safe, box)
	end
	z(scroll)
	z(autoLabel(4, "Nothing else in your scripts changes. You can press Undo right after." .. (if hasLimits then " Check the limits fit your game." else ""), FONT, 12, P.dim, sheetCard))
	local row = hlist(sheetCard, { LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 32) })
	local apply = pillButton(applyText, true, row, 30)
	apply.LayoutOrder = 1
	local cancel = pillButton("Cancel", false, row, 30)
	cancel.LayoutOrder = 2
	z(row)
	apply.Activated:Connect(function()
		closeSheet()
		onApply()
	end)
	cancel.Activated:Connect(closeSheet)
	sheet.Visible = true
	sheet.BackgroundTransparency = 1
	tween(sheet, QUICK, { BackgroundTransparency = 0.45 })
	sheetCard.Position = UDim2.new(0.5, 0, 1, 400)
	tween(sheetCard, SMOOTH, { Position = UDim2.new(0.5, 0, 1, -8) })
end

-- The exact changes the given fixes would make, read from the current (unsaved) editor text.
local function plannedChanges(fixes)
	local out, missing = {}, 0
	local seen = {}
	for _, f in fixes do
		local inst = instancesByPath[f.path]
		local src = inst and sourceOf(inst)
		local id = f.path .. "|" .. tostring(f.fixable)
		if not src then
			missing += 1
		elseif not seen[id] then
			seen[id] = true
			for _, ch in Rules.previewFix(src, f.fixable) do
				table.insert(out, { path = f.path, line = ch.line, before = ch.before, after = ch.after })
			end
		end
	end
	return out, missing
end

local function fixAll(fixes)
	local changes, missing = plannedChanges(fixes)
	if #changes == 0 then
		showToast(if missing > 0 then "Scripts changed since the check. Check again first." else "Nothing left that Shipshape can fix safely.", BRAND.medium)
		return
	end
	if not previewFixes then
		applyFixes(fixes)
		return
	end
	openSheet(("Fix %d issues?"):format(#fixes), ("These %d lines change:"):format(#changes), changes, "Fix all", function()
		applyFixes(fixes)
	end)
end

local function fixOne(f)
	local changes = plannedChanges({ f })
	if #changes == 0 then
		showToast("This changed since the check, or isn't safe to fix automatically. Check again.", BRAND.medium)
		return
	end
	local function go()
		editScript(f, "fix " .. f.rule, function(old)
			local new = Rules.quickFix(old, f.fixable)
			if new and #string.split(new, "\n") ~= #string.split(old, "\n") then
				return nil
			end
			return new
		end, "Fixed " .. f.rule .. " in " .. shortName(f.path))
	end
	if not previewFixes then
		go()
		return
	end
	openSheet("Fix " .. f.rule .. " in " .. shortName(f.path) .. "?", if #changes == 1 then "This line changes:" else ("These %d lines change:"):format(#changes),
		changes, "Fix it", go)
end

-- Shipshape Pro: fixes that add check lines or rewrite deprecated calls (see ProFix). Shown first, like Fix it.
local function proChanges(f)
	if not ProFix or f.fixable then
		return {}
	end
	local inst = instancesByPath[f.path]
	local src = inst and sourceOf(inst)
	return if src then ProFix.preview(src, f, Rules.internal) else {}
end

local function proFixOne(f)
	local changes = proChanges(f)
	if #changes == 0 then
		showToast("This changed since the check. Check again.", BRAND.medium)
		return
	end
	local shown = {}
	for i, ch in changes do
		table.insert(shown, { path = f.path, line = if ch.insert then ch.line + i else ch.line, before = ch.before, after = ch.after })
	end
	local adds = changes[1].insert
	openSheet("Fix " .. f.rule .. " in " .. shortName(f.path) .. "?",
		if adds then "Shipshape Pro adds these checks at the top of the handler:" else "These lines change:", shown, "Fix it", function()
			editScript(f, "Pro fix " .. f.rule, function(old)
				local now = ProFix.preview(old, f, Rules.internal)
				return if #now > 0 then ProFix.apply(old, now) else nil
			end, "Fixed " .. f.rule .. " in " .. shortName(f.path))
		end, adds)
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

local shownFindings = {} -- issues in the order the list shows them, for "Open next issue"
local nextIndex = 0

local function card(order: number, f, parent: Instance, appearDelay: number?)
	table.insert(shownFindings, f)
	local key = Rules.findingKey(f)
	local isHidden = hidden[hideKey(f)] == true
	local cg = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = P.card, Parent = parent }, { corner(8) })
	local hit = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", Parent = cg })
	hit.MouseEnter:Connect(function()
		tween(cg, QUICK, { BackgroundColor3 = P.cardHover })
	end)
	hit.MouseLeave:Connect(function()
		tween(cg, QUICK, { BackgroundColor3 = P.card })
	end)
	hit.Activated:Connect(function()
		openScript(f)
	end)
	new("Frame", { Size = UDim2.new(0, 4, 1, 0), BackgroundColor3 = BRAND[f.severity], BorderSizePixel = 0, Parent = cg }, { corner(2) })
	local body = new("Frame", { Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -24, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, Parent = cg },
		{ new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		  new("UIPadding", { PaddingTop = UDim.new(0, if compact then 7 else 10), PaddingBottom = UDim.new(0, if compact then 7 else 10) }) })

	local tagRow = hlist(body, { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 18) })
	label({ LayoutOrder = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), FontFace = FONT_BOLD, TextSize = 12,
		TextWrapped = false, TextColor3 = BRAND[f.severity], Text = SEVERITY_LABEL[f.severity] .. "  ·  " .. f.rule, Parent = tagRow })
	local function badge(order2: number, text: string, color: Color3)
		new("TextLabel", { LayoutOrder = order2, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 16), FontFace = FONT_BOLD, TextSize = 11,
			BackgroundColor3 = color, TextColor3 = if color == P.accent then P.accentText else BRAND.white, Text = text, Parent = tagRow },
			{ corner(4), new("UIPadding", { PaddingLeft = UDim.new(0, 5), PaddingRight = UDim.new(0, 5) }) })
	end
	if newKeys[key] then
		badge(2, "NEW", BRAND.safe)
	end
	local proFixes = if compact then {} else proChanges(f)
	if f.fixable or #proFixes > 0 then
		badge(3, "1-click fix", P.accent)
	end
	if isHidden then
		badge(4, "Hidden", BRAND.low)
	end

	autoLabel(2, f.title, FONT_BOLD, if compact then 14 else 15, P.text, body)
	if not (groupByScript and compact) then
		autoLabel(3, shortName(f.path) .. (if f.line then "  ·  line " .. f.line else ""), FONT_CODE, 12, P.dim, body)
	end
	if not compact then
		autoLabel(4, f.fix, FONT, 13, P.dim, body)
		local info = Rules.RULE_BY_ID[f.rule]
		-- Pro shows the safer code on every issue unless you close it.
		local open = if Pro then expanded[key] ~= false else expanded[key] == true
		if open and info then
			codeBlock(5, "Risky", f.bad or info.bad, BRAND.high, body)
			codeBlock(6, "Safer", f.good or info.good, BRAND.safe, body)
		end

		local row = hlist(body, { LayoutOrder = 7, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
		local function act(text: string, primary: boolean, fn: () -> ())
			local a = pillButton(text, primary, row, 26)
			a.Activated:Connect(fn)
			return a
		end
		local function ignoreHere()
			editScript(f, "ignore " .. f.rule, function(old)
				return Rules.insertIgnore(old, f.line, f.rule)
			end, "Added “-- shipshape: ignore " .. f.rule .. "” in " .. shortName(f.path))
		end
		local function toggleHide()
			hidden[hideKey(f)] = if isHidden then nil else true
			plugin:SetSetting("hidden", hidden)
			rescore()
			render()
			showToast(if isHidden then "Issue is back in the list." else "Hidden in " .. shortName(f.path) .. ". It no longer counts.", nil)
		end
		if f.fixable then
			act("Fix it", true, function()
				fixOne(f)
			end)
		elseif #proFixes > 0 then
			act("Fix it", true, function()
				proFixOne(f)
			end)
		else
			act("Open", true, function()
				openScript(f)
			end)
		end
		if info then
			act(if open then "Hide safer code" else "Show safer code", false, function()
				expanded[key] = not open
				render()
			end)
		end
		local more = act("•••", false, function() end)
		more.Activated:Connect(function()
			local items = {}
			if f.fixable or #proFixes > 0 then
				table.insert(items, { text = "Open " .. shortName(f.path), fn = function() openScript(f) end })
			end
			if f.line then
				table.insert(items, { text = "Ignore here (adds a comment)", fn = ignoreHere })
			end
			table.insert(items, { text = if isHidden then "Unhide" else "Hide in this script", fn = toggleHide })
			table.insert(items, { text = "Turn off " .. f.rule .. " for this place", fn = function()
				local cur = disabledRules()
				cur[f.rule] = true
				saveDisabled(cur)
				showToast(f.rule .. " is off for this place. Turn it back on in Checks.", nil)
				run(scope, true)
			end })
			popup(items)
		end)
	end

	-- Hidden issues are drawn faded; new results fade and grow in one after another.
	local fade = if isHidden then 0.5 else 0
	local parts = { cg }
	for _, d in cg:GetDescendants() do
		if d:IsA("GuiObject") then
			table.insert(parts, d)
		end
	end
	local function setFade(obj: GuiObject, amount: number, info: TweenInfo?)
		local props = {}
		if obj:IsA("TextLabel") or obj:IsA("TextButton") then
			props.TextTransparency = amount
		end
		local baseBg = obj:GetAttribute("bg")
		if baseBg == nil then
			baseBg = obj.BackgroundTransparency
			obj:SetAttribute("bg", baseBg)
		end
		if baseBg < 1 then
			props.BackgroundTransparency = baseBg + (1 - baseBg) * amount
		end
		if info then
			tween(obj, info, props)
		else
			for k, v in props do
				(obj :: any)[k] = v
			end
		end
	end
	if appearDelay then
		for _, obj in parts do
			setFade(obj, 1)
		end
		local scale = new("UIScale", { Scale = 0.96, Parent = cg })
		task.delay(appearDelay, function()
			for _, obj in parts do
				setFade(obj, fade, SMOOTH)
			end
			tween(scale, SMOOTH, { Scale = 1 }).Completed:Connect(function()
				scale:Destroy()
			end)
		end)
	elseif fade > 0 then
		for _, obj in parts do
			setFade(obj, fade)
		end
	end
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

-- The time of the last check, like "at 4:05 PM". A fixed time never goes stale the way "21s ago" did.
local checkedAt = ""
local function ago(): string
	return checkedAt
end

-- Before the first check: a calm start screen instead of checking on its own.
local function emptyState()
	local box = new("Frame", { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = list },
		{ new("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center }),
		  new("UIPadding", { PaddingTop = UDim.new(0, 18) }) })
	local m = mark(64, box, { LayoutOrder = 1 })
	local s = new("UIScale", { Scale = 0.85, Parent = m })
	tween(s, TweenInfo.new(0.6, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	local t = autoLabel(2, "Check your game before players do", FONT_BOLD, 17, P.text, box)
	t.TextXAlignment = Enum.TextXAlignment.Center
	local d = autoLabel(3, "Shipshape looks for exploitable remotes, broken purchases and unsafe saves. It only reads your scripts, and only when you press Check.",
		FONT, 13, P.dim, box)
	d.TextXAlignment = Enum.TextXAlignment.Center
	local go = pillButton("Check game", true, box, 34)
	go.LayoutOrder = 4
	go.Activated:Connect(function()
		run("game")
	end)
	local tip = autoLabel(5, "To check only some scripts, select them in the Explorer, then Settings › Check selected scripts.", FONT, 12, P.dim, box)
	tip.TextXAlignment = Enum.TextXAlignment.Center
end


-- A settings row: title, a line of explanation, and a switch (or a button) on the right.
local function settingRow(order: number, parent: Instance, title: string, desc: string?, on: boolean?, onChange: ((boolean) -> ())?, buttonText: string?)
	local row = new("TextButton", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = P.card, Text = "", AutoButtonColor = false, Parent = parent }, {
		corner(8), new("UIPadding", { PaddingTop = UDim.new(0, 9), PaddingBottom = UDim.new(0, 10), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }) })
	local text = new("Frame", { Size = UDim2.new(1, -86, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = row },
		{ new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }) })
	autoLabel(1, title, FONT_BOLD, 14, P.text, text)
	if desc then
		autoLabel(2, desc, FONT, 12, P.dim, text)
	end
	if buttonText then
		local b = pillButton(buttonText, false, row, 26)
		b.AnchorPoint = Vector2.new(1, 0.5)
		b.Position = UDim2.fromScale(1, 0.5)
		b.Activated:Connect(function()
			if onChange then
				onChange(true)
			end
		end)
		return row
	end
	hoverable(row, function()
		return P.card
	end, function()
		return P.cardHover
	end)
	local track = new("Frame", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(36, 20),
		BackgroundColor3 = if on then BRAND.safe else P.button, Parent = row }, { new("UICorner", { CornerRadius = UDim.new(0.5, 0) }) })
	local knob = new("Frame", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, if on then 18 else 2, 0.5, 0), Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = BRAND.white, Parent = track }, { new("UICorner", { CornerRadius = UDim.new(0.5, 0) }) })
	local state = on == true
	row.Activated:Connect(function()
		state = not state
		tween(knob, QUICK, { Position = UDim2.new(0, if state then 18 else 2, 0.5, 0) })
		tween(track, QUICK, { BackgroundColor3 = if state then BRAND.safe else P.button })
		if onChange then
			task.delay(if motionOn then 0.16 else 0, onChange, state)
		end
	end)
	return row
end

local function sectionTitle(order: number, parent: Instance, title: string, note: string?)
	local box = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = parent },
		{ new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }), new("UIPadding", { PaddingTop = UDim.new(0, if order > 1 then 12 else 2), PaddingBottom = UDim.new(0, 2) }) })
	autoLabel(1, title, FONT_BOLD, 15, P.text, box)
	if note then
		autoLabel(2, note, FONT, 12, P.dim, box)
	end
end

local function renderRules()
	clear(rulesView)
	local off = disabledRules()
	local offCount = 0
	for _ in off do
		offCount += 1
	end
	sectionTitle(1, rulesView, ("%d of %d checks on"):format(#Rules.RULES - offCount, #Rules.RULES),
		"For this place only. Turned-off checks don't count towards the score. Right-click a check to see risky and safer code.")
	local group = nil
	local order = 1
	for _, r in Rules.RULES do
		if r.group ~= group then
			group = r.group
			order += 1
			autoLabel(order, group, FONT_BOLD, 13, P.dim, rulesView)
		end
		order += 1
		local on = not off[r.id]
		local row = settingRow(order, rulesView, r.id .. "  " .. r.name, nil, on, function(now)
			local cur = disabledRules()
			cur[r.id] = if now then nil else true
			saveDisabled(cur)
			renderRules()
			if report then
				run(scope, true)
			end
		end)
		row.MouseButton2Click:Connect(function()
			expanded["rule:" .. r.id] = not expanded["rule:" .. r.id] or nil
			renderRules()
		end)
		if expanded["rule:" .. r.id] then
			order += 1
			local box = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = rulesView },
				{ new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
			codeBlock(1, "Risky", r.bad, BRAND.high, box)
			codeBlock(2, "Safer", r.good, BRAND.safe, box)
		end
	end
	if offCount > 0 then
		order += 1
		settingRow(order, rulesView, "Turn every check back on", nil, nil, function()
			saveDisabled({})
			renderRules()
			if report then
				run(scope, true)
			end
		end, "Turn on")
	end
end

local exportReport, setTab -- defined below
local function renderSettings()
	local function historyChart(nextOrder: () -> number)
		local hist = plugin:GetSetting("scores:" .. placeKey())
		if type(hist) ~= "table" or #hist < 1 then
			return
		end
		sectionTitle(nextOrder(), settingsView, "This place")
		local box = new("Frame", { LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 104), BackgroundColor3 = P.card, Parent = settingsView },
			{ corner(8) })
		local first, last = hist[1].s, hist[#hist].s
		local text = if #hist == 1 then ("Score %d after your first check."):format(last)
			else ("Score %d → %d over your last %d checks."):format(first, last, #hist)
		label({ Position = UDim2.fromOffset(12, 8), Size = UDim2.new(1, -24, 0, 18), Text = text, FontFace = FONT_BOLD, TextSize = 13,
			TextColor3 = P.text, Parent = box })
		local bars = new("Frame", { Position = UDim2.fromOffset(12, 32), Size = UDim2.new(1, -24, 0, 64), BackgroundTransparency = 1, Parent = box }, {
			new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Bottom,
				Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }) })
		for k, h in hist do
			local col = if h.s >= 80 then BRAND.safe elseif h.s >= 50 then BRAND.medium else BRAND.high
			local latest = k == #hist
			local column = new("Frame", { LayoutOrder = k, Size = UDim2.new(1 / 12, -4, 1, 0), BackgroundTransparency = 1, Parent = bars })
			-- bars use 16..66 px so even low scores read clearly; the number says the exact score
			local height = 4 + math.floor(h.s / 100 * 46 + 0.5)
			new("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, height),
				BackgroundColor3 = col, BackgroundTransparency = if latest then 0 else 0.45, Parent = column }, { corner(3) })
			label({ AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -height - 2), Size = UDim2.fromOffset(40, 14),
				Text = tostring(h.s), TextSize = 11, FontFace = if latest then FONT_BOLD else FONT, TextColor3 = if latest then P.text else P.dim,
				TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false, Parent = column })
		end
	end
	clear(settingsView)
	local order = 0
	local function o()
		order += 1
		return order
	end
	local function save(key: string, value: any)
		plugin:SetSetting(key, value)
	end
	historyChart(o)
	sectionTitle(o(), settingsView, "Checking")
	settingRow(o(), settingsView, "Check again while I type", "Off: you get a New update notice and choose when to check.", autoCheck, function(v)
		autoCheck = v
		save("autoCheckWhileTyping", v)
	end)
	settingRow(o(), settingsView, "Check when this place opens", "Runs one check a few seconds after Studio loads a place.", checkOnOpen, function(v)
		checkOnOpen = v
		save("checkOnOpen", v)
	end)
	settingRow(o(), settingsView, "Check selected scripts", "Checks only what's selected in the Explorer, once.", nil, function()
		setTab("issues")
		run("selection")
	end, "Check")

	settingRow(o(), settingsView, "Show changes before fixing", "Fix it and Fix all show the exact lines first. Recommended.", previewFixes, function(v)
		previewFixes = v
		save("previewFixes", v)
	end)

	settingRow(o(), settingsView, "Keyboard", ("Shortcuts show as %s. Shipshape switches to Mac by itself when you press Cmd."):format(undoKey()),
		false, function()
			keyboard = if keyboard == "mac" then "windows" elseif keyboard == "windows" then "auto" else "mac"
			save("keyboard", if keyboard == "auto" then nil else keyboard)
			renderSettings()
		end, if keyboard == "mac" then "Mac" elseif keyboard == "windows" then "Windows" else "Auto")

	settingRow(o(), settingsView, "Zoom", "Makes all of Shipshape bigger and easier to read.", nil, function()
		zoom = if zoom < 1.1 then 1.15 elseif zoom < 1.25 then 1.3 else 1
		save("zoom", if zoom == 1 then nil else zoom)
		applyZoom()
		render()
	end, ("%d%%"):format(math.floor(zoom * 100 + 0.5)))

	sectionTitle(o(), settingsView, "Results")
	settingRow(o(), settingsView, "Group issues by script", nil, groupByScript, function(v)
		groupByScript = v
		save("groupByScript", v)
	end)
	settingRow(o(), settingsView, "Compact cards", "Title and place only. Open a card to fix it.", compact, function(v)
		compact = v
		save("compact", v)
	end)
	settingRow(o(), settingsView, "Show suggestions", "Tips like ProfileStore, based on your code. They never change the score.", showSuggestions, function(v)
		showSuggestions = v
		save("showSuggestions", v)
	end)
	settingRow(o(), settingsView, "Show the “can't check” list", "Things to test yourself, like playing with more than one player.", showChecklist, function(v)
		showChecklist = v
		save("showChecklist", v)
	end)
	settingRow(o(), settingsView, "Show hidden issues", "Drawn faded. They still don't count.", showHidden, function(v)
		showHidden = v
		save("showHidden", v)
	end)
	settingRow(o(), settingsView, "Animations", "Fades, slides and the score count-up.", motionOn, function(v)
		motionOn = v
		save("motion", v)
	end)

	if ProTeam then
		local team = ProTeam.load()
		sectionTitle(o(), settingsView, "Team")
		local function setBaseline(on: boolean)
			if on and (not report or scope ~= "game") then
				showToast("Press Check game first, then turn this on.", BRAND.medium)
				renderSettings()
				return
			end
			local t = ProTeam.load() or { disabled = disabledRules() }
			t.baseline = if on then ProTeam.makeBaseline(report.everything, Rules.findingKey) else nil
			t.baselineDate = if on then os.date("%Y-%m-%d") else nil
			ProTeam.save(t)
			run("game", true)
			renderSettings()
		end
		local hasBaseline = team ~= nil and team.baseline ~= nil
		settingRow(o(), settingsView, "Only show new issues",
			if hasBaseline then ("Baseline from %s. Older issues are set aside and don't count in the score."):format(team.baselineDate or "earlier")
			else "Sets aside every issue there is now, so you only see what gets added after today.", hasBaseline, setBaseline)
		if hasBaseline then
			settingRow(o(), settingsView, "Update the baseline", "Sets aside today's issues too.", nil, function()
				setBaseline(true)
			end, "Update")
		end
		settingRow(o(), settingsView, "Share settings with my team",
			"Keeps turned-off checks and the baseline in ServerStorage, in ShipshapeTeam. Players never get it.", team ~= nil, function(v)
				if v then
					ProTeam.save({ disabled = disabledRules() })
				else
					local mine = disabledRules()
					ProTeam.remove()
					saveDisabled(mine)
					if report then
						run("game", true)
					end
				end
				renderSettings()
			end)
	end

	sectionTitle(o(), settingsView, "Tools")
	settingRow(o(), settingsView, "Export report", if ProTeam then "Opens a full report you can copy and send to a client or your team. It's never saved with your place."
		else "Opens a text report you can copy. It's never saved with your place.", nil, function()
		exportReport()
	end, "Export")
	local hiddenCount = 0
	for _ in hidden do
		hiddenCount += 1
	end
	if hiddenCount > 0 then
		settingRow(o(), settingsView, "Unhide every issue", ("%d hidden across all places."):format(hiddenCount), nil, function()
			table.clear(hidden)
			save("hidden", hidden)
			rescore()
			renderSettings()
			showToast("Every hidden issue is back.", nil)
		end, "Unhide")
	end
	settingRow(o(), settingsView, "Forget this place's last score", "The ▲▼ change after your next check starts fresh.", nil, function()
		save("lastScore:" .. placeKey(), nil)
		save("scores:" .. placeKey(), nil)
		showToast("Score history cleared for this place.", nil)
	end, "Forget")
	settingRow(o(), settingsView, "Reset settings", "Switches go back to how they started. Hidden issues stay hidden.", nil, function()
		for _, key in { "autoCheckWhileTyping", "groupByScript", "compact", "showSuggestions", "showChecklist", "showHidden", "motion", "previewFixes", "keyboard", "zoom", "checkOnOpen" } do
			save(key, nil)
		end
		autoCheck, groupByScript, compact, showSuggestions, showChecklist, showHidden, motionOn, previewFixes = false, false, false, true, true, false, true, true
		keyboard = "auto"
		zoom, checkOnOpen = 1, false
		applyZoom()
		renderSettings()
		showToast("Settings reset.", nil)
	end, "Reset")

	sectionTitle(o(), settingsView, "About")
	autoLabel(o(), (if Pro
		then "Shipshape Pro %s, by Vangeli100. Thanks for supporting it. It reads your scripts only when you check, makes no web requests and never uploads your code."
		else "Shipshape %s, by Vangeli100. This free version is open source on GitHub (Vangeli100/shipshape). Shipshape Pro adds more checks: it follows client values across scripts, tests your remotes in a playtest, and maps every remote. It reads your scripts only when you check, makes no web requests and never uploads your code."):format(Rules.VERSION),
		FONT, 12, P.dim, settingsView)
	autoLabel(o(), "Shortcuts: File › Advanced › Customize Shortcuts, then search “Shipshape”.", FONT, 12, P.dim, settingsView)
end

function render()
	P = palette()
	layout()
	root.BackgroundColor3 = P.bg
	gauge.BackgroundColor3 = P.track
	search.BackgroundColor3, search.TextColor3, search.PlaceholderColor3 = P.card, P.text, P.dim;
	(search:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = P.border
	clearSearch.TextColor3 = P.dim
	clearSearch.Visible = search.Text ~= ""
	tabLine.BackgroundColor3 = P.border
	tabMarker.BackgroundColor3 = P.accent
	scanButton.BackgroundColor3, scanButton.TextColor3 = P.accent, P.accentText
	notice.BackgroundColor3 = P.card;
	(notice:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = BRAND.medium
	noticeText.TextColor3 = P.text
	verdict.TextColor3, summary.TextColor3, footer.TextColor3 = P.text, P.dim, P.dim
	if Pro then
		verdict.TextColor3, summary.TextColor3 = BRAND.white, Color3.fromRGB(176, 196, 208)
		gauge.BackgroundColor3 = Color3.fromRGB(38, 70, 92)
	end

	local onIssues = tab == "issues"
	rulesView.Visible = tab == "checks"
	settingsView.Visible = tab == "settings"
	toolsView.Visible = tab == "tools"
	if tab == "tools" and proTools then
		proTools.render()
	end
	footer.Visible = tab ~= "tools"
	list.Visible = onIssues
	filterBar.Visible = report ~= nil and onIssues
	search.Visible = report ~= nil and onIssues
	list.Position = UDim2.fromOffset(0, if report then LIST_TOP else PAGE_TOP)
	list.Size = UDim2.new(1, 0, 1, -(if report then LIST_TOP else PAGE_TOP) - FOOT)
	local visibleCount = 0
	if report then
		for _, f in report.findings do
			if not hidden[hideKey(f)] then
				visibleCount += 1
			end
		end
	end
	local offNow = 0
	for _ in disabledRules() do
		offNow += 1
	end
	tabButtons.issues.Text = if report then ("Issues  %d"):format(visibleCount) else "Issues"
	tabButtons.checks.Text = if offNow > 0 then ("Checks  %d/%d"):format(#Rules.RULES - offNow, #Rules.RULES) else "Checks"
	tabButtons.settings.Text = "Settings"
	if tabButtons.tools then
		tabButtons.tools.Text = "Tools"
	end
	for id, b in tabButtons do
		b.TextColor3 = if id == tab then P.text else P.dim
	end
	task.defer(function()
		local b = tabButtons[tab]
		tween(tabMarker, SMOOTH, { Position = UDim2.fromOffset((b.AbsolutePosition.X - root.AbsolutePosition.X) / zoom, TAB_Y + 29), Size = UDim2.fromOffset(b.AbsoluteSize.X / zoom, 3) })
	end)
	if tab == "checks" then
		renderRules()
	elseif tab == "settings" then
		renderSettings()
	end

	for _, c in list:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	table.clear(shownFindings)
	if not report then
		scoreLabel.Text = ""
		scoreTile.BackgroundTransparency = 1
		verdict.Position, summary.Position = UDim2.fromOffset(0, 3), UDim2.fromOffset(0, 26)
		verdict.Size, summary.Size = UDim2.new(1, if narrow then 0 else -118, 0, 22), UDim2.new(1, if narrow then 0 else -118, 0, 30)
		verdict.Text = "Not checked yet"
		summary.Text = "Press Check game to start."
		gaugeFill.Size = UDim2.fromScale(0, 1)
		footer.Text = "Shortcuts: File › Advanced › Customize Shortcuts › “Shipshape”."
		showHiddenButton.Visible = false
		if onIssues then
			emptyState()
		end
		return
	end

	local counts = { all = 0, high = 0, medium = 0, low = 0 }
	local hiddenCount = 0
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
	for id, c in filterChips do
		local active = filter == id
		c.Text = (if id == "all" then "All" elseif id == "medium" and narrow then "Med" else SEVERITY_LABEL[id]) .. " " .. counts[id]
		tween(c, QUICK, {
			BackgroundColor3 = if active then (if id == "all" then P.accent else BRAND[id]) else P.button,
			TextColor3 = if active then (if id == "all" then P.accentText else Color3.new(1, 1, 1)) else P.buttonText,
		})
	end

	verdict.Position, summary.Position = UDim2.fromOffset(78, 3), UDim2.fromOffset(78, 26)
	verdict.Size, summary.Size = UDim2.new(1, if narrow then -78 else -196, 0, 22), UDim2.new(1, if narrow then -78 else -196, 0, 30)
	local v = verdictFor(shownScore)
	-- With a baseline the score only covers new issues, so don't say the whole game is fine.
	verdict.Text = if (report.old or 0) > 0 and shownScore >= 85 then "No big new risks" else v.text
	local what = if scope == "selection" then ("%d selected script%s"):format(report.scanned, if report.scanned == 1 then "" else "s")
		else ("%d scripts"):format(report.scanned)
	local change = ""
	if delta and delta ~= 0 then
		change = if delta > 0 then ("  ▲ %d"):format(delta) else ("  ▼ %d"):format(-delta)
	end
	local fresh = 0
	for _ in newKeys do
		fresh += 1
	end
	summary.Text = ("Checked %s %s.%s%s"):format(what, ago(), change,
		if report.old then ("\nNew issues only. %d older in baseline."):format(report.old)
		elseif fresh > 0 then ("\n%d new since last check"):format(fresh) else "")

	local order, shown, animated = 0, 0, 0
	local fixes = {}
	for _, f in report.findings do
		if f.fixable and not hidden[hideKey(f)] and visible(f) then
			table.insert(fixes, f)
		end
	end
	if #fixes >= 2 then
		order += 1
		local bar = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = P.card, Parent = list }, {
			corner(8), new("UIStroke", { Color = BRAND.safe, Transparency = 0.5, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
			new("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 6) }) })
		label({ Size = UDim2.new(1, -90, 1, 0), FontFace = FONT_BOLD, TextSize = 13, TextColor3 = P.text, TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd, Text = ("%d issues can be fixed in one click"):format(#fixes), Parent = bar })
		local b = pillButton("Fix all", true, bar, 28)
		b.AnchorPoint = Vector2.new(1, 0.5)
		b.Position = UDim2.fromScale(1, 0.5)
		b.Activated:Connect(function()
			fixAll(fixes)
		end)
	end
	local function place(f)
		order += 1
		shown += 1
		local d = nil
		if animateNext and animated < 14 then
			d = animated * 0.04
			animated += 1
		end
		card(order, f, list, d)
	end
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
					place(f)
				end
			else
				shown += #items
			end
		end
	else
		for _, f in report.findings do
			if visible(f) then
				place(f)
			end
		end
	end
	animateNext = false
	if shown == 0 then
		if counts.all == 0 then
			local box = new("Frame", { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = list },
				{ new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }), new("UIPadding", { PaddingTop = UDim.new(0, 14) }) })
			autoLabel(1, "✓  No issues found", FONT_BOLD, 17, BRAND.safe, box).TextXAlignment = Enum.TextXAlignment.Center
			autoLabel(2, "That means none of Shipshape's " .. #Rules.RULES .. " checks matched. It doesn't mean the game has no bugs: see the list below.", FONT, 13, P.dim, box).TextXAlignment = Enum.TextXAlignment.Center
		else
			autoLabel(1, "Nothing matches this filter.", FONT, 13, P.dim, list)
		end
	end

	-- Suggestions and the honest "can't check" list: only on the unfiltered view.
	if filter == "all" and search.Text == "" and onIssues then
		local function section(title: string, note: string)
			order += 1
			local box = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = list },
				{ new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }), new("UIPadding", { PaddingTop = UDim.new(0, 14) }) })
			autoLabel(1, title, FONT_BOLD, 16, P.text, box)
			autoLabel(2, note, FONT, 12, P.dim, box)
		end
		if showSuggestions and #report.suggestions > 0 then
			section("Suggestions", "Based on what's in your scripts. They don't change the score.")
			for _, sg in report.suggestions do
				order += 1
				local c = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = P.card, Parent = list }, {
					corner(8), new("UIStroke", { Color = P.accent, Transparency = 0.6, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
					new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
					new("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
				})
				autoLabel(1, sg.kind, FONT_BOLD, 12, P.accent, c)
				autoLabel(2, sg.title, FONT_BOLD, 15, P.text, c)
				autoLabel(3, sg.why, FONT, 13, P.dim, c)
				if sg.how:find("\n") then
					codeBlock(4, "Example", sg.how, P.accent, c)
				else
					autoLabel(4, sg.how, FONT, 13, P.text, c)
				end
			end
		end
		if showChecklist then
		section("Shipshape can't check these", "It reads your code; it doesn't play your game. Do these yourself before launch.")
		order += 1
		local c = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = P.card, Parent = list }, {
			corner(8), new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
			new("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 12), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
		})
		for i, item in Rules.CANT_CHECK do
			local row = new("Frame", { LayoutOrder = i, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = c })
			new("Frame", { Position = UDim2.fromOffset(1, 4), Size = UDim2.fromOffset(10, 10), BackgroundTransparency = 1, Parent = row },
				{ new("UICorner", { CornerRadius = UDim.new(0.5, 0) }), new("UIStroke", { Color = P.dim, Thickness = 1.5 }) })
			local text = new("Frame", { Position = UDim2.fromOffset(20, 0), Size = UDim2.new(1, -20, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = row },
				{ new("UIListLayout", { Padding = UDim.new(0, 1), SortOrder = Enum.SortOrder.LayoutOrder }) })
			autoLabel(1, item.title, FONT_BOLD, 13, P.text, text)
			autoLabel(2, item.how, FONT, 12, P.dim, text)
		end
		end
		order += 1
		autoLabel(order, "How the score works: start at 100, minus 15 per high and 6 per medium issue, and up to 10 for low ones. Hidden issues and checks you turned off don't count.",
			FONT, 12, P.dim, list)
	end
	if onIssues then
		order += 1
		autoLabel(order, "Results may not always be accurate. Shipshape can miss problems, and it can flag code that's actually fine. Treat each issue as a hint and check it yourself.",
			FONT, 12, P.dim, list)
		if not Pro then
			order += 1
			local c = new("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = BRAND.navy, Parent = list }, {
				corner(8), new("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }),
				new("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 12), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
			})
			local top = hlist(c, { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 20) })
			label({ LayoutOrder = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 20), FontFace = FONT_BOLD, TextSize = 14,
				TextWrapped = false, TextColor3 = BRAND.white, Text = "Shipshape", Parent = top })
			new("TextLabel", { LayoutOrder = 2, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), FontFace = FONT_BLACK, TextSize = 12,
				BackgroundColor3 = PRO_GOLD, TextColor3 = BRAND.navy, Text = "PRO", Parent = top },
				{ corner(5), new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }) })
			autoLabel(2, "Coming soon. Pro follows what players send through your scripts, tests your remotes like an exploiter would, maps every remote, scans models you insert, shows safer code on every issue with more 1-click fixes, and adds 16 more checks. It also has team settings, reports for clients, and a mode that shows only new issues.",
				FONT, 13, Color3.fromRGB(196, 212, 222), c)
		end
	end

	local bits = {}
	for _, s in report.skipped do
		local reason = if s.reason:find("^Trusted library") then "trusted library" else s.reason
		table.insert(bits, shortName(s.path) .. " (" .. reason .. ")")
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
	showHiddenButton.Visible = hiddenCount > 0 and onIssues
	local reserve = if foot ~= "" or hiddenCount > 0 then 32 else 6
	if reserve ~= FOOT then
		FOOT = reserve
		local top = if report then LIST_TOP else PAGE_TOP
		list.Size = UDim2.new(1, 0, 1, -top - (if noticeClip.Visible then 44 else 0) - FOOT)
		for _, v in { rulesView, settingsView } do
			v.Size = UDim2.new(1, 0, 1, -PAGE_TOP - FOOT)
		end
	end
	showHiddenButton.TextColor3 = P.accent
	showHiddenButton.Text = (if showHidden then "Hide " else "Show ") .. hiddenCount .. " hidden"
end

local function scoreOf(result): number
	local counted = {}
	for _, f in result.findings do
		if not hidden[hideKey(f)] then
			table.insert(counted, f)
		end
	end
	return Rules.score(counted)
end

-- quiet = re-check after an action of yours (Fix it, a rule switch): no loading sweep or card fade-in.
function run(newScope: string?, quiet: boolean?)
	if busy then
		return
	end
	scope = newScope or "game"
	local roots = gameRoots()
	if scope == "selection" then
		roots = Selection:Get()
		if #roots == 0 then
			showToast("Select some scripts or folders in the Explorer first.", BRAND.medium)
			return
		end
	end
	busy = true
	widget.Enabled = true
	local started = os.clock()
	if not quiet then
		startLoading()
		local frame = 0
		task.spawn(function()
			while busy do
				frame += 1
				scanButton.Text = "Checking" .. string.rep(".", frame % 4)
				task.wait(0.15)
			end
		end)
		task.wait() -- let the loading state draw before work starts
	end
	local scripts = collect(roots, function(n)
		summary.Text = ("Reading scripts… %d"):format(n)
	end)
	local result = Rules.scan(scripts, { disabled = disabledRules() })
	if Pro then
		local ok, extra = pcall(Pro.scan, scripts, { disabled = disabledRules() })
		if ok then
			for _, f in extra.findings do
				table.insert(result.findings, f)
				result.counts[f.severity] += 1
			end
			result.score = Rules.score(result.findings)
		else
			warn("[Shipshape Pro] a Pro check failed: " .. tostring(extra))
		end
	end
	-- Pro baseline: old issues are set aside, so only new ones are listed and scored.
	if ProTeam then
		result.everything = result.findings
		local team = ProTeam.load()
		if team and team.baseline then
			result.findings, result.old = ProTeam.onlyNew(result.findings, team.baseline, Rules.findingKey)
		end
	end
	if not quiet then
		-- keep the sweep on screen long enough to read as "checked", even in tiny games
		local left = 0.45 - (os.clock() - started)
		if left > 0 then
			task.wait(left)
		end
	end

	-- "New" = not there at the previous check you started. Re-checks after Fix it / Ignore here / a rule
	-- switch keep the same baseline, so they never invent or erase "new" tags.
	local keys = {}
	for _, f in result.findings do
		keys[Rules.findingKey(f)] = true
	end
	if quiet then
		for k in newKeys do
			if not keys[k] then
				newKeys[k] = nil
			end
		end
	else
		table.clear(newKeys)
		if previousKeys then
			for k in keys do
				if not previousKeys[k] then
					newKeys[k] = true
				end
			end
		end
	end
	local score = scoreOf(result)
	if scope == "game" and not quiet then
		previousKeys = keys
		local historyKey = "lastScore:" .. placeKey()
		local last = plugin:GetSetting(historyKey)
		delta = if type(last) == "number" then score - last else nil
		plugin:SetSetting(historyKey, score)
		-- keep the last 12 full checks of this place, oldest first
		local hist = plugin:GetSetting("scores:" .. placeKey())
		hist = if type(hist) == "table" then hist else {}
		table.insert(hist, { t = os.time(), s = score, n = #result.findings })
		while #hist > 12 do
			table.remove(hist, 1)
		end
		plugin:SetSetting("scores:" .. placeKey(), hist)
	else
		delta = nil
	end

	report = result
	lastChecked = os.clock()
	local t = os.date("*t")
	checkedAt = ("at %d:%02d %s"):format((t.hour - 1) % 12 + 1, t.min, if t.hour < 12 then "AM" else "PM")
	table.clear(changed)
	busy = false
	stopLoading()
	scanButton.Text = "Check again"
	animateNext = not quiet
	if not quiet then
		list.CanvasPosition = Vector2.zero
	end
	animateScore(score)
	render()
	refreshNotice()
end

function rescore()
	if report then
		animateScore(scoreOf(report))
	end
end

function exportReport()
	if not report then
		run("game")
	end
	local lines = { ("Shipshape %s report for %s: score %d, %d scripts checked"):format(Rules.VERSION, game.Name, shownScore, report.scanned), "" }
	for _, f in report.findings do
		if not hidden[hideKey(f)] then
			table.insert(lines, ("[%s %s] %s:%s  %s"):format(SEVERITY_LABEL[f.severity], f.rule, f.path, tostring(f.line or "-"), f.title))
			table.insert(lines, "    " .. f.fix)
		end
	end
	local body = table.concat(lines, "\n")
	if ProTeam then
		local shown = {}
		for _, f in report.findings do
			if not hidden[hideKey(f)] then
				table.insert(shown, f)
			end
		end
		body = ProTeam.report({ game = game.Name, date = os.date("%Y-%m-%d"), version = Rules.VERSION, scripts = report.scanned,
			score = scoreOf(report), findings = shown, old = report.old, history = plugin:GetSetting("scores:" .. placeKey()) })
	end
	body = body:gsub("%]%]", "] ]")
	local recording = ChangeHistoryService:TryBeginRecording("Shipshape: export report")
	local old = game:GetService("ServerStorage"):FindFirstChild(REPORT_NAME)
	if old then
		old:Destroy()
	end
	local s = Instance.new("ModuleScript")
	s.Name = REPORT_NAME
	s.Archivable = false -- never saved with the place
	s.Source = "--[[\n" .. body .. "\n]]\nreturn nil\n"
	s.Parent = game:GetService("ServerStorage")
	if recording then
		ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
	end
	plugin:OpenScript(s)
	showToast("Report opened. It's never saved with your place.", nil)
end

function setTab(id: string)
	if tab == id then
		return
	end
	tab = id
	plugin:SetSetting("tab", id)
	render()
	refreshNotice()
end
for id, b in tabButtons do
	b.Activated:Connect(function()
		setTab(id)
	end)
end
if ProUI then
	local ok, mounted = pcall(ProUI.mount, toolsView, {
		new = new, label = label, autoLabel = autoLabel, pillButton = pillButton, corner = corner, hlist = hlist,
		BRAND = BRAND, FONT = FONT, FONT_BOLD = FONT_BOLD, FONT_CODE = FONT_CODE, palette = palette,
		tween = tween, QUICK = QUICK, plugin = plugin, Rules = Rules, showToast = showToast,
		openTools = function()
			widget.Enabled = true
			if tab == "tools" then
				render()
			else
				setTab("tools")
			end
		end,
	})
	if ok then
		proTools = mounted
		-- Left on Tools › Exploit test before pressing Play? Open the playtest copy of the window, ready to start.
		local RunService = game:GetService("RunService")
		if RunService:IsRunning() and RunService:IsClient() and tab == "tools" and plugin:GetSetting("toolsView") == "exploit" then
			widget.Enabled = true
		end
	else
		warn("[Shipshape Pro] the Tools tab failed to start: " .. tostring(mounted))
	end
end

-- Wiring -------------------------------------------------------------------------------------------------
scanButton.Activated:Connect(function()
	setTab("issues")
	run(if next(changed) ~= nil then scope else "game")
end)
notice.Activated:Connect(function()
	run(scope)
end)
showHiddenButton.Activated:Connect(function()
	showHidden = not showHidden
	plugin:SetSetting("showHidden", showHidden)
	render()
end)
clearSearch.Activated:Connect(function()
	search.Text = ""
end)
-- Enter opens the first issue that matches; Escape clears the search.
search.FocusLost:Connect(function(enter)
	if enter and shownFindings[1] then
		openScript(shownFindings[1])
	end
end)
search.InputBegan:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.Escape then
		search.Text = ""
		search:ReleaseFocus()
	end
end)
search:GetPropertyChangedSignal("Text"):Connect(function()
	clearSearch.Visible = search.Text ~= ""
	if report then
		render()
	end
end)
local lastNarrow = nil
root:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	local n = root.AbsoluteSize.X / zoom < 360
	if n ~= lastNarrow then
		lastNarrow = n
		render()
	end
end)
settings().Studio.ThemeChanged:Connect(function()
	render()
	rescore()
end)

checkAction.Triggered:Connect(function()
	run("game")
end)
checkSelectionAction.Triggered:Connect(function()
	run("selection")
end)
exportAction.Triggered:Connect(function()
	exportReport()
end)
toggleAction.Triggered:Connect(function()
	widget.Enabled = not widget.Enabled
end)
nextAction.Triggered:Connect(function()
	if #shownFindings == 0 then
		showToast(if report then "No issues in the list." else "Check your game first.", nil)
		return
	end
	nextIndex = nextIndex % #shownFindings + 1
	local f = shownFindings[nextIndex]
	openScript(f)
	showToast(("%d of %d: %s"):format(nextIndex, #shownFindings, f.title), nil)
end)

-- Change tracking: after a check, note which scripts change and show "New update" instead of re-checking.
local pending = 0
local function noteChange(path: string, how: string)
	if not report or busy or os.clock() < ignoreChangesUntil then
		return
	end
	if changed[path] ~= "added" then -- a script added then edited is still "added"
		changed[path] = how
	end
	if autoCheck then
		pending += 1
		local mine = pending
		task.delay(1.5, function()
			if mine == pending and next(changed) ~= nil then
				run(scope, true)
			end
		end)
	else
		refreshNotice()
	end
end
ScriptEditorService.TextDocumentDidChange:Connect(function(doc)
	local ok, s = pcall(function()
		return doc:GetScript()
	end)
	if ok and s and s.Name ~= REPORT_NAME then
		noteChange(s:GetFullName(), "edited")
	end
end)
game.DescendantAdded:Connect(function(d)
	if d:IsA("LuaSourceContainer") and d.Name ~= REPORT_NAME and inScanRoots(d) then
		noteChange(d:GetFullName(), "added")
	end
end)
game.DescendantRemoving:Connect(function(d)
	if d:IsA("LuaSourceContainer") and d.Name ~= REPORT_NAME and instancesByPath[d:GetFullName()] then
		noteChange(d:GetFullName(), "removed")
	end
end)

button.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)
widget:GetPropertyChangedSignal("Enabled"):Connect(function()
	button:SetActive(widget.Enabled)
end)
button:SetActive(widget.Enabled)

render()
-- Optional: one check shortly after a place opens (edit mode only, never while playing).
if checkOnOpen and game:GetService("RunService"):IsEdit() then
	task.delay(4, function()
		if not report and not busy then
			run("game")
		end
	end)
end
