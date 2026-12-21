local Economy = {}
function Economy.addCoins(player, amount)
	player.leaderstats.Coins.Value += amount
end
return Economy
