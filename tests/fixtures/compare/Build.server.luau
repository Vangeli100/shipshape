local Remotes = game:GetService("ReplicatedStorage"):WaitForChild("Remotes")
local function onDelete(player, part)
	part:Destroy()
end
Remotes.DeletePart.OnServerEvent:Connect(onDelete)
