game:GetService("Players").PlayerAdded:Connect(function(player)
	local ls = Instance.new("Folder")
	ls.Name = "leaderstats"
	for _, n in { "Coins", "Gems" } do
		local v = Instance.new("NumberValue")
		v.Name = n
		v.Parent = ls
	end
	ls.Parent = player
end)
