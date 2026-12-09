local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local granted = {} -- in a real game, store PurchaseIds in the player's saved data

MarketplaceService.ProcessReceipt = function(receipt)
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if not player then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if not granted[receipt.PurchaseId] then
		player.leaderstats.Coins.Value += 500
		granted[receipt.PurchaseId] = true
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end
