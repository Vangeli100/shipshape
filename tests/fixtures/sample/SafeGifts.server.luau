-- A correctly written handler: Shipshape should stay quiet here.
local GIFTS = { rose = 10, cake = 25 }
local SendGift = game:GetService("ReplicatedStorage"):WaitForChild("SendGift")
SendGift.OnServerEvent:Connect(function(player, giftId)
	if typeof(giftId) ~= "string" or not GIFTS[giftId] then return end
	local coins = player.leaderstats.Coins
	if coins.Value < GIFTS[giftId] then return end
	coins.Value -= GIFTS[giftId]
end)
