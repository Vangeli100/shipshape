local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")

MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, productId, purchased)
	if purchased then
		local player = Players:GetPlayerByUserId(userId)
		player.leaderstats.Coins.Value += 500
	end
end)
