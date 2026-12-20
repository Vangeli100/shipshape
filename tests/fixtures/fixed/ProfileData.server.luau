local ProfileStore = require(game.ServerScriptService.ProfileStore)
local Players = game:GetService("Players")
local Store = ProfileStore.New("PlayerData", { Coins = 0 })
local Profiles = {}

local function onPlayerAdded(player)
	local profile = Store:StartSessionAsync(`{player.UserId}`, {
		Cancel = function() return player.Parent ~= Players end,
	})
	if profile == nil then
		player:Kick("Data failed to load, please rejoin")
		return
	end
	profile:AddUserId(player.UserId)
	profile:Reconcile()
	profile.OnSessionEnd:Connect(function()
		Profiles[player] = nil
		player:Kick("Session ended, please rejoin")
	end)
	Profiles[player] = profile
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	local profile = Profiles[player]
	if profile then profile:EndSession() end
end)
