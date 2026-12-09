--!strict
--[[
	Shipshape: pre-launch check for Roblox games (Studio plugin entry point).
	Layout inside the plugin:  Shipshape (Folder) > Main (Script, this file) + Rules (ModuleScript)
	Read-only: Shipshape never edits, deletes or uploads your scripts.
]]
local plugin: Plugin = plugin
local Rules = require(script.Parent.Rules)

local SCAN_ROOTS = { "Workspace", "ServerScriptService", "ServerStorage", "ReplicatedStorage", "ReplicatedFirst", "StarterPlayer", "StarterGui", "StarterPack" }
local COLORS = {
	high = Color3.fromRGB(200, 56, 46),
	medium = Color3.fromRGB(214, 150, 0),
	low = Color3.fromRGB(110, 118, 129),
	ink = Color3.fromRGB(31, 35, 40),
	paper = Color3.fromRGB(247, 248, 250),
	safe = Color3.fromRGB(18, 124, 110),
}

local toolbar = plugin:CreateToolbar("Shipshape")
local button = toolbar:CreateButton("Shipshape", "Check this game before you launch", "rbxassetid://0", "Check game")
button.ClickableWhenViewportHidden = true

local widget = plugin:CreateDockWidgetPluginGui("ShipshapeWidget",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 360, 520, 300, 300))
widget.Title = "Shipshape"

local function kindOf(s: LuaSourceContainer): string
	if s:IsA("LocalScript") then
		return "client"
	elseif s:IsA("Script") then
		return if (s :: Script).RunContext == Enum.RunContext.Client then "client" else "server"
	end
	return "module"
end

local instancesByPath: { [string]: LuaSourceContainer } = {}

local function collect(): { Rules.Script }
	table.clear(instancesByPath)
	local out = {}
	for _, name in SCAN_ROOTS do
		local root = game:FindFirstChild(name) or game:GetService(name)
		for _, d in root:GetDescendants() do
			if d:IsA("LuaSourceContainer") then
				local ok, src = pcall(function()
					return (d :: any).Source
				end)
				if ok and type(src) == "string" then
					local path = d:GetFullName()
					instancesByPath[path] = d
					table.insert(out, { path = path, kind = kindOf(d), source = src })
				end
			end
		end
	end
	return out
end

-- UI ------------------------------------------------------------------------
local root = Instance.new("Frame")
root.Size = UDim2.fromScale(1, 1)
root.BackgroundColor3 = COLORS.paper
root.BorderSizePixel = 0
root.Parent = widget

local header = Instance.new("Frame")
header.Size = UDim2.new(1, 0, 0, 96)
header.BackgroundTransparency = 1
header.Parent = root

local scoreLabel = Instance.new("TextLabel")
scoreLabel.Size = UDim2.new(0, 110, 1, 0)
scoreLabel.Position = UDim2.fromOffset(12, 0)
scoreLabel.BackgroundTransparency = 1
scoreLabel.Font = Enum.Font.GothamBlack
scoreLabel.TextSize = 48
scoreLabel.TextColor3 = COLORS.ink
scoreLabel.Text = "–"
scoreLabel.Parent = header

local summary = Instance.new("TextLabel")
summary.Size = UDim2.new(1, -140, 0, 46)
summary.Position = UDim2.fromOffset(128, 8)
summary.BackgroundTransparency = 1
summary.Font = Enum.Font.Gotham
summary.TextSize = 14
summary.TextWrapped = true
summary.TextXAlignment = Enum.TextXAlignment.Left
summary.TextColor3 = COLORS.ink
summary.Text = "Check your game for exploitable remotes, broken purchases and unsafe saves."
summary.Parent = header

local scanButton = Instance.new("TextButton")
scanButton.Size = UDim2.fromOffset(140, 30)
scanButton.Position = UDim2.fromOffset(128, 58)
scanButton.BackgroundColor3 = COLORS.ink
scanButton.TextColor3 = Color3.new(1, 1, 1)
scanButton.Font = Enum.Font.GothamBold
scanButton.TextSize = 14
scanButton.Text = "Check game"
scanButton.Parent = header
Instance.new("UICorner", scanButton).CornerRadius = UDim.new(0, 6)

