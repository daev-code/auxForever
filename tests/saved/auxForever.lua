-- made up for the test: 600 items with prices in the old format (time the day ends # today's lowest # price@time;...),
-- as kept under a realm's name. Item 1000 always cost 5000. Every tenth item was last seen 100 days ago.
aux = {
	account = { scale = 1, post_duration = 3, post_undercut = true, post_bid = false, ignore_owner = true, crafting_cost = true, merchant_buy = { [159] = "5#0", [2880] = "100#0", [4539] = "200#0" } },
	character = { ["Test'Realm|Dorn"] = { tooltip = { value = true, daily = false, merchant_sell = false, merchant_buy = false, disenchant_value = false, disenchant_distribution = false } } },
	realm = { ["Test'Realm"] = { characters = {}, favorite_searches = {}, recent_searches = {
		{ filter_string = "black lotus/exact", prettified = "|cffffffff[Black Lotus]|r" },
		{ filter_string = "arcanite bar/exact", prettified = "|cffffffff[Arcanite Bar]|r" },
		{ filter_string = "tin ore/exact", prettified = "|cffffffff[Tin Ore]|r" } } } },
	faction = { ["Test'Realm|Alliance"] = { history_version = 2, price_keys_since = 1, history = {}, post = { ["1000:0"] = "3#4500#5000#0", ["1001:0"] = "3#10#12.5#0" } } },
}
local prices, midnight = aux.faction["Test'Realm|Alliance"].history, math.floor(os.time() / 86400) * 86400
for i = 0, 599 do
	local last, price, points = midnight - (i % 10 == 9 and 100 or 1) * 86400, i == 0 and 5000 or 50 + i * 37, {}
	for day = 1, i % 14 + 1 do points[day] = (i == 0 and price or price + day * 3) .. "@" .. last - day * 86400 end
	prices[1000 + i .. ":0"] = last .. "#" .. price .. "#" .. table.concat(points, ";")
end
