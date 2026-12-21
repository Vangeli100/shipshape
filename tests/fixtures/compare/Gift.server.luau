local Remotes = game:GetService("ReplicatedStorage"):WaitForChild("Remotes")
Remotes.GiveGems.OnServerEvent:Connect(function(player, amount)
	if typeof(amount) ~= "number" then return end
	player.leaderstats.Gems.Value += amount
end)
