local Remotes = game:GetService("ReplicatedStorage"):WaitForChild("Remotes")
local PACKS = { small = 100, big = 500 }
Remotes.BuyPack.OnServerEvent:Connect(function(player, pack)
	if typeof(pack) ~= "string" or not PACKS[pack] then return end
	player.leaderstats.Gems.Value += PACKS[pack]
end)
