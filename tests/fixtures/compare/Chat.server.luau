local Remotes = game:GetService("ReplicatedStorage"):WaitForChild("Remotes")
Remotes.SendMessage.OnServerEvent:Connect(function(player, message)
	if typeof(message) ~= "string" then return end
	Remotes.SendMessage:FireAllClients(player.Name, message)
end)