local list = Instance.new("ScrollingFrame")
list.Size = UDim2.new(1, 0, 1, -100)
list.Position = UDim2.fromOffset(0, 100)
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.ScrollBarThickness = 6
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.CanvasSize = UDim2.new()
list.Parent = root
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = list
local pad = Instance.new("UIPadding")
pad.PaddingLeft, pad.PaddingRight, pad.PaddingBottom = UDim.new(0, 10), UDim.new(0, 10), UDim.new(0, 10)
pad.Parent = list

local function row(i: number, f: Rules.Finding)
	local b = Instance.new("TextButton")
	b.LayoutOrder = i
	b.AutoButtonColor = true
	b.Size = UDim2.new(1, 0, 0, 0)
	b.AutomaticSize = Enum.AutomaticSize.Y
	b.BackgroundColor3 = Color3.new(1, 1, 1)
	b.Text = ""
	b.Parent = list
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
	local stroke = Instance.new("UIStroke", b)
	stroke.Color = COLORS[f.severity]
	stroke.Thickness = 1.5
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	local inner = Instance.new("UIPadding", b)
	inner.PaddingTop, inner.PaddingBottom, inner.PaddingLeft, inner.PaddingRight = UDim.new(0, 8), UDim.new(0, 8), UDim.new(0, 10), UDim.new(0, 10)
	local stack = Instance.new("UIListLayout", b)
	stack.Padding = UDim.new(0, 3)
	stack.SortOrder = Enum.SortOrder.LayoutOrder

	local function text(order: number, str: string, font: Enum.Font, size: number, color: Color3)
		local t = Instance.new("TextLabel")
		t.LayoutOrder = order
		t.BackgroundTransparency = 1
		t.Size = UDim2.new(1, 0, 0, 0)
		t.AutomaticSize = Enum.AutomaticSize.Y
		t.TextWrapped = true
		t.TextXAlignment = Enum.TextXAlignment.Left
		t.Font, t.TextSize, t.TextColor3, t.Text = font, size, color, str
		t.Parent = b
	end
	text(1, string.upper(f.severity:sub(1, 1)) .. f.severity:sub(2) .. " · " .. f.rule, Enum.Font.GothamBold, 12, COLORS[f.severity])
	text(2, f.title, Enum.Font.GothamBold, 14, COLORS.ink)
	text(3, f.path .. (if f.line then ":" .. f.line else ""), Enum.Font.Code, 12, COLORS.low)
	text(4, f.fix, Enum.Font.Gotham, 13, COLORS.ink)

	b.Activated:Connect(function()
		local inst = instancesByPath[f.path]
		if inst then
			plugin:OpenScript(inst, f.line or 1)
		end
	end)
end

local function run()
	for _, c in list:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	scanButton.Text = "Checking…"
	local report = Rules.scan(collect())
	scoreLabel.Text = tostring(report.score)
	scoreLabel.TextColor3 = if report.score >= 85 then COLORS.safe elseif report.score >= 60 then COLORS.medium else COLORS.high
	summary.Text = string.format("%d scripts checked. %d high, %d medium, %d low. Click an issue to open the script.",
		report.scanned, report.counts.high, report.counts.medium, report.counts.low)
	if #report.findings == 0 then
		summary.Text = string.format("%d scripts checked. No issues found by Shipshape's rules. Still playtest with friends before launch.", report.scanned)
	end
	for i, f in report.findings do
		row(i, f)
	end
	scanButton.Text = "Check again"
end

scanButton.Activated:Connect(run)
button.Click:Connect(function()
	widget.Enabled = not widget.Enabled
	if widget.Enabled and scoreLabel.Text == "–" then
		run()
	end
end)
