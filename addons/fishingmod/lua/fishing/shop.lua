local fishing = import("lua/fishing.lua")
-- the merchant's bait, priced and gated as the first fishing mod did: a bait costs what the catches it brings are worth
-- on average and needs the level of the easiest of them, and every few minutes each bait goes on sale by its own amount
local shop = {}
shop.SaleInterval = 300
shop.MinSale = 0.5

local function worth(catch)
	if catch.CashIn then return (catch.CashIn[1] + catch.CashIn[2]) / 2 end

	return catch.Value
end

-- the fish classes that bite this bait
function shop.GetCatches(class)
	local models = {}

	for _, model in ipairs(fishing.GetInfo(class).Models) do
		models[model:lower()] = true
	end

	local out = {}

	for _, fish in ipairs(fishing.GetClasses("fish")) do
		local catch = fishing.GetInfo(fish).Catch

		if catch and catch.Bait then
			for _, model in ipairs(catch.Bait) do
				if models[model:lower()] then
					out[#out + 1] = fish

					break
				end
			end
		end
	end

	return out
end

function shop.GetBasePrice(class)
	local info = fishing.GetInfo(class)

	if info.Price then return info.Price end

	local total, count = 0, 0

	for _, fish in ipairs(shop.GetCatches(class)) do
		local value = worth(fishing.GetInfo(fish).Catch)

		if value then
			total = total + value
			count = count + 1
		end
	end

	return count > 0 and math.max(math.floor(total / count + 0.5), 1) or 1
end

function shop.GetLevel(class)
	local info = fishing.GetInfo(class)

	if info.Level then return info.Level end

	local level

	for _, fish in ipairs(shop.GetCatches(class)) do
		local required = fishing.GetInfo(fish).Catch.Level
		level = level and math.min(level, required) or required
	end

	return level or 0
end

-- the same on every side, from the bait and the sale period alone
function shop.GetSale(class, time)
	local hash = math.floor((time or os.time()) / shop.SaleInterval)

	for i = 1, #class do
		hash = (hash * 31 + class:byte(i)) % 2147483647
	end

	hash = (hash * 1103515245 + 12345) % 2147483648
	return shop.MinSale + (1 - shop.MinSale) * hash / 2147483648
end

function shop.GetPrice(class, time)
	return math.max(math.floor(shop.GetBasePrice(class) * shop.GetSale(class, time) + 0.5), 1)
end

-- every bait, cheapest to reach first
function shop.GetBaits()
	local out = fishing.GetClasses("bait")

	table.sort(out, function(a, b)
		local level_a, level_b = shop.GetLevel(a), shop.GetLevel(b)

		if level_a ~= level_b then return level_a < level_b end

		return shop.GetBasePrice(a) < shop.GetBasePrice(b)
	end)

	return out
end

-- on the authority: the bait goes into the player's inventory. false and why when it cannot
function shop.Buy(player, class, time)
	local stats = fishing.GetStats(player)

	if fishing.GetLevel(stats.experience) < shop.GetLevel(class) then
		return false, "level"
	end

	local price = shop.GetPrice(class, time)

	if stats.money < price then return false, "money" end

	fishing.AddMoney(player, -price)
	fishing.AddItem(player, class)
	fishing.Event("BaitBought", player, class, price)
	return true
end

return shop
