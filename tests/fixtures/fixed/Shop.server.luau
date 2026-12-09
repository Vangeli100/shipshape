local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BuyCoins = ReplicatedStorage:WaitForChild("BuyCoins")
local PACKS = { small = 100, big = 500 } -- the server decides the amount

BuyCoins.OnServerEvent:Connect(function(player, packId)
	if typeof(packId) ~= "string" or not PACKS[packId] then return end
	player.leaderstats.Coins.Value += PACKS[packId]
end)
