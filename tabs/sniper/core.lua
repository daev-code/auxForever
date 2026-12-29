select(2, ...) 'aux.tabs.sniper'

local aux = require 'aux'
local info = require 'aux.util.info'
local money = require 'aux.util.money'
local scan = require 'aux.core.scan'
local history = require 'aux.core.history'
local buy_bar = require 'aux.gui.buy_bar'
local filter_util = require 'aux.util.filter'

local tab = aux.tab 'Sniper'

-- auxForever: the Sniper. It reads the item list of the whole auction house again and again (one
-- round took 8.5 seconds for 7718 items on Forever, Tyler's /aux debug list, 2026-10-04) and lists
-- the items whose lowest price is a deal. The list only knows each item's lowest price, which may
-- be a bid, so an item that looks like a deal is opened (one request) to check its real auctions.
-- Only checked auctions are listed, and they are what the buy bar buys.
-- It runs only while its tab is open: the Sniper, searches and posting share the game's request
-- limit. Closing the tab holds it; closing the auction house stops it.

AUCTION_CUT = aux.AUCTION_CUT -- the auction house cut, one number for every tab (aux-addon.lua)
MIN_DAYS = 3 -- days of price history needed before a price can be a deal against the usual price
-- seconds between rounds. 2.5 from 0.4.1 (Tyler's compromise between speed and memory garbage), 1
-- since 0.8.2.2 (FB-055, Tyler): a round is mostly waiting on the auction house (20 to 50 ms of aux's
-- own work for 8,000 items, measured in the test harness), and new deals were seen too late
ROUND_PAUSE = 1
MAX_DEALS = 100
ALERT_GAP = 10 -- seconds: at most one sound per this long, however many deals turn up
-- 0.8.2 (FB-028): a deal read this many seconds ago or less goes straight to the buy bar when
-- clicked, without reading its auctions again (one request less between the sound and the purchase;
-- a player reported over 30 seconds). Buying still never spends more than shown: a trade good's
-- price is confirmed only at or below it, and an item's auction has a fixed buyout.
FRESH_SECONDS = 15

running = false -- Start was pressed
active = false -- a round is under way
round = 0
last_count, last_seconds = nil, nil
deals = {} -- one record per item: the cheapest checked auction, with deal_* fields

local known = {} -- item key text -> the lowest price already judged
-- 0.8.2 (FB-036): item key text -> {market, at}: today's market as last read (market_now), so the
-- next rounds do not open an item again and again while its price only moves along a flat market
local markets = {}
MARKET_MEMORY = 15 * 60 -- seconds a read market is trusted for that
local seen_items = {} -- during a round: item key text -> lowest price on the list
-- 0.8.2 build 2 (FB-036, Swiftwren's Invoker's Cord): during a round, item ID -> the list's entry for
-- a gear version (an item key with a suffix number), or a list of them when one ID has several.
-- Versions of one name have the same stats (docs/forever-auction-house.md), so when one is opened as
-- a possible deal, the others are read too and count toward today's market. One table every round.
local versions = {}
-- 0.8.2 build 3 (review H-008, finding 2): price key -> today's market from the last Full scan, the
-- same rule as market_now with the cheapest price left out (rest_market), so the round's check on the
-- item list need not open an item whose price is the normal one. It replaced price history's latest
-- price, which counts the cheapest listing as the market for items with 40 units or fewer (a snipe
-- already up during the Full scan was hidden all day) and was rewritten by the Sniper's own reads.
local scan_markets = {}
local scan_markets_at -- GetTime() of the Full scan they come from
SCAN_MARKET_TRUST = 2 * 60 * 60 -- seconds a Full scan's markets are trusted for that
local next_round_at
local judged_day -- the day (history.today) the items in known were judged on
local last_alert -- GetTime() of the last sound
local checked -- the selected deal, as the buy bar shows it
local show_deal -- the buy bar for a deal (below, with the buying)

-- 0.8.2 build 7 (H-009 and H-010, Tyler: "I find it very jarring that we stop the entire search when
-- someone highlights something"): only a live gear deal holds the rounds while it is selected. Its
-- purchase is taken from the item's latest search (Tyler, 0.4.1: Buy did nothing after the rounds
-- had searched other items), so no other search may run between its read and the click. Trade
-- goods are bought by item ID and the buy bar asks the server for a price first (rounds searched
-- other items while they were bought in 0.4.1, and that worked), and a gone deal cannot be bought:
-- with those selected the rounds go on.
local function holding()
    return checked and not checked.commodity and not checked.deal_gone
end

-- the item key text of the selected deal while it can still be bought: the rounds do not open it
-- again, which would put a new record in its place and drop the player's selection (H-010, finding 1)
local function selected_live_key()
    return checked and not checked.deal_gone and checked.deal_key
end
checking = nil -- during a round: {done, total, name} possible deals being opened

-- Local change: what the Sniper is doing, measured from the pages as they are asked for and answered
-- (on_walk in core/scan.lua). Nothing here sends a request.
local progress -- the round under way: {t0, page, pages, total, auctions, read_pages, asked_at, answered_at, ...}
local timed -- the last round read to its end in this scope and mode: {seconds, list_seconds, pages, auctions}
local problem -- why the last round was cut short: {text, page, pages, minor}
local answers = {count = 0, seconds = 0, slowest = 0}
local checked_total, rounds_total = 0, 0 -- since Start
local found_round, found_total, found_at = 0, 0, nil
SLOW_SECONDS = 2 -- at least this long before a wait is called one (or three times the usual answer)

local function note_found()
    found_round, found_total, found_at = found_round + 1, found_total + 1, GetTime()
end
deals_changed = false -- the table is redrawn soon (throttled) while a round finds deals

-- The deal rule. unit_price: lowest price per item; usual: the usual price (nil without history);
-- vendor: what a vendor pays for one; days: days of price history; percent, min_profit: the
-- player's settings. Returns why it is a deal ('vendor' or 'usual'), the profit per item and the
-- percent of the usual price; nil when it is not a deal.
-- Below vendor price is a deal without any history (a sure profit). Otherwise the price must be at
-- most percent of the usual price and the usual price must rest on MIN_DAYS days of history, so a
-- thin price history does not fake deals. Either way the profit per item (after the auction house
-- cut when reselling) must be at least min_profit, which hides trivial finds.
-- The usual price used here is never below the vendor price.
-- 0.8.2 (FB-036, reported by Swiftwren): market is today's market for the item, from its listings
-- just read (market_now; nil when they say nothing). The usual price is a slow average of past days,
-- and after Forever launched prices fell faster than it follows: a material listed by hundreds at
-- one price showed as "4% of usual", and a "deal" bought there could only be relisted at a loss.
-- When today's market is lower, the deal is judged against it instead, and the reason is 'market'.
function M.judge(unit_price, usual, vendor, days, percent, min_profit, market)
    vendor = vendor or 0
    if not unit_price or unit_price <= 0 then
        return
    end
    local reference = usual and usual > 0 and max(usual, vendor) or nil
    if vendor > 0 and unit_price < vendor then
        if vendor - unit_price >= min_profit then
            return 'vendor', vendor - unit_price, reference and aux.round(100 * unit_price / reference) or nil
        end
        return
    end
    if not reference or (days or 0) < MIN_DAYS then
        return
    end
    local reason = 'usual'
    if market and market > 0 and max(market, vendor) < reference then
        reference, reason = max(market, vendor), 'market'
    end
    local profit = floor(reference * (1 - AUCTION_CUT)) - unit_price
    local pct = 100 * unit_price / reference
    if pct <= percent and profit >= min_profit then
        return reason, profit, aux.round(pct)
    end
end

-- 0.8.2 (FB-036): today's market for one item, from its listings. The units at the cheapest price
-- are the possible deal; the market is what the units above it ask: the middle price of their
-- cheapest quarter (MARKET_NOW_SHARE). Hundreds listed just above the cheapest price make that the
-- market; a few cheap units next to a normal market do not (price history's market price uses the
-- cheapest 5%, where 2 cheap units in a small listing already set it).
-- Review H-008 (Gemini, docs/reviews/2026-11-09-sniper-0.8.2.md):
-- - finding 1: a price that 3 or more sellers ask is the market, whatever is listed above it. It
--   was only checked when nothing was listed above, so 80 units from 6 sellers at 2s 10c next to one
--   at 22s were a "deal".
-- - finding 4: fewer than 3 units above the cheapest price are not a market. Two cheap listings 1c
--   apart, nothing else, hid a deal that adding 100 units at the usual price showed.
-- cheapest: the cheapest unit price; sellers: how many sellers ask it (0 when not known); others:
-- {price, units} of the units above it, any order (sorted here); total: their units. nil when the
-- listings say nothing more: one cheap auction alone is judged against the usual price, as before.
MARKET_NOW_SHARE = .25
MARKET_SELLERS = 3
MARKET_MIN_UNITS = 3
function M.rest_market(cheapest, sellers, others, total)
    if sellers >= MARKET_SELLERS then
        return cheapest
    end
    if total < MARKET_MIN_UNITS then
        return
    end
    sort(others, function(a, b) return a.price < b.price end)
    local middle = ceil(max(1, ceil(total * MARKET_NOW_SHARE)) / 2)
    local seen = 0
    for _, other in ipairs(others) do
        seen = seen + other.units
        if seen >= middle then
            return other.price
        end
    end
end

-- today's market from records just read (one item, every version of its name read; the player's own
-- left out). Costs no request: the Sniper reads a candidate's auctions anyway.
function M.market_now(records)
    local cheapest
    for _, record in ipairs(records or empty) do
        if not record.own and (record.buyout_price or 0) > 0 then
            local unit = ceil(record.unit_buyout_price)
            if not cheapest or unit < cheapest then
                cheapest = unit
            end
        end
    end
    if not cheapest then
        return
    end
    local others, total, sellers = {}, 0, 0
    for _, record in ipairs(records) do
        if not record.own and (record.buyout_price or 0) > 0 then
            local unit = ceil(record.unit_buyout_price)
            if unit > cheapest then
                local units = history.record_units(record)
                tinsert(others, {price = unit, units = units})
                total = total + units
            else
                sellers = sellers + max(1, record.seller_count or 1)
            end
        end
    end
    return rest_market(cheapest, sellers, others, total)
end

-- usual price, vendor price, days of history; nil when the client has not loaded the item yet
-- Runs for every item whose price changed (all of them in the first round), so it builds no tables:
-- the vendor price straight from the game, the history from its cache.
-- auxForever (0.6, Tyler): the Sniper is for making money, so
-- - gray (poor) items are never a deal: "gray items definitely cannot be in the sniper". They get
--   no usual price and no vendor price, so judge finds nothing, below vendor price included.
-- - the days counted are days of complete looks only (history.value_and_complete_days), so a usual
--   price resting on a few old asking prices cannot make a deal.
POOR = 0
function M.item_facts(key, item_id)
    local name, _, quality, _, _, _, _, _, _, _, sell_price = GetItemInfo(item_id)
    if not name then
        -- the game drops item data now and then; aux's own saved item list still has the vendor price
        info.request_item(item_id)
        local saved = info.item_info(item_id)
        if not saved then
            return
        end
        quality, sell_price = saved.quality, saved.sell_price
    end
    if quality == POOR then
        return nil, 0, 0
    end
    local usual, days = history.value_and_complete_days(key)
    if days > history_days then
        history_days = days
    end
    return usual, sell_price or 0, days
end

-- auxForever (0.6 build 9, Tyler): the most days of complete looks any item has, seen while judging
-- items (no extra work), and whether a whole round has been judged, so the notice below can say how
-- far the price history is from MIN_DAYS
history_days, history_days_known = 0, false
STALE_SECONDS = 2 * 24 * 60 * 60

function M.refresh_history_days()
    if history.max_complete_days then
        local days = history.max_complete_days() or 0
        history_days = days
        history_days_known = days >= MIN_DAYS
    end
end

-- The line next to the deal count: a warning when the last Full scan is more than two days old
-- (usual prices may be out of date), or, while the price history is too short for deals against
-- the usual price, how far along it is. nil when all is well. A warning, not a lock: below vendor
-- deals need no history, and the game allows a Full scan only once every 15 minutes (Tyler, build 9).
function M.history_notice(now, last_scan, days, known, comp_status)
    local comp_fresh = comp_status and comp_status.enabled and (comp_status.age_seconds or 0) <= STALE_SECONDS
    local local_fresh = last_scan and last_scan > 0 and now - last_scan <= STALE_SECONDS
    if not comp_fresh and not local_fresh then
        if comp_status and comp_status.enabled and (comp_status.age_seconds or 0) > STALE_SECONDS then
            local ago = floor(comp_status.age_seconds / (24 * 60 * 60))
            return 'Your Companion data is ' .. ago .. (ago == 1 and ' day' or ' days') .. ' old. Run the Companion App or a Full scan.', 'stale'
        end
        if last_scan and last_scan > 0 then
            local ago = floor((now - last_scan) / (24 * 60 * 60))
            return 'Your last Full scan was ' .. ago .. (ago == 1 and ' day' or ' days') .. ' ago. Usual prices may be out of date.', 'stale'
        end
    end
    local has_source = (comp_status and comp_status.enabled) or (last_scan and last_scan > 0)
    if (known or not has_source) and days < MIN_DAYS then
        return 'Deals against the usual price start after ' .. MIN_DAYS .. ' days of Full scans; you have ' .. days .. ' so far.', 'thin'
    end
end

-- Local change: the vendor Sniper. It judges each auction as it is sold: the vendor price of the whole
-- stack minus that stack's buyout. Every auction is a deal of its own; nothing is opened to check it,
-- since the pages already hold the real stacks.
function M.vendor_mode()
    return aux.account_data.sniper_mode == 'vendor'
end

-- the profit of one buyout, or nil when it is no deal (no buyout, vendor price unknown or none, too little)
function M.judge_stack(count, buyout, vendor_each, min_profit)
    if not count or count < 1 or not buyout or buyout <= 0 or not vendor_each or vendor_each <= 0 then
        return
    end
    local profit = vendor_each * count - buyout
    if profit > 0 and profit >= (min_profit or 0) then
        return profit
    end
end

-- what a vendor pays for one; nil when not known. Gray items count here.
function M.vendor_price(item_id)
    local name, _, _, _, _, _, _, _, _, _, sell_price = GetItemInfo(item_id)
    if not name then
        local saved = info.item_info(item_id)
        sell_price = saved and saved.sell_price
    end
    return sell_price and sell_price > 0 and sell_price or nil
end

function M.set_mode(mode)
    mode = mode == 'vendor' and 'vendor' or 'usual'
    if mode == aux.account_data.sniper_mode or buy_bar.busy() or aux.bid_in_progress() then
        return
    end
    aux.account_data.sniper_mode = mode
    listing:SetSelectedRecord()
    -- each mode has its own deals, and a round of one cannot tell what is gone in the other
    aux.wipe(deals)
    update_mode_controls()
    scope_changed()
end

local function settings()
    return aux.account_data.sniper_percent, aux.account_data.sniper_profit
end

function M.judge_record(record, market)
    if record.deal_stack then
        local profit = judge_stack(record.count, record.buyout_price, record.deal_vendor, aux.account_data.sniper_vendor_profit)
        return profit and 'vendor', profit
    end
    local usual, vendor, days = item_facts(record.price_key or record.item_key, record.item_id)
    if usual == nil and vendor == nil then
        if not record.deal_key then
            return
        end
        -- a deal already found keeps the facts it was judged with while the game reloads the item
        -- (without this, every deal could vanish from the table at once and come back later)
        usual, vendor, days = record.deal_history, record.deal_vendor, record.deal_days
    end
    local percent, min_profit = settings()
    -- a deal already found is judged again (shown_deals) with the market it was found with
    return judge(ceil(record.unit_buyout_price), usual, vendor, days, percent, min_profit, market or record.deal_market)
end

local function find_deal(key)
    for i, deal in ipairs(deals) do
        if deal.deal_key == key then
            return deal, i
        end
    end
end

-- One sound for a burst of finds: the first round with a loose setting can find dozens of deals,
-- each opened one by one (about half a second each), and a sound per deal played over and over.
function M.alert()
    local now = GetTime()
    if last_alert and now - last_alert < ALERT_GAP then
        return
    end
    last_alert = now
    if aux.account_data.sniper_sound then
        PlaySound(SOUNDKIT.RAID_WARNING or 8959, 'Master')
    end
    if type(FlashClientIcon) == 'function' then
        FlashClientIcon()
    end
end

-- a deal no longer matching the settings (or no longer listed) stays in the list as gone
local function set_gone(deal)
    if deal and not deal.deal_gone then
        deal.deal_gone = true
        deal.deal_gone_at = time()
        deals_changed = true
    end
end

-- Open one item (inside the round) and keep its cheapest auction when it is a deal. price: its
-- lowest price on the list, which counts as judged once the item is open.
-- 0.9: round_reads caches each version read during the round so K versions of the same gear ending
-- take K requests instead of K*K.
function check_item(item_key, key, price, other_keys, round_reads, validator, round_scope_id)
    local function read_cached(ik)
        if not round_reads then
            return scan.read_item(ik)
        end
        local k = scan.item_key_string(ik)
        local cached = round_reads[k]
        if cached ~= nil then
            return cached or nil
        end
        local recs = scan.read_item(ik)
        round_reads[k] = recs or false
        return recs
    end
    local records = read_cached(item_key)
    if not records then
        known[key] = nil -- no answer: try again next round
        return
    end
    known[key] = price
    -- review H-008, finding 3: the other versions of a gear name are read too, so their real buyouts
    -- and amounts count toward today's market (the item list only knows each one's lowest price,
    -- which may be a bid or the player's own). Only the version opened can be bought from this deal.
    local listed = records
    if other_keys then
        listed = {}
        for _, record in ipairs(records) do tinsert(listed, record) end
        for _, other_key in ipairs(other_keys) do
            if scan.is_throttled() then
                known[key] = nil
                return
            end
            local other_records = read_cached(other_key)
            if scan.is_throttled() then
                known[key] = nil
                return
            end
            for _, record in ipairs(other_records or empty) do
                tinsert(listed, record)
            end
        end
    end
    local cheapest
    local tiers = {}
    for _, record in ipairs(records) do
        if not record.own and record.buyout_price > 0 and (not validator or validator(record)) then
            tinsert(tiers, record)
            if not cheapest or record.unit_buyout_price < cheapest.unit_buyout_price then
                cheapest = record
            end
        end
    end
    local old = find_deal(key)
    if not cheapest then
        set_gone(old)
        return
    end
    local market = market_now(listed)
    markets[key] = market and {market = market, at = GetTime()} or nil
    local reason, profit, pct = judge_record(cheapest, market)
    if not reason then
        -- the list showed a bid, or the cheap one sold meanwhile
        set_gone(old)
        return
    end
    sort(tiers, function(a, b) return a.unit_buyout_price < b.unit_buyout_price end)
    -- only the units that are a deal can be bought here: the buy bar offered 20 Ironweb Spider Silk
    -- where 7 were below vendor price and the rest cost more (Tyler, 0.4.1)
    for i = #tiers, 1, -1 do
        if not judge_record(tiers[i], market) then
            tremove(tiers, i)
        end
    end
    -- the usual price is only shown when it rests on enough history to be trusted
    local usual, vendor, days = item_facts(cheapest.price_key or cheapest.item_key, cheapest.item_id)
    cheapest.deal_history, cheapest.deal_vendor, cheapest.deal_days = usual, vendor, days
    if (days or 0) < MIN_DAYS then
        usual = nil
    end
    cheapest.deal_key = key
    cheapest.deal_item_key = item_key -- to read the item again when the deal is selected
    cheapest.deal_scope = round_scope_id
    cheapest.deal_reason = reason
    cheapest.deal_market = market
    cheapest.deal_read_at = GetTime()
    cheapest.deal_profit = profit
    cheapest.deal_percent = pct
    cheapest.deal_usual = usual and max(usual, vendor or 0) or nil
    cheapest.deal_tiers = cheapest.commodity and tiers or nil
    local same = old and not old.deal_gone and ceil(old.unit_buyout_price) == ceil(cheapest.unit_buyout_price)
    cheapest.deal_found = same and old.deal_found or time()
    -- a row kept in place while a deal is selected stays there with the new read (H-010, finding 3)
    cheapest.row_pin = old and old.row_pin
    if old then
        tremove(deals, aux.key(deals, old))
    end
    tinsert(deals, cheapest)
    trim_deals()
    deals_changed = true
    if not same then
        note_found()
        alert()
    end
end

-- at most MAX_DEALS, the oldest go first, but never the selected deal or a row kept in place above
-- it (H-010, finding 3: one dropped from above moved the selected row up)
function M.trim_deals()
    local i = 1
    while #deals > MAX_DEALS and deals[i] do
        if deals[i] == checked or deals[i].row_pin then
            i = i + 1
        else
            tremove(deals, i)
        end
    end
end

-- One round's item list: judge every item whose lowest price changed, then open the ones that
-- look like a deal
-- the Full scan's prices of one item -> its market by the Sniper's rule (rest_market, the cheapest
-- price left out; how many sellers ask it is not kept by the scan, so that rule is not used here)
scan.on_full_scan_view(function(at, key, flat)
    if at ~= scan_markets_at then
        aux.wipe(scan_markets)
        scan_markets_at = at
        -- 0.8.2.1 (outside review, R-03): a Full scan changes what items are judged against (today
        -- becomes a day of complete looks, and its markets are new), but an item was judged again
        -- only when its listed price changed. On the third day of scans, the day deals against the
        -- usual price start, nothing already listed became a deal after the scan. The rounds wait
        -- while a Full scan runs, so everything is judged afresh in the round after it.
        aux.wipe(known)
    end
    local cheapest
    for i = 1, #flat, 2 do
        if not cheapest or flat[i] < cheapest then
            cheapest = flat[i]
        end
    end
    if not cheapest then
        return
    end
    local others, total = {}, 0
    for i = 1, #flat, 2 do
        if flat[i] > cheapest then
            tinsert(others, {price = flat[i], units = flat[i + 1]})
            total = total + flat[i + 1]
        end
    end
    scan_markets[key] = rest_market(cheapest, 0, others, total)
end)

-- today's market as far as the Sniper remembers it, for the round's check on the item list: the
-- market read when the item was last opened (kept MARKET_MEMORY) and the last Full scan's market for
-- its price key (kept SCAN_MARKET_TRUST). The lower counts. Review H-008, finding 5: a remembered
-- market is dropped as soon as the list's lowest price is above it, since the units that made it are
-- gone (a 55c snipe was refused against an 87c wall that had sold out).
local function remembered_market(key, price_key, price)
    local market
    local memory = markets[key]
    if memory then
        if GetTime() - memory.at >= MARKET_MEMORY or price > memory.market then
            markets[key] = nil
        else
            market = memory.market
        end
    end
    local scanned = price_key and scan_markets[price_key]
    if scanned and scan_markets_at and GetTime() - scan_markets_at < SCAN_MARKET_TRUST and price <= scanned then
        market = market and min(market, scanned) or scanned
    end
    return market
end

-- the other versions on this round's list of a gear candidate's name (item keys; nil: none)
local function other_versions(result, price_key)
    local entry = versions[result.itemKey.itemID]
    if type(entry) ~= 'table' or entry.itemKey then
        return
    end
    local keys
    for _, other in ipairs(entry) do
        if other ~= result and info.item_key_price_key(other.itemKey) == price_key then
            keys = keys or {}
            tinsert(keys, other.itemKey)
        end
    end
    return keys
end

-- 0.9 build 4 (FB-055, khorrs; Tyler): Narrower Sniper scopes and minimum quality.
-- Whole-AH browsing on Forever takes ~38s+ per round (Seen 2026-11-17); narrowing to a category,
-- a minimum quality, or a Search Favorite drops rounds to ~1-3s.
M.QUALITY_OPTIONS = {
    {1, 'Common+'},
    {2, 'Uncommon+'},
    {3, 'Rare+'},
    {4, 'Epic+'},
}

M.QUICK_SCOPES = {
    {kind = 'all', label = 'All'},
    {kind = 'category', name = 'Trade Goods', label = 'Trade Goods'},
    {kind = 'category', name = 'Consumables', label = 'Consumables'},
    {kind = 'category', name = 'Recipes', label = 'Recipes'},
}

local function strip_colors(text)
    if type(text) ~= 'string' then return '' end
    return gsub(gsub(text, '|c%x%x%x%x%x%x%x%x', ''), '|r', '')
end

local function find_category_index(name)
    if not (AuctionCategories and type(name) == 'string' and name ~= '') then
        return nil
    end
    local target = strlower(name)
    for i, cat in ipairs(AuctionCategories) do
        if not (cat.flags and cat.flags.WOW_TOKEN_FLAG) and type(cat.name) == 'string' and strlower(cat.name) == target then
            return i
        end
    end
end

function M.available_categories()
    local names = {}
    for _, cat in ipairs(AuctionCategories or empty) do
        if not (cat.flags and cat.flags.WOW_TOKEN_FLAG) and type(cat.name) == 'string' and cat.name ~= '' then
            tinsert(names, cat.name)
        end
    end
    return names
end

function M.favorite_scopes()
    local list = {}
    for _, entry in ipairs(aux.realm_data and aux.realm_data.favorite_searches or empty) do
        if type(entry.filter_string) == 'string' and entry.filter_string ~= '' then
            local clean = aux.trim(strip_colors(entry.prettified or entry.filter_string))
            tinsert(list, {
                kind = 'favorite',
                name = clean ~= '' and clean or entry.filter_string,
                filter_string = entry.filter_string,
            })
        end
    end
    return list
end

function M.get_scope()
    local s = aux.account_data and aux.account_data.sniper_scope
    if type(s) == 'table' and (s.kind == 'all' or s.kind == 'category' or s.kind == 'favorite') then
        return s
    end
    return {kind = 'all'}
end

function M.get_quality()
    local q = aux.account_data and tonumber(aux.account_data.sniper_quality) or 1
    return max(1, min(4, floor(q)))
end

function M.quality_label(q)
    q = max(1, min(4, floor(tonumber(q) or get_quality())))
    return QUALITY_OPTIONS[q] and QUALITY_OPTIONS[q][2] or 'Common+'
end

function M.scope_label(scope)
    scope = scope or get_scope()
    if scope.kind == 'category' and type(scope.name) == 'string' and scope.name ~= '' then
        return scope.name
    elseif scope.kind == 'favorite' then
        local label = aux.trim(strip_colors(scope.name or scope.filter_string or ''))
        if label ~= '' then
            return label
        end
    end
    return 'Everything'
end

function M.scope_id(scope, q)
    scope = scope or get_scope()
    q = max(1, min(4, floor(tonumber(q) or get_quality())))
    if scope.kind == 'category' and type(scope.name) == 'string' and scope.name ~= '' then
        return 'cat:' .. strlower(scope.name) .. ':' .. q
    elseif scope.kind == 'favorite' and type(scope.filter_string) == 'string' and scope.filter_string ~= '' then
        return 'fav:' .. scope.filter_string .. ':' .. q
    end
    return 'all:' .. q
end

function M.watch_summary(scope, q)
    scope = scope or get_scope()
    q = max(1, min(4, floor(tonumber(q) or get_quality())))
    if scope.kind == 'all' then
        if q <= 1 then
            return 'the whole auction house'
        end
        return 'all ' .. quality_label(q) .. ' items'
    end
    local label = scope_label(scope)
    return q > 1 and (label .. ' (' .. quality_label(q) .. ')') or label
end

function M.scope_queries(scope, q)
    scope = scope or get_scope()
    q = max(1, min(4, floor(tonumber(q) or get_quality())))
    if scope.kind == 'category' and type(scope.name) == 'string' and scope.name ~= '' then
        local class_idx = find_category_index(scope.name)
        if class_idx then
            return {{blizzard_query = {class = class_idx, quality = q}}}, scope_id(scope, q)
        end
    elseif scope.kind == 'favorite' and type(scope.filter_string) == 'string' and scope.filter_string ~= '' then
        local parsed = filter_util.queries(scope.filter_string)
        if parsed and #parsed > 0 then
            local queries = {}
            for _, pq in ipairs(parsed) do
                local bq = {}
                for k, v in pairs(pq.blizzard_query or empty) do
                    bq[k] = v
                end
                bq.quality = max(q, bq.quality or 1)
                tinsert(queries, {blizzard_query = bq, validator = pq.validator})
            end
            return queries, scope_id(scope, q)
        end
    end
    return {{blizzard_query = {quality = q}}}, 'all:' .. q
end

function M.same_scope(a, b)
    a = a or {kind = 'all'}
    b = b or {kind = 'all'}
    if a.kind ~= b.kind then return false end
    if a.kind == 'all' then return true end
    if a.kind == 'category' then return strlower(a.name or '') == strlower(b.name or '') end
    if a.kind == 'favorite' then return (a.filter_string or '') == (b.filter_string or '') end
    return false
end

function scope_changed()
    timed, problem = nil, nil
    aux.wipe(known)
    aux.wipe(markets)
    -- If currently running (mid-round or pausing between rounds), restart immediately so the player
    -- does not wait ~35s for an Everything round to finish before their narrow scope starts.
    if running then
        if active then
            scan.abort()
        end
        next_round_at = GetTime()
    end
    if update_scope_controls then
        update_scope_controls()
    end
    update_deals()
    update_controls()
end

function M.set_scope(scope)
    local clean
    if type(scope) == 'table' and scope.kind == 'category' and type(scope.name) == 'string' and scope.name ~= '' then
        clean = {kind = 'category', name = scope.name}
    elseif type(scope) == 'table' and scope.kind == 'favorite' and type(scope.filter_string) == 'string' and scope.filter_string ~= '' then
        clean = {kind = 'favorite', name = strip_colors(scope.name or scope.filter_string), filter_string = scope.filter_string}
    else
        clean = {kind = 'all'}
    end
    aux.account_data.sniper_scope = clean
    scope_changed()
end

function M.set_quality(q)
    aux.account_data.sniper_quality = max(1, min(4, floor(tonumber(q) or 1)))
    scope_changed()
end

-- a full list drops a gone deal first, then the smallest profit if the new one beats it
local function make_room(profit)
    if #deals < MAX_DEALS then return true end
    local least
    for i, deal in ipairs(deals) do
        if deal ~= checked and not deal.row_pin then
            if deal.deal_gone then
                tremove(deals, i)
                return true
            elseif not least or deal.deal_profit < deals[least].deal_profit then
                least = i
            end
        end
    end
    if least and deals[least].deal_profit < profit then
        tremove(deals, least)
        return true
    end
end

-- one page of auctions, in vendor mode
function check_vendor_rows(rows, seen, validator, round_scope_id)
    local found
    for _, record in ipairs(rows) do
        local key = 'auction:' .. record.auction_id
        local ignored = aux.account_data.sniper_ignored[record.price_key or record.item_key]
        if not record.own and record.buyout_price > 0 and not ignored then
            seen[key] = ceil(record.unit_buyout_price)
            local vendor = vendor_price(record.item_id)
            local profit = judge_stack(record.count, record.buyout_price, vendor, aux.account_data.sniper_vendor_profit)
            local old = profit and find_deal(key)
            if profit and (not old or old.deal_gone and not old.deal_bought) and (not validator or validator(record)) and (old or make_room(profit)) then
                if old then
                    tremove(deals, aux.key(deals, old))
                end
                record.deal_stack = true
                record.deal_key = key
                record.deal_item_key = record.item_search_key
                record.deal_scope = round_scope_id
                record.deal_reason = 'vendor'
                record.deal_vendor = vendor
                record.deal_profit = profit
                record.deal_read_at = GetTime()
                record.deal_found = time()
                record.row_pin = old and old.row_pin
                tinsert(deals, record)
                note_found()
                found = true
            end
        end
    end
    if found then
        deals_changed = true
        alert()
    end
end

function check_list(results, seen, validator, round_scope_id)
    local percent, min_profit = settings()
    local candidates, candidate_keys = {}, {}
    aux.wipe(versions)
    for i, result in ipairs(results) do
        local price = result.minPrice or 0
        if (result.totalQuantity or 0) > 0 and price > 0 then
            local key = scan.item_key_string(result.itemKey)
            seen[key] = price
            -- gear versions by item ID (a number, no work for the rest; review H-008, finding 8)
            if (result.itemKey.itemSuffix or 0) ~= 0 then
                local id = result.itemKey.itemID
                local entry = versions[id]
                if not entry then
                    versions[id] = result
                elseif entry.itemKey then
                    versions[id] = {entry, result}
                else
                    tinsert(entry, result)
                end
            end
            -- the selected deal is not opened while it can be bought, and not marked judged: the
            -- first round after it is let go opens it (H-010, finding 1)
            if not aux.account_data.sniper_ignored[key] and known[key] ~= price and key ~= selected_live_key() then
                -- 0.8: prices are kept per ending (info.price_key), the list's key is a version
                local price_key = info.item_key_price_key(result.itemKey)
                local usual, vendor, days
                if price_key and price_key ~= key and aux.account_data.sniper_ignored[price_key] then
                    -- ignored by name (another version of an ignored gear name)
                    known[key] = price
                elseif price_key then
                    usual, vendor, days = item_facts(price_key, result.itemKey.itemID)
                end
                if usual ~= nil or vendor ~= nil then
                    -- a possible deal counts as judged only once it is opened (check_item): a round
                    -- stopped by a click on a deal left the rest marked judged, never opened, so
                    -- those deals were missed until their price changed (found with the slow test
                    -- auction house)
                    local market = remembered_market(key, price_key, price)
                    if judge(price, usual, vendor, days, percent, min_profit, market) then
                        tinsert(candidates, result)
                        candidate_keys[#candidates] = price_key
                    elseif not (market and judge(price, usual, vendor, days, percent, min_profit)) then
                        -- review H-008, finding 5: an item refused only because of a remembered
                        -- market is judged again next round (that memory may be gone by then);
                        -- one refused against the usual price waits for its price to change
                        known[key] = price
                    end
                end
            end
        end
        -- by the clock (0.8.2.1, outside review R-07), every 200 items without one
        aux.coro_slice(i, 200)
    end
    -- each one is a request (and one per other version of a gear name): shown as "checking 12
    -- possible deals (3 done)" while it runs
    checking = {done = 0, total = #candidates, t0 = GetTime()}
    local round_reads = {}
    for i, result in ipairs(candidates) do
        if scan.is_throttled() then
            break
        end
        local key = scan.item_key_string(result.itemKey)
        -- selected while the round opened the ones before it
        if key ~= selected_live_key() then
            checking.name = result.gateway_record and result.gateway_record.name
            check_item(result.itemKey, key, result.minPrice, other_versions(result, candidate_keys[i]), round_reads, validator, round_scope_id)
        end
        checking.done = checking.done + 1
    end
    checking = nil
end

-- after a round: a deal whose item is gone from the list, or whose lowest price went up, sold.
-- If an item IS seen at a higher price, always mark it gone; when missing from a narrow round,
-- only mark deals from that scope (or all deals when watching Everything Common+) gone so narrowing
-- to Trade Goods does not falsely mark earlier Armor deals gone.
local function mark_gone(seen, round_scope_id)
    local was_gone = checked and checked.deal_gone
    local sees_all = not round_scope_id or round_scope_id == 'all:1'
    for _, deal in ipairs(deals) do
        local price = seen[deal.deal_key]
        if price then
            if price > ceil(deal.unit_buyout_price) then
                set_gone(deal)
            end
        elseif sees_all or not deal.deal_scope or deal.deal_scope == round_scope_id then
            set_gone(deal)
        end
    end
    -- the rounds go on while a trade good is selected: when it sold meanwhile, the buy bar says so
    -- at once instead of offering it (H-010, finding 1)
    if checked and checked.deal_gone and not was_gone and not buy_bar.busy() and not aux.bid_in_progress() then
        show_deal(checked)
    end
end

-- 0.8.2.1 (outside review, R-03): the day the items in known were judged on. The usual prices take
-- in the day that ended at midnight, so on a new day everything is judged again.
function M.forget_on_new_day(day)
    if day ~= judged_day then
        judged_day = day
        aux.wipe(known)
    end
end

function start_round()
    active = true
    next_round_at = nil
    local t0 = GetTime()
    -- one table for every round: a new one per round was 7000+ entries of garbage each time
    aux.wipe(seen_items)
    local seen = seen_items
    forget_on_new_day(history.today())
    local got_list
    local round_count = 0
    local queries, round_scope_id = scope_queries()
    local by_vendor = vendor_mode()
    if by_vendor and get_quality() <= 1 then
        -- a vendor pays for gray items too
        for _, query in ipairs(queries) do
            if query.blizzard_query.quality == 1 then query.blizzard_query.quality = nil end
        end
    end
    local p = {t0 = t0, page = 1, auctions = 0, read_pages = 0, query = 1, queries = #queries}
    progress = p
    found_round = 0
    scan.start{
        type = 'list',
        priority = scan.PRIORITY_WATCH,
        on_start_query = function(index)
            p.query, p.page, p.pages, p.total, p.query_pages = index, 1, nil, nil, 0
        end,
        on_walk = function(what, page, pages, total, records)
            note_walk(p, what, page, pages, total, records)
        end,
        quiet = true,
        -- 0.8.2.2 (FB-055, Tyler): common quality and up; 0.9 build 4 (FB-055): narrowable by
        -- category, minimum quality, or Search Favorite.
        queries = queries,
        on_rows = by_vendor and function(rows, query)
            check_vendor_rows(rows, seen, query and query.validator, round_scope_id)
        end or nil,
        on_item_list = function(results, query)
            got_list = true
            round_count = round_count + #results
            last_count = round_count
            if not by_vendor then
                check_list(results, seen, query and query.validator, round_scope_id)
            end
        end,
        on_complete = function(result)
            active = false
            checking = nil
            -- 0.8.2.1 (outside review, R-01 and R-02): only a round that got the whole item list says
            -- what is gone. A round the auction house did not answer has seen nothing, and marked
            -- every deal gone; they stayed gone, since an item is opened again only when its price
            -- changes. A list that arrived in part did the same to the deals past its end.
            local whole = got_list and not (result and (result.no_list or result.partial_list))
            if got_list then
                round = round + 1
                history_days_known = true
                last_seconds = GetTime() - t0
                rounds_total = rounds_total + 1
            end
            note_round_end(p, result)
            if whole then
                mark_gone(seen, round_scope_id)
            end
            next_round_at = GetTime() + ROUND_PAUSE
            deals_changed = true
        end,
        on_abort = function()
            active = false
            checking = nil
            next_round_at = running and GetTime() + ROUND_PAUSE or nil
        end,
    }
end

function M.start()
    refresh_history_days()
    checked_total, rounds_total = 0, 0
    found_round, found_total, found_at = 0, 0, nil
    problem = nil
    running = true
    next_round_at = GetTime()
    update_controls()
end

function M.stop()
    running = false
    next_round_at = nil
    if active then
        scan.abort()
    end
    active = false
    update_controls()
end

-- the settings changed: every item is judged again
function M.settings_changed()
    aux.wipe(known)
    aux.wipe(markets)
    update_deals()
end

function M.clear_deals()
    aux.wipe(deals)
    update_deals()
end

-- 0.8.2.1 (outside review, R-20): an item is ignored by its price key, which for gear is its name
-- with the ending. It was the auction house's version key, and one name can sit under several
-- versions with the same stats, so the other versions of an ignored staff kept showing. Entries
-- saved before (version keys) still count.
function M.ignore(record)
    if not record then return end
    local price_key = record.price_key or record.deal_key
    aux.account_data.sniper_ignored[price_key] = record.name
    for i = #deals, 1, -1 do
        if deals[i].deal_key == record.deal_key or (deals[i].price_key or deals[i].deal_key) == price_key then
            tremove(deals, i)
        end
    end
    update_deals()
end

function M.unignore_all()
    aux.wipe(aux.account_data.sniper_ignored)
    aux.wipe(known)
    update_deals()
end

function M.ignored_count()
    return aux.size(aux.account_data.sniper_ignored)
end

-- The deals shown: those that pass the current settings, gone ones too (a 1c find from a looser
-- setting no longer clutters the list once the profit is set back to 5s)
function M.shown_deals()
    local shown = {}
    for _, deal in ipairs(deals) do
        if judge_record(deal) then
            tinsert(shown, deal)
        end
    end
    return shown
end

-- Whether a redraw now would move the row under the mouse: rows moved under the cursor while Tyler
-- tried to pick one (0.4.1), so the table waited while the mouse was over its rows. The rows only,
-- not the buy bar under them (H-010, finding 3). While a deal is selected, it and the rows above it
-- stay in place (pin_rows), so the mouse may rest there: Tyler, 0.8.2 build 7, "I can hear sounds
-- like new entries should be popping up but they dont show up until I unselect" (the mouse stays on
-- the row just clicked). A row below the selected one can still move, and waits.
-- 0.10.0.1 (FB-082, user_vtclfg65t6y8kk7p): only pause table redraws when the mouse is actually
-- over a visible deal row that could shift under the cursor. Previously `not checked` returned true
-- for the entire `frame.listing.list` box, so hovering an empty table or empty space below rows
-- hid newly found deals until the player moved the mouse out or switched tabs.
function M.mouse_on_moving_row()
    if not frame.listing.list:IsMouseOver() then
        return false
    end
    for _, row in pairs(listing.rows) do
        if row.record and row:IsVisible() and row:IsMouseOver() then
            return not (checked and row.record.row_pin)
        end
    end
    return false -- empty table, the header, or the empty space under the rows
end

-- every frame while the tab is shown
function M.update()
    -- the Sniper owns the request limit while its tab is open: a search still running elsewhere stops
    if running and (buy_bar.busy() or aux.bid_in_progress() or refreshing or holding()) then
        -- a purchase talks to the auction house too: the round stops, and the next one waits until
        -- the purchase is done; a selected gear deal holds them too (holding, above)
        if active then
            scan.abort()
        end
        next_round_at = GetTime() + ROUND_PAUSE
    elseif running and not active and next_round_at and GetTime() >= next_round_at then
        if scan.is_full_scan() then
            -- 0.8.2 (FB-037): a round would stop the Full scan; the next try is a pause later
            next_round_at = GetTime() + ROUND_PAUSE
        else
            start_round()
        end
    end
    if GetTime() >= (next_controls or 0) then
        next_controls = GetTime() + .2
        update_controls()
    end
    if GetTime() >= (next_progress or 0) then
        next_progress = GetTime() + .5
        update_progress()
    end
    update_selection()
    -- deals found during a round show up at once, at most twice a second, but never move the row
    -- under the mouse (mouse_on_moving_row)
    if deals_changed and GetTime() >= (next_deals or 0) and not mouse_on_moving_row() then
        next_deals = GetTime() + .5
        deals_changed = false
        update_deals()
    end
    -- "found 20s ago" keeps counting
    if GetTime() >= (next_refresh or 0) then
        next_refresh = GetTime() + 1
        listing:UpdateRows()
    end
end

function aux.event.CLOSE()
    running = false
    active = false
    next_round_at = nil
    -- review H-008, finding 5: markets read are for this visit only
    aux.wipe(markets)
end

function tab.OPEN()
    refresh_history_days()
    frame:Show()
    buy_bar.attach(frame.listing)
    if running and not active then
        next_round_at = GetTime()
    end
    update_deals()
    update_controls()
end

function tab.CLOSE()
    -- held: the rounds carry on when the tab is open again
    if active or refreshing then
        scan.abort()
    end
    refreshing = nil
    active = false
    next_round_at = nil
    listing:SetSelectedRecord()
    buy_bar.attach_default()
    frame:Hide()
end

-- one step of the round: a page is asked for, answered, or its items are read. While possible deals are
-- checked (checking), the pages are those of single items and only the answer times count.
function note_walk(p, what, page, pages, total, records)
    local now = GetTime()
    if what == 'ask' then
        p.asked_at, p.answered_at = now, nil
        if not checking then
            p.page = page
        end
        return
    elseif what == 'answer' then
        local seconds = now - (p.asked_at or now)
        answers.count, answers.seconds = answers.count + 1, answers.seconds + seconds
        answers.slowest = max(answers.slowest, seconds)
        p.answered_at = now
        if not checking then
            p.pages, p.total = pages, total
        end
        return
    end
    p.asked_at, p.answered_at = nil, nil
    if checking then
        return
    end
    p.read_pages, p.query_pages = p.read_pages + 1, page
    p.auctions = p.auctions + #records
    checked_total = checked_total + #records
    p.list_seconds = now - p.t0
    -- the items of the page just read: the first name and how many others
    local seen, others = {}, -1
    p.name = nil
    for _, record in ipairs(records) do
        local key = record.price_key or record.item_key
        if not seen[key] then
            seen[key] = true
            others = others + 1
            p.name = p.name or record.name
        end
    end
    p.others = max(0, others)
end

local PROBLEMS = {
    {'^no complete', 'the server stopped answering'},
    {'^previous request', 'the server still owes an earlier answer; log out and in if this stays'},
    {'^server busy', 'the server was busy'},
    {'^listing set changed', 'the listings changed while they were read, or an item was not loaded'},
}

function note_round_end(p, result)
    p.ended, p.asked_at, p.answered_at = true, nil, nil
    problem = nil
    local incomplete = result and (result.no_list or result.partial_list)
    local at_end = p.query == p.queries and p.pages and p.query_pages == p.pages
    if incomplete then
        local text = tostring(result.problem or 'part of the list is missing')
        for _, entry in ipairs(PROBLEMS) do
            if strfind(text, entry[1]) then
                text = entry[2]
                break
            end
        end
        -- on a busy auction house the listings change during nearly every long round: no warning
        problem = {text = text, page = p.page, pages = p.pages, at_end = at_end, minor = strfind(tostring(result.problem), '^listing set changed') and true}
    end
    if (not incomplete or problem.minor) and at_end then
        timed = {seconds = GetTime() - p.t0, list_seconds = p.list_seconds, pages = p.read_pages, auctions = p.auctions}
    end
end

local function number(n)
    local text = tostring(floor(n))
    while true do
        local changed
        text, changed = gsub(text, '^(%d+)(%d%d%d)', '%1,%2')
        if changed == 0 then return text end
    end
end

local function duration(seconds)
    seconds = max(1, ceil(seconds))
    if seconds < 60 then
        return seconds .. 's'
    end
    return floor(seconds / 60) .. 'm ' .. format('%02ds', seconds % 60)
end

-- auctions per second of the round while its list is read; a wait makes it fall
local function rate(p)
    local seconds = (checking or p.ended) and p.list_seconds or GetTime() - p.t0
    if p.auctions > 0 and seconds and seconds >= 1 then
        return p.auctions / seconds
    end
end

-- seconds until this round is done, by the speed of its own pages (or the last round's at first); nil
-- before one round was timed
function M.seconds_left()
    local p = progress
    if not active or not timed or not p then
        return
    end
    local last_checks = max(0, timed.seconds - timed.list_seconds)
    if checking then
        if checking.done > 0 then
            return (GetTime() - checking.t0) / checking.done * (checking.total - checking.done)
        end
        return last_checks
    end
    local pages = p.queries > 1 and max(timed.pages, p.read_pages) or p.pages or timed.pages
    local per_page = p.read_pages >= 3 and p.list_seconds / p.read_pages or timed.list_seconds / timed.pages
    return max(0, pages - p.read_pages) * per_page + last_checks
end

-- how long the server has kept the round waiting beyond the usual, and for what; nil when it has not
function M.stalled()
    local p = progress
    local since = active and p and (p.answered_at or p.asked_at)
    if not since then
        return
    end
    local seconds = GetTime() - since
    local usual = answers.count > 0 and answers.seconds / answers.count or 0
    if seconds >= max(SLOW_SECONDS, 3 * usual) then
        return seconds, p.answered_at and 'item names' or 'the server'
    end
end

local function page_text(page, pages)
    return 'page ' .. number(page) .. (pages and ' of ' .. number(pages) or '')
end

-- the first line next to Start / Stop: the state, and what it is looking at
function M.status()
    if not running then
        return 'Stopped', 'Start watches ' .. watch_summary() .. ' for deals'
    elseif buy_bar.busy() or aux.bid_in_progress() then
        return 'Paused', 'while you buy'
    elseif refreshing then
        return 'Paused', 'checking the selected deal...'
    elseif holding() then
        return 'Paused', 'while this item is selected; click it again to go on'
    elseif not active then
        if scan.is_full_scan() then
            return 'Paused', 'while the Full scan runs'
        end
        return 'Pausing', 'next round in ' .. duration((next_round_at or GetTime()) - GetTime())
    end
    local p = progress
    local seconds, what = stalled()
    if checking and checking.total > 0 then
        local text = (checking.name or 'possible deals') .. ' (' .. min(checking.done + 1, checking.total) .. ' of ' .. checking.total .. ')'
        if seconds then
            return 'Waiting', floor(seconds) .. 's for ' .. what .. ': ' .. text
        end
        return 'Checking', text
    end
    local where = page_text(p.page, p.pages) .. (p.queries > 1 and ', search ' .. p.query .. ' of ' .. p.queries or '')
    if seconds then
        return 'Waiting', floor(seconds) .. 's for ' .. what .. ': ' .. where
    end
    local read = p.name and '  ·  ' .. p.name .. (p.others > 0 and ' and ' .. p.others .. ' more' or '') or ''
    return 'Searching', where .. read
end

-- why the last round was cut short, until a round ends well; not for listings that only changed meanwhile
function M.problem_text()
    if problem and not problem.minor and running then
        return (problem.at_end and 'Last round was incomplete: ' or 'Last round stopped at ' .. page_text(problem.page, problem.pages) .. ': ') .. problem.text
    end
end

-- the second line: how far, how fast and how long
function M.progress_text()
    local p = progress
    local parts = {}
    if not running then
        if rounds_total > 0 or checked_total > 0 then
            tinsert(parts, 'Checked ' .. number(checked_total) .. ' auctions in ' .. rounds_total .. (rounds_total == 1 and ' round' or ' rounds'))
        end
    elseif p then
        tinsert(parts, 'Round ' .. (active and rounds_total + 1 or max(1, rounds_total)))
        local left = seconds_left()
        if left then
            tinsert(parts, 'about ' .. duration(left) .. ' left')
        elseif p.ended and last_seconds then
            tinsert(parts, 'took ' .. duration(last_seconds))
        end
        tinsert(parts, number(p.auctions) .. (p.total and p.queries == 1 and ' of ' .. number(p.total) or '') .. ' auctions')
        local speed = rate(p)
        if speed then
            tinsert(parts, number(max(1, speed)) .. '/s')
        end
        tinsert(parts, number(checked_total) .. ' in all')
    end
    return table.concat(parts, '  ·  ')
end

-- how full the bar is: only what was really read or checked
function M.progress_value()
    local p = progress
    if not running or not active or not p then
        return 0
    elseif checking and checking.total > 0 then
        return checking.done / checking.total
    elseif not p.pages then
        return (p.query - 1) / p.queries
    end
    return (p.query - 1 + (p.query_pages or 0) / p.pages) / p.queries
end

function M.found_text()
    if not running and rounds_total == 0 and found_total == 0 then
        return ''
    end
    return 'Found ' .. found_round .. ' this round, ' .. found_total .. ' since Start'
        .. (found_at and ', the last ' .. (GetTime() - found_at < 5 and 'just now' or duration(GetTime() - found_at) .. ' ago') or '')
end

function M.progress_details()
    local lines = {}
    if timed then
        tinsert(lines, 'Last full round: ' .. number(timed.auctions) .. ' auctions on ' .. number(timed.pages) .. (timed.pages == 1 and ' page' or ' pages') .. ' in ' .. duration(timed.seconds))
    else
        tinsert(lines, 'The time left shows once one full round was timed.')
    end
    if answers.count > 0 then
        tinsert(lines, format('Server answers: %.1fs on average, %.1fs at most', answers.seconds / answers.count, answers.slowest))
    end
    if problem then
        tinsert(lines, 'Last round: ' .. problem.text .. ' (' .. page_text(problem.page, problem.pages) .. ')')
    end
    tinsert(lines, 'The bar fills with the pages read. It stands still, gray, while the server is slow.')
    return table.concat(lines, '\n')
end

-- buying

refreshing = nil -- the gear deal being read again before it can be bought

-- Tyler, 0.4.1: gear deals could not be bought from the Sniper (the button did nothing), while gear
-- from the Search tab and trade goods from the Sniper could. Likely cause: the rounds search other
-- items between finding a deal and the click, and the auction house takes a purchase of an auction
-- from the latest search of its item. So a selected gear deal is read again first (one request),
-- the rounds hold while a gear deal is selected (holding, at the top), and the purchase itself stays
-- on the player's click.

local show_item_bar, show_commodity_bar

-- what a deal takes over from another auction of its item found at the shown price or lower
PRICE_FIELDS = {'auction_id', 'auction_count', 'count', 'gateway', 'buyout_price', 'unit_buyout_price', 'bid_price', 'unit_bid_price',
    'blizzard_bid', 'unit_blizzard_bid', 'start_price', 'high_bid', 'min_increment', 'raw_min_bid', 'raw_bid', 'raw_buyout',
    'high_bidder', 'owner', 'seller_count', 'duration', 'item_search_key'}

-- Read a deal's item again when it is selected; the buy bar offers it once that answer is in.
-- Gear: the same auction, or another one at the shown price or lower. Trade goods: the units that
-- are still a deal, at today's counts (4 of 5 trade good buys failed with "Internal auction error"
-- on deals found minutes earlier, Tyler, 0.4.1).
local function refresh_deal(record)
    local item_key = record.deal_item_key or record.item_search_key
    -- review H-008, finding 6: gear only when nothing else was searched since (see scan.last_read_is)
    local fresh = record.deal_read_at and GetTime() - record.deal_read_at <= FRESH_SECONDS
        and (record.commodity or scan.last_read_is(item_key))
    if not item_key or fresh then
        if record.commodity then show_commodity_bar(record) else show_item_bar(record) end
        return
    end
    if active then
        scan.abort()
    end
    refreshing = record
    buy_bar.show_note(record.name, record.commodity and 'Checking what is left...' or 'Checking the auction...')
    local fresh = {}
    scan.start{
        type = 'list',
        quiet = true,
        no_view = true,
        queries = {{item_keys = {item_key}}},
        on_auction = function(auction)
            if not auction.own and auction.buyout_price > 0 then
                tinsert(fresh, auction)
            end
        end,
        on_complete = function(result)
            if refreshing ~= record then return end
            refreshing = nil
            if record.commodity then
                local tiers = {}
                local market = market_now(fresh)
                for _, tier in ipairs(fresh) do
                    if judge_record(tier, market) then
                        tinsert(tiers, tier)
                    end
                end
                sort(tiers, function(a, b) return a.unit_buyout_price < b.unit_buyout_price end)
                if tiers[1] then
                    record.deal_tiers = tiers
                    if checked == record then
                        show_commodity_bar(record)
                    end
                    return
                end
            else
                -- the same auction, or another one at the shown price or lower (never more than shown)
                local found
                for _, auction in ipairs(fresh) do
                    if auction.auction_id == record.auction_id then
                        found = auction
                        break
                    elseif not record.deal_stack and not found and ceil(auction.unit_buyout_price) <= ceil(record.unit_buyout_price) then
                        found = auction
                    end
                end
                if found then
                    -- 0.8.2.1 (outside review, R-14): the deal takes on the auction found, prices
                    -- included. Only its auction ID was taken, so when the one found was cheaper,
                    -- Buy sent the old, higher buyout with the new ID: more than that auction asks.
                    -- The button now shows and sends exactly what the auction found costs.
                    if found.auction_id ~= record.auction_id then
                        for _, field in ipairs(PRICE_FIELDS) do
                            record[field] = found[field]
                        end
                        info.signatures(record)
                        -- the profit and the percent shown belong to the new price
                        local reason, profit, pct = judge_record(record)
                        if reason then
                            record.deal_reason, record.deal_profit, record.deal_percent = reason, profit, pct
                        end
                        deals_changed = true
                    end
                    if checked == record then
                        show_item_bar(record)
                    end
                    return
                end
            end
            -- 0.9: a timed-out or throttled read did not prove the deal sold; leave it clickable
            if not scan.saw_everything(result) then
                if checked == record then
                    buy_bar.show_note(record.name, 'The auction house did not answer in time. Click the row to try again.', aux.color.red)
                end
                return
            end
            set_gone(record)
            if checked == record then
                buy_bar.show_note(record.name, 'Sold before you could buy it', aux.color.red)
            end
        end,
        on_abort = function()
            if refreshing == record then
                refreshing = nil
            end
        end,
    }
end

local keep_bought_message

function show_deal(record)
    if record.deal_gone then
        buy_bar.show_note(record.name, record.deal_bought and 'Bought' or 'Gone: sold or relisted')
    else
        refresh_deal(record)
    end
end

function show_commodity_bar(record)
        local item_info = info.item(record.item_id)
        buy_bar.show_commodity{
            item_id = record.item_id,
            name = record.name,
            texture = record.texture,
            quality = record.quality,
            max_stack = item_info and item_info.max_stack or 1,
            -- the bar starts at the deal's units, not at 1 as on the Search tab (0.8.2.2)
            whole_deal = true,
            tiers = function() return record.deal_gone and {} or record.deal_tiers or {record} end,
            on_success = function(n)
                -- the cheapest units went first; check the item again in the next round
                known[record.deal_key] = nil
                local left, rest = n, {}
                for _, tier in ipairs(record.deal_tiers or {}) do
                    local taken = min(left, tier.count)
                    left = left - taken
                    if taken < tier.count then
                        info.set_commodity_count(tier, tier.count - taken)
                        tinsert(rest, tier)
                    end
                end
                record.deal_tiers = rest
                if not rest[1] or ceil(rest[1].unit_buyout_price) > ceil(record.unit_buyout_price) then
                    -- the deal's own price is bought up: the rounds go on
                    record.deal_bought = true
                    set_gone(record)
                    if checked == record then
                        keep_bought_message = true
                        listing:SetSelectedRecord()
                    end
                end
                update_deals()
            end,
            on_refresh = function()
                known[record.deal_key] = nil
                set_gone(record)
                update_deals()
            end,
        }
end

function show_item_bar(record)
        buy_bar.show_item{
            record = record,
            name = record.name,
            texture = record.texture,
            quality = record.quality,
            own = false,
            busy = function()
                return record.deal_gone or record.deal_bought or aux.bid_in_progress() or refreshing ~= nil
            end,
            on_buy = function(on_bought)
                aux.place_bid(record.auction_id, record.buyout_price, function()
                    do (on_bought or pass)() end
                    -- the next one at this price has a new auction ID: the next round finds it
                    record.deal_bought = true
                    known[record.deal_key] = nil
                    set_gone(record)
                    update_deals()
                    -- bought: the rounds go on, without wiping the green "Bought ..." message
                    if checked == record then
                        keep_bought_message = true
                        listing:SetSelectedRecord()
                    end
                end, function(error)
                    set_gone(record)
                    update_deals()
                    if error == 'timeout' then
                        buy_bar.show_message('No answer from the auction house yet', 'It may still go through: check your mail before buying again', aux.color.red)
                    end
                end, {item_key = record.price_key or record.item_key, quantity = record.count or 1})
            end,
            on_bid = function()
                aux.place_bid(record.auction_id, record.bid_price, function()
                    known[record.deal_key] = nil
                    set_gone(record)
                    update_deals()
                end)
            end,
        }
end

-- a click on the deal that is already selected lets it go, and the rounds go on
function M.click_deal(record)
    if record and record == checked then
        listing:SetSelectedRecord()
    end
end

-- 0.10.0.1 (FB-083, user_vtclfg65t6y8kk7p): Alt-click shortcut on the active selected Sniper deal
-- (when /aux action shortcuts is enabled), matching Search, Auctions, and Bids. Guards on
-- record == checked so Alt-clicking an unselected row selects and loads it into the buy bar first
-- rather than acting on a previous selection.
function M.alt_click_deal(record, button)
    if not record or record ~= checked then
        return
    end
    if button == 'LeftButton' then
        buy_bar.primary_click()
    elseif button == 'RightButton' then
        buy_bar.bid_click()
    end
end

-- 0.8.2 build 7 (H-010, finding 3): the rounds go on while a deal is selected, so new deals and
-- sold ones change the table. The selected row and every row above it keep their places (row_pin:
-- 1, 2, ..., whatever the table is sorted by; a row above that sells dims where it is), and new
-- deals go in below it. When it is let go, the table sorts as usual again.
local function pin_rows(record)
    for _, deal in ipairs(deals) do
        deal.row_pin = nil
    end
    if not record then
        return
    end
    for i, row in ipairs(listing.rowInfo or empty) do
        local shown = row.children[1].record
        shown.row_pin = i
        if shown == record then
            return
        end
    end
end

function update_selection()
    local selection = listing:GetSelection()
    if selection and selection.record ~= checked then
        keep_bought_message = nil
        checked = selection.record
        pin_rows(checked)
        show_deal(checked)
    elseif not selection and checked then
        checked = nil
        pin_rows()
        deals_changed = true
        if keep_bought_message then
            keep_bought_message = nil
            buy_bar.clear_keeping_message()
        else
            buy_bar.clear()
        end
    end
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- /aux memory detail: what the Sniper keeps
function M.memory_counts()
    return count(known), count(seen_items), #deals, count(markets) + count(scan_markets)
end
