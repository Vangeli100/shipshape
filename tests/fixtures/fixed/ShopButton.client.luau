local MarketplaceService = game:GetService("MarketplaceService")
local player = game:GetService("Players").LocalPlayer
script.Parent.Activated:Connect(function()
	MarketplaceService:PromptProductPurchase(player, 123456)
end)
