local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local store = DataStoreService:GetDataStore("PlayerData")

Players.PlayerAdded:Connect(function(player)
	local ok, data = pcall(function()
		return store:GetAsync(player.UserId)
	end)
	task.wait(1)
	player.leaderstats.Coins.Value = if ok then data or 0 else 0
end)

local function save(player)
	pcall(function()
		store:UpdateAsync(player.UserId, function()
			return player.leaderstats.Coins.Value
		end)
	end)
end
Players.PlayerRemoving:Connect(save)
game:BindToClose(function()
	for _, player in Players:GetPlayers() do
		save(player)
	end
end)
