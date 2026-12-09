local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BuyCoins = ReplicatedStorage:WaitForChild("BuyCoins")

BuyCoins.OnServerEvent:Connect(function(player, amount)
	player.leaderstats.Coins.Value += amount
end)
