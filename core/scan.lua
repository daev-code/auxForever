select(2, ...) 'aux.core.scan'

-- Forever: rewritten for the modern auction house (C_AuctionHouse).
--
-- Classic aux paged through results 50 auctions at a time. The modern auction house works in two steps:
--   1. a browse query returns one row per distinct item ("item key") matching the search
--   2. a search query per item key returns the individual auctions (or, for commodities, price tiers)
-- aux's scan callbacks are kept, with one "page" now meaning one item key. A full scan ("get_all")
-- uses C_AuctionHouse.ReplicateItems, which the server allows once every 15 minutes.

local aux = require 'aux'
local info = require 'aux.util.info'
local history = require 'aux.core.history'
local legacy_scan = require 'aux.core.legacy_scan'
local gateway = require 'aux.core.gateway'

M.REPLICATE_COOLDOWN = 15 * 60
-- 0.8.2 (FB-037, FB-027): how long a Full scan waits for the server's first answer. It was 2 minutes;
-- since Forever launched a player saw the list take more than 5 minutes to arrive, so the scan gave
-- up before the server answered ("i cant scan today", deep_structure).
M.REPLICATE_WAIT = 10 * 60
-- 0.9: Forever's AH throttle can freeze (IsThrottledMessageSystemReady stuck false, Seen 2026-11-20).
-- Give up after THROTTLE_TIMEOUT seconds with a clear message instead of hanging forever.
M.THROTTLE_TIMEOUT = 10
M.THROTTLE_TEXT = 'Auction request did not complete while the native throttle was busy. Try Blizzard UI; if it also fails, log out to character selection and back in. /aux throttle shows the current state.'

-- 0.9: scan priority so background/watch scans never kill an explicit user action or Full scan.
M.PRIORITY_BACKGROUND = 1 -- auto Full scan, background row refill
M.PRIORITY_WATCH = 2      -- Sniper rounds, Live auto-refreshes
M.PRIORITY_USER = 3       -- explicit Search, Post, Auctions, Buy refresh (default)

local TIMEOUT = 20

local state

-- auxForever: search timing log (/aux debug). While it is on, each search records where its time
-- goes and prints a summary when it ends, so slow searches can be measured instead of guessed.
local timing

local function timing_add(field, amount)
    if timing then
        timing[field] = timing[field] + (amount or 1)
    end
end

local function format_seconds(seconds)
    if seconds >= 60 then
        return format('%dm %02ds', floor(seconds / 60), floor(seconds % 60))
    end
    return format('%.1fs', seconds)
end

-- the summary lines for a finished (or stopped) search
function M.timing_report(t, total, stopped)
    local lines = {}
    local head = 'Search timing' .. (stopped and ' (stopped)' or '') .. ': ' .. format_seconds(total)
    if t.items > 0 then
        head = head .. format(' for %d %s, %.2fs each', t.items, t.items == 1 and 'item' or 'items', total / t.items)
    end
    tinsert(lines, head)
    local other = max(0, total - t.browse - t.answer - t.throttle - t.item_data)
    tinsert(lines, format('Waiting: item list %s, server answers %s, throttle %s, item data %s, other %s',
        format_seconds(t.browse), format_seconds(t.answer), format_seconds(t.throttle), format_seconds(t.item_data), format_seconds(other)))
    tinsert(lines, format('Answers: %d on time, %d after the 1s fallback, %d timed out (20s each), %d dropped and resent',
        t.event, t.cached, t.timeout, t.dropped))
    -- 0.8.2.1 build 2 (outside review, R-05): the game has an event of its own for "results arrived"
    -- (AUCTION_HOUSE_NEW_RESULTS_RECEIVED, made for addons: Code, Blizzard's documentation, build
    -- 70888; not seen in game). aux does not act on it yet. Counted here so that one /aux debug
    -- line says whether it also comes for the answers aux takes after its 1 second wait; if it
    -- does, aux can wait for it instead of guessing.
    if (t.requests or 0) > 0 then
        tinsert(lines, format('The game announced %d of %d answers itself, %d of the %d taken after the 1s fallback',
            t.signal or 0, t.requests, t.cached_signal or 0, t.cached))
    end
    if #t.slow > 0 then
        sort(t.slow, function(a, b) return a.seconds > b.seconds end)
        local parts = {}
        for i = 1, min(3, #t.slow) do
            tinsert(parts, format('%s %s', t.slow[i].name, format_seconds(t.slow[i].seconds)))
        end
        tinsert(lines, 'Slowest: ' .. table.concat(parts, ', '))
    end
    return lines
end

-- 0.8.2 (FB-027): the chat line when a Full scan ends, with how long it took and how much of that was
-- the auction house's answer, so slow scans can be measured in game without /aux debug. nil when
-- the scan got no answer (it printed why already).
function M.full_scan_summary(result, recorded)
    local full = result and result.full
    if not full or full.failed then
        return
    end
    local total = (full.server or 0) + (full.arriving or 0) + (full.reading or 0) + (full.items or 0)
    return format('Full scan complete: %d auctions recorded in %s (the auction house took %s to answer, %s to send the list; reading took %s).',
        recorded or full.auctions or 0, format_seconds(total), format_seconds(full.server or 0), format_seconds(full.arriving or 0),
        format_seconds((full.reading or 0) + (full.items or 0)))
end

function M.new_timing()
    return {t0 = GetTime(), items = 0, event = 0, cached = 0, timeout = 0, dropped = 0,
        browse = 0, answer = 0, throttle = 0, item_data = 0, slow = {}, requests = 0, signal = 0, cached_signal = 0}
end

local function timing_finish(stopped)
    if timing then
        for _, line in ipairs(timing_report(timing, GetTime() - timing.t0, stopped)) do
            aux.print(line)
        end
        timing = nil
    end
end

local SORTS = {
    {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
    {sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false},
}

local SEARCH_SORTS = {
    {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
}

local QUALITY_FILTERS = {
    [0] = Enum.AuctionHouseFilter.PoorQuality,
    Enum.AuctionHouseFilter.CommonQuality,
    Enum.AuctionHouseFilter.UncommonQuality,
    Enum.AuctionHouseFilter.RareQuality,
    Enum.AuctionHouseFilter.EpicQuality,
    Enum.AuctionHouseFilter.LegendaryQuality,
}

function aux.event.CLOSE()
	abort()
end

function M.is_scanning()
    return state ~= nil
end

function M.is_throttled()
    return state ~= nil and state.result ~= nil and state.result.throttled == true
end

-- 0.8.2 build 3 (review H-008, finding 2): code that wants every item's prices from a Full scan (the
-- Sniper) registers f(at, key, flat): at is the same for every item of one scan, flat the unit prices
-- and units as history.market_price takes them
local view_handlers = {}
function M.on_full_scan_view(f)
    tinsert(view_handlers, f)
end

-- 0.8.2 (FB-037): a Full scan is running. Since launch the server can take minutes to answer one,
-- so scans that start by themselves (Sniper rounds, the Auctions tab's price check) wait for it
-- instead of stopping it.
function M.is_full_scan()
    return state ~= nil and state.params.get_all == true
end

function M.owner_auctions()
    local auctions = {}
    for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
        local owned = C_AuctionHouse.GetOwnedAuctionInfo(i)
        local record = owned and info.owned_record(owned)
        if record then
            auctions[i] = record
        end
    end
    return pairs(auctions)
end

function M.bidder_auctions()
    local auctions = {}
    for i = 1, C_AuctionHouse.GetNumBids() do
        local bid = C_AuctionHouse.GetBidInfo(i)
        local record = bid and info.bid_record(bid)
        if record then
            auctions[i] = record
        end
    end
    return pairs(auctions)
end

function M.start(params)
    local priority = params.priority or PRIORITY_USER
    if state then
        -- 0.9: a lower-priority scan (background refill, Sniper/Live round) never kills a running
        -- higher-priority scan (explicit user search, Post, Buy refresh, or Full scan).
        if priority < (state.priority or PRIORITY_USER) then
            do (params.on_abort or pass)() end
            return false
        end
        -- 0.8.2 (FB-037): a Full scan stopped before it finished leaves its prices incomplete, and the
        -- game still counts it; say so instead of losing it without a word
        if state.params.get_all and not params.get_all then
            aux.print('Full scan stopped by a new search before it finished, so its prices are incomplete. Run it again when the Full scan button lights up.')
        end
        abort()
    end
    do (params.on_scan_start or pass)() end
    local scan_state
    aux.coro_thread(function()
        state = {
            id = aux.coro_id(),
            params = params,
            priority = priority,
            listener_ids = {},
            views = {}, -- price key -> unit prices and counts seen so far in this scan
        }
        scan_state = state
        -- background scans (Sniper rounds, the Auctions tab's price check) set quiet: no chat lines
        timing = aux.account_data.debug_timing and not params.quiet and new_timing() or nil
        scan()
    end, function(message)
        -- an error stopped the scan: end it as if stopped, so nothing waits for it forever
        if state and state == scan_state then
            gateway.abandon(state.id)
            for id in pairs(state.listener_ids) do
                aux.kill_listener(id)
            end
            local on_abort = state.params.on_abort
            state = nil
            timing = nil
            aux.print('The search stopped because of an error: ' .. tostring(message))
            do (on_abort or pass)() end
        end
    end)
    return true
end

function M.abort()
    if state then
        gateway.abandon(state.id)
        if state.params.get_all and not state.replicate_answered and state.prev_replicate_time ~= nil then
            aux.account_data.replicate_time = state.prev_replicate_time
        end
        aux.coro_kill(state.id)
        for id in pairs(state.listener_ids) do
            aux.kill_listener(id)
        end
        local on_abort = state.params.on_abort
        state = nil
        timing_finish(true)
        do (on_abort or pass)() end
    end
end

-- What a finished scan hands to on_complete (outside review 2026-11-10, R-01 and R-02): how it went,
-- so the caller does not take part of the auction house for all of it.
--   no_list       an item list was asked for and the auction house did not answer
--   partial_list  an item list arrived only in part (a request for more of it failed)
--   unread        how many single items could not be read (nil: none)
--   throttled     the auction house throttle froze before a request could be sent
--   full          the Full scan's timings (replicate)
function complete()
    local on_complete = state.params.on_complete
    local unread, quiet, result = state.unread, state.params.quiet, state.result or {}
    result.unread = unread
    state = nil
    timing_finish()
    if not quiet then
        if result.throttled then
            aux.print(THROTTLE_TEXT)
        else
            if result.partial_list then
                aux.print(PARTIAL_LIST_TEXT)
            end
            if unread then
                aux.print(unread_text(unread))
            end
        end
    end
    do (on_complete or pass)(result) end
end

M.PARTIAL_LIST_TEXT = 'The auction house sent only part of the item list (it was slow to answer), so some items are missing. Search again (on the Post tab: Refresh) to read them all.'

-- whether a finished scan saw everything it asked for (result: what on_complete is handed)
function M.saw_everything(result)
    return not (result and (result.no_list or result.partial_list or result.unread or result.throttled))
end

-- an item list that did not arrive, or only in part, is noted on the scan's result
local function note_list(results, whole)
    state.result = state.result or {}
    if not results then
        state.result.no_list = true
        -- quiet scans (Sniper rounds, the Auctions tab's check) say nothing in chat
        if not state.params.quiet and not state.result.throttled then
            aux.print('the auction house did not respond to the search')
        end
    elseif not whole then
        state.result.partial_list = true
    end
end

-- auxForever (0.7.1, FB-014): an item the search could not read (the auction house did not
-- answer, or the game had not loaded the item in time) used to be skipped without a word, so a
-- search could miss items Blizzard's window shows. Now the search says so when it ends.
function note_unread()
    if state then
        state.unread = (state.unread or 0) + 1
    end
end

function M.unread_text(count)
    return format('%d %s could not be read in time (the auction house or the game was slow to answer). Search again to include %s.',
        count, count == 1 and 'item' or 'items', count == 1 and 'it' or 'them')
end

function get_query()
	return state.params.queries[state.query_index]
end

-- A callback may abort the scan (or start a new one). The aborted coroutine is killed at its next
-- yield, so yield right away instead of touching the state again.
function check_aborted(scan_state)
    if state ~= scan_state then
        aux.coro_wait()
    end
end

-- Starts listening for any of the given events before a request is sent; the returned
-- function waits until one arrives (and passes the optional predicate), the optional stop
-- function returns true, or the timeout runs out.
function listen(events, predicate)
    local received
    local ids = {}
    for _, event in ipairs(events) do
        local id = aux.event_listener(event, function(...)
            if not received and (not predicate or predicate(...)) then
                received = event
            end
        end)
        ids[id] = true
        state.listener_ids[id] = true
    end
    return function(timeout, stop)
        local t0 = GetTime()
        while not received and GetTime() - t0 < (timeout or TIMEOUT) and not (stop and stop(GetTime() - t0)) do
            aux.coro_wait()
        end
        for id in pairs(ids) do
            aux.kill_listener(id)
            state.listener_ids[id] = nil
        end
        return received
    end
end

-- Sends a request and waits for its answer; returns the event that answered it (or true when
-- cached results were used). A request the throttle system drops is sent again. The client does
-- not always fire the results event again for results it already holds, so if no event arrives
-- within a second but cached() reports results, those are used.
local requests_sent = 0

function request(send, events, match, cached)
    for _ = 1, 3 do
        requests_sent = requests_sent + 1
        local t_throttle = GetTime()
        local ready = wait_throttle()
        timing_add('throttle', GetTime() - t_throttle)
        -- Blizzard submits read queries through the native queue. If its readiness
        -- flag is stuck, allow one queued attempt for this manual read only.
        -- No background, purchase, post, cancel or replicate request uses this fallback.
        local queued = not ready
        if queued then
            if state.priority ~= PRIORITY_USER or state.params.quiet or state.params.get_all then
                state.result = state.result or {}
                state.result.throttled = true
                return false
            end
            if not state.queue_notice then
                aux.print('Throttle still busy; submitting one read request to the native queue and waiting for fresh results.')
                state.queue_notice = true
            end
        end
        local t_answer = GetTime()
        local dropped
        local drop_id = aux.event_listener('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', function()
            dropped = true
        end)
        state.listener_ids[drop_id] = true
        -- only counted, and only while the timing log is on (see timing_report)
        local signalled, signal_id
        if timing then
            signal_id = aux.event_listener('AUCTION_HOUSE_NEW_RESULTS_RECEIVED', function()
                signalled = true
            end)
            state.listener_ids[signal_id] = true
        end
        local wait = listen(events, match)
        send()
        local received = wait(TIMEOUT, function(elapsed)
            return dropped or (not queued and cached and elapsed > 1 and cached())
        end)
        aux.kill_listener(drop_id)
        state.listener_ids[drop_id] = nil
        if signal_id then
            aux.kill_listener(signal_id)
            state.listener_ids[signal_id] = nil
        end
        timing_add('answer', GetTime() - t_answer)
        timing_add('requests')
        if signalled then
            timing_add('signal')
        end
        if received and not (queued and dropped) then
            timing_add('event')
            return received
        elseif queued then
            timing_add(dropped and 'dropped' or 'timeout')
            state.result = state.result or {}
            state.result.throttled = true
            return false -- never resend an unanswered queued request
        elseif not dropped then
            local from_cache = cached and cached() or false
            timing_add(from_cache and 'cached' or 'timeout')
            if from_cache and signalled then
                timing_add('cached_signal')
            end
            return from_cache
        end
        timing_add('dropped')
    end
    return false
end

-- Baseline QueryAuctionItems waits for its list-update event, then retries when
-- the server did not answer. Use matching native events, not a cached page.
-- Bound the resend to one retry so a dead server cannot hang the UI forever.
local function initial_request(send, events, match, cached)
    if not state.legacy_paging then
        return request(send, events, match, cached)
    end
    local answered = request(send, events, match)
    if not answered and not (state.result and state.result.throttled) then
        answered = request(send, events, match)
    end
    return answered
end

function wait_throttle()
    local t0 = GetTime()
    while not C_AuctionHouse.IsThrottledMessageSystemReady() do
        if GetTime() - t0 >= THROTTLE_TIMEOUT then
            return false
        end
        aux.coro_wait()
    end
    return true
end

function wait_item(item_id)
    if C_Item.IsItemDataCachedByID(item_id) then
        return true
    end
    info.request_item(item_id)
    local t0 = GetTime()
    while not C_Item.IsItemDataCachedByID(item_id) and GetTime() - t0 < 3 do
        aux.coro_wait()
    end
    timing_add('item_data', GetTime() - t0)
    return C_Item.IsItemDataCachedByID(item_id)
end

function same_item_key(a, b)
    return a and b
        and a.itemID == b.itemID
        and (a.itemLevel or 0) == (b.itemLevel or 0)
        and (a.itemSuffix or 0) == (b.itemSuffix or 0)
        and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

function item_key_info(item_key)
    local key_info = C_AuctionHouse.GetItemKeyInfo(item_key)
    if not key_info then
        local t0 = GetTime()
        listen({'ITEM_KEY_ITEM_INFO_RECEIVED'}, function(item_id) return item_id == item_key.itemID end)(3)
        timing_add('item_data', GetTime() - t0)
        key_info = C_AuctionHouse.GetItemKeyInfo(item_key)
    end
    return key_info
end

function category_filters(blizzard_query)
    if not AuctionCategories or not blizzard_query.class then
        return {}
    end
    local category = AuctionCategories[blizzard_query.class]
    if category and blizzard_query.subclass then
        category = category.subCategories and category.subCategories[blizzard_query.subclass]
        if category and blizzard_query.slot then
            category = category.subCategories and category.subCategories[blizzard_query.slot]
        end
    end
    return category and category.filters or {}, category and category.implicitFilter
end

function browse_query(blizzard_query)
    local filters = {}
    for quality = blizzard_query.quality or 0, 5 do
        tinsert(filters, QUALITY_FILTERS[quality])
    end
    if blizzard_query.usable then
        tinsert(filters, Enum.AuctionHouseFilter.UsableOnly)
    end
    -- as in Classic aux, exact matching is not used for weapons and armor because of random suffixes
    if blizzard_query.exact and blizzard_query.class ~= 1 and blizzard_query.class ~= 2 then
        tinsert(filters, Enum.AuctionHouseFilter.ExactMatch)
    end
    local item_class_filters, implicit_filter = category_filters(blizzard_query)
    if implicit_filter then
        tinsert(filters, implicit_filter)
    end
    return {
        searchString = blizzard_query.name or '',
        minLevel = blizzard_query.min_level or 0,
        maxLevel = blizzard_query.max_level or 0,
        filters = filters,
        itemClassFilters = item_class_filters,
        sorts = SORTS,
    }
end

-- auxForever: the item list of a query, one entry per item with only itemKey, totalQuantity,
-- minPrice and containsOwnerItem. Returns nil if the auction house did not answer, and as a second
-- value whether the whole list arrived: when a request for more of it fails, what came so far is
-- returned with false (it used to pass as the whole list, R-02).
-- 0.8.2 build 3 (review H-008, finding 6): the item key of the last item search sent (nil after an
-- item list). In 0.4.1 a gear deal could not be bought once other items had been searched after it
-- (Seen); the Sniper reads a gear deal again first unless its own search was the last one.
local last_read
function M.last_read_is(item_key)
    return same_item_key(last_read, item_key)
end

function browse_results(blizzard_query)
    local events = {'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED', 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED', 'AUCTION_HOUSE_BROWSE_FAILURE'}
    local query = browse_query(blizzard_query)
    last_read = nil
    local answer = initial_request(function() C_AuctionHouse.SendBrowseQuery(query) end, events)
    if not answer or answer == 'AUCTION_HOUSE_BROWSE_FAILURE' then
        return
    end
    local whole = true
    local stalled = 0
    while not C_AuctionHouse.HasFullBrowseResults() do
        local before = state.legacy_paging and #(C_AuctionHouse.GetBrowseResults() or empty) or nil
        answer = request(function() C_AuctionHouse.RequestMoreBrowseResults() end, events)
        if not answer or answer == 'AUCTION_HOUSE_BROWSE_FAILURE' then
            whole = false
            break
        end
        if before and not C_AuctionHouse.HasFullBrowseResults() then
            stalled = #(C_AuctionHouse.GetBrowseResults() or empty) <= before and stalled + 1 or 0
            if stalled >= 2 then whole = false; break end
        end
    end
    return C_AuctionHouse.GetBrowseResults(), whole
end

-- Returns the list of item keys matching the query, or nil if the auction house did not answer.
function browse(blizzard_query)
    local results = browse_results(blizzard_query)
    if not results then
        return
    end
    local item_keys = {}
    for _, result in ipairs(results) do
        tinsert(item_keys, result.itemKey)
    end
    return item_keys
end

-- auxForever: an item key as text, the same form as a record's item_key ("item:suffix")
function M.item_key_string(item_key)
    return item_key.itemID .. ':' .. (item_key.itemSuffix or 0)
end

-- the records of one item's rows, and how many rows could not be made because the game has not
-- loaded the item yet
local function read_rows(count, get, make)
    local records, missing = {}, 0
    for i = 1, count do
        local result = get(i)
        local record = result and make(result)
        if record then
            tinsert(records, record)
        elseif result then
            missing = missing + 1
        end
    end
    return records, missing
end

-- Returns the auction records for one item key, or nil if the auction house did not answer, and
-- whether every auction of the item was read (a failed request for more leaves the view incomplete:
-- auxForever 0.5, only complete views give a market price).
function search(item_key)
    local key_info = item_key_info(item_key)
    if not key_info then
        note_unread()
        return
    end
    last_read = item_key
    wait_item(item_key.itemID)

    local records, complete, rows = {}, true
    if key_info.isCommodity then
        local item_id = item_key.itemID
        local function match(id) return id == item_id end
        local events = {'COMMODITY_SEARCH_RESULTS_UPDATED', 'COMMODITY_SEARCH_RESULTS_ADDED'}
        local function cached()
            return C_AuctionHouse.HasFullCommoditySearchResults(item_id) or C_AuctionHouse.GetCommoditySearchResultsQuantity(item_id) > 0
        end
        if not initial_request(function() C_AuctionHouse.SendSearchQuery(item_key, SEARCH_SORTS, true) end, events, match, cached) then
            note_unread()
            return
        end
        local stalled = 0
        while not C_AuctionHouse.HasFullCommoditySearchResults(item_id) do
            local before = state.legacy_paging and C_AuctionHouse.GetNumCommoditySearchResults(item_id) or nil
            local quantity = before and C_AuctionHouse.GetCommoditySearchResultsQuantity(item_id)
            if not request(function() C_AuctionHouse.RequestMoreCommoditySearchResults(item_id) end, events, match) then
                complete = false
                break
            end
            if before and not C_AuctionHouse.HasFullCommoditySearchResults(item_id) then
                local progress = C_AuctionHouse.GetNumCommoditySearchResults(item_id) > before
                    or C_AuctionHouse.GetCommoditySearchResultsQuantity(item_id) > quantity
                stalled = progress and 0 or stalled + 1
                if stalled >= 2 then complete = false; break end
            end
        end
        rows = function()
            return read_rows(C_AuctionHouse.GetNumCommoditySearchResults(item_id), function(i)
                return C_AuctionHouse.GetCommoditySearchResultInfo(item_id, i)
            end, info.commodity_record)
        end
    else
        local function match(key) return same_item_key(key, item_key) end
        local events = {'ITEM_SEARCH_RESULTS_UPDATED', 'ITEM_SEARCH_RESULTS_ADDED'}
        local function cached()
            return C_AuctionHouse.HasSearchResults(item_key)
                and (C_AuctionHouse.HasFullItemSearchResults(item_key) or C_AuctionHouse.GetItemSearchResultsQuantity(item_key) > 0)
        end
        if not initial_request(function() C_AuctionHouse.SendSearchQuery(item_key, SEARCH_SORTS, true) end, events, match, cached) then
            note_unread()
            return
        end
        local stalled = 0
        while not C_AuctionHouse.HasFullItemSearchResults(item_key) do
            local before = state.legacy_paging and C_AuctionHouse.GetNumItemSearchResults(item_key) or nil
            local quantity = before and C_AuctionHouse.GetItemSearchResultsQuantity(item_key)
            if not request(function() C_AuctionHouse.RequestMoreItemSearchResults(item_key) end, events, match) then
                complete = false
                break
            end
            if before and not C_AuctionHouse.HasFullItemSearchResults(item_key) then
                local progress = C_AuctionHouse.GetNumItemSearchResults(item_key) > before
                    or C_AuctionHouse.GetItemSearchResultsQuantity(item_key) > quantity
                stalled = progress and 0 or stalled + 1
                if stalled >= 2 then complete = false; break end
            end
        end
        rows = function()
            return read_rows(C_AuctionHouse.GetNumItemSearchResults(item_key), function(i)
                return C_AuctionHouse.GetItemSearchResultInfo(item_key, i)
            end, info.item_search_record)
        end
    end
    local missing
    records, missing = rows()
    if missing > 0 then
        -- the game had not loaded the item yet (one it has never seen, on a busy server): wait up
        -- to 5 more seconds, reading the rows again twice a second
        info.request_item(item_key.itemID)
        local t0, next_try = GetTime(), GetTime() + .5
        while missing > 0 and GetTime() - t0 < 5 do
            aux.coro_wait()
            if GetTime() >= next_try then
                next_try = GetTime() + .5
                records, missing = rows()
            end
        end
        timing_add('item_data', GetTime() - t0)
    end
    if missing > 0 then
        note_unread()
        complete = false
    end
    return records, complete
end

-- auxForever (0.5): a complete view of one item is its market price for the day
-- 0.8 (review H-002, finding 1): one gear name can be listed under several versions, each read as a
-- search of its own. A scan adds up the views of one name (state.views), so the last version read
-- no longer replaces the others. A single version read on its own (a fast row opened, a Sniper
-- candidate) is not a complete look at gear with an ending, so it records only today's lowest.
local function has_ending(record)
    return record.price_key and record.price_key ~= record.item_id .. ':0'
end

local function record_view(records, complete, one_version)
    if not (complete and records and #records > 0) then
        return
    end
    if one_version and has_ending(records[1]) then
        return
    end
    history.record_view_of(records, state and state.views)
end

function process_auction(auction, page, total, collector)
    -- a fast mode row only knows the lowest price, which may be a bid: it is not price history
    if not auction.fast then
        aux.guard('price history', history.process_auction, auction)
        if collector then
            aux.guard('price history', history.collect, collector, auction)
        end
    end
    auction.page = page
    auction.blizzard_query = get_query().blizzard_query
    if not get_query().validator or get_query().validator(auction) then
        do (state.params.on_auction or pass)(auction, total) end
    end
end

function scan_item_keys(item_keys)
    local scan_state = state
    local blizzard_query = get_query().blizzard_query or empty
    local first_page = blizzard_query.first_page or 0
    local last_page = min(blizzard_query.last_page or math.huge, #item_keys - 1)
    -- 0.8 (review H-006, finding 3): the versions of one item add up to one price, written once the
    -- item's last version is in (an item ID whose versions are not all complete writes none)
    local left, held, partial = {}, {}, {}
    for page = first_page, last_page do
        local id = item_keys[page + 1].itemID
        left[id] = (left[id] or 0) + 1
    end
    for page = first_page, last_page do
        local t_item = GetTime()
        local item_id = item_keys[page + 1].itemID
        local records, complete = search(item_keys[page + 1])
        -- params.no_view: a read that is not a look at the whole item (the Sniper reading one version
        -- of a deal again before it is bought, review H-008) records no day price
        if complete and records and #records > 0 and not state.params.no_view then
            local key = history.record_view_of(records, state.views, true)
            if key then
                held[item_id] = held[item_id] or {}
                held[item_id][key] = true
            end
        elseif not complete then
            partial[item_id] = true
        end
        left[item_id] = left[item_id] - 1
        if left[item_id] == 0 and not partial[item_id] then
            for key in pairs(held[item_id] or empty) do
                history.write_view(state.views, key)
            end
        end
        if timing then
            timing.items = timing.items + 1
            local seconds = GetTime() - t_item
            if seconds > 1.5 then
                local key_info = C_AuctionHouse.GetItemKeyInfo(item_keys[page + 1])
                tinsert(timing.slow, {name = key_info and key_info.itemName or ('item ' .. item_keys[page + 1].itemID), seconds = seconds})
            end
        end
        do
            (state.params.on_page_loaded or pass)(
                page - first_page + 1,
                last_page - first_page + 1,
                max(0, #item_keys - 1),
                records and #records or 0
            )
        end
        check_aborted(scan_state)
        for _, record in ipairs(records or empty) do
            process_auction(record, page)
            check_aborted(scan_state)
        end
        do (state.params.on_page_scanned or pass)() end
        check_aborted(scan_state)
        if state.result and (state.result.throttled or state.result.no_list or state.result.partial_list) then
            break
        end
    end
end

-- The ordinary name-search path uses the supplied aux scanner's page traversal.
-- Direct item-key reads (buy refresh, Sniper, other native features) retain the
-- upstream traversal. Both share the same native transport and history format.
function scan_legacy_pages(item_keys)
    local scan_state = state
    local query = get_query().blizzard_query or empty
    local first_page, last_page = legacy_scan.page_bounds(query, #item_keys)
    local left, held, partial = {}, {}, {}
    for page = first_page, min(last_page, #item_keys - 1) do
        local id = item_keys[page + 1].itemID
        left[id] = (left[id] or 0) + 1
    end
    legacy_scan.run(query, item_keys, {
        read = function(key)
            local t_item = GetTime()
            local records, complete = search(key)
            local item_id = key.itemID
            if complete and records and #records > 0 and not state.params.no_view then
                local price_key = history.record_view_of(records, state.views, true)
                if price_key then
                    held[item_id] = held[item_id] or {}
                    held[item_id][price_key] = true
                end
            elseif not complete then
                partial[item_id] = true
                state.result = state.result or {}
                state.result.partial_list = true
            end
            left[item_id] = left[item_id] - 1
            if left[item_id] == 0 and not partial[item_id] then
                for price_key in pairs(held[item_id] or empty) do
                    history.write_view(state.views, price_key)
                end
            end
            if timing then
                timing.items = timing.items + 1
                local seconds = GetTime() - t_item
                if seconds > 1.5 then
                    local ki = C_AuctionHouse.GetItemKeyInfo(key)
                    tinsert(timing.slow, {name = ki and ki.itemName or ('item ' .. item_id), seconds = seconds})
                end
            end
            return records
        end,
        on_page_loaded = state.params.on_page_loaded or pass,
        on_page_scanned = state.params.on_page_scanned or pass,
        on_auction = process_auction,
        check = function() check_aborted(scan_state) end,
        yield = aux.coro_wait,
        stopped = function() return state.result and state.result.throttled end,
    })
end

-- auxForever: fast mode. Each item of the list becomes one row with its lowest price and how many
-- are for sale, without opening it. Items in params.open (item key strings) are read in full
-- instead. Items the client has not loaded yet are asked for and added as they arrive.
function scan_item_list(results)
    local scan_state = state
    local open = state.params.open or empty
    local validator = get_query().validator
    local tooltip_text = get_query().tooltip_text
    local pending = {}
    local function read_full(item_key)
        local records, complete = search(item_key)
        record_view(records, complete, true)
        for _, record in ipairs(records or empty) do
            process_auction(record)
            check_aborted(scan_state)
        end
        -- 0.8.2 build 6 (Tyler: "This isnt returning items"): the table shows what was found at once;
        -- it was redrawn only every 100 items of the list, and a full read takes a request
        do (state.params.on_page_scanned or pass)() end
    end
    -- 0.9 build 4 (FB-064, RushJet1): random-suffix greens with Equip: stats ("of the Channeler",
    -- "of Healing", "of Shadow Protection") can come back from SetItemKey with 4+ lines (name, slot,
    -- required level) and no stat line. Only fall back to read_full when a suffixed item has no + or
    -- Equip: stat line (or shows <Random enchantment>) and has not already matched the validator.
    local function needs_suffix_tooltip(record)
        if (record.suffix_id or 0) == 0 and not has_ending(record) then
            return false
        end
        local lines = record.tooltip
        if not lines or #lines <= 1 then
            return true
        end
        local equip = ITEM_SPELL_TRIGGER_ONEQUIP or 'Equip:'
        local random_text = _G.ITEM_RANDOM_ENCHANT
        local has_stat = false
        for i = 2, #lines do
            local line = lines[i]
            if (random_text and strfind(line, random_text, 1, true)) or strfind(line, 'Random enchantment', 1, true) then
                return true
            end
            if strfind(line, '+', 1, true) or strfind(line, equip, 1, true) then
                has_stat = true
            end
        end
        return not has_stat
    end
    local function add(result)
        local record = info.browse_record(result)
        if not record then
            return false
        end
        -- 0.8.2 (FB-025) and 0.9 build 4 (FB-064): check tooltip text on the fast row first; only
        -- read individual auctions for suffixed gear whose fast tooltip is missing suffix stats.
        if tooltip_text and needs_suffix_tooltip(record) and not (validator and validator(record)) then
            read_full(result.itemKey)
            return true
        end
        record.validator = validator
        process_auction(record)
        return true
    end
    for i, result in ipairs(results) do
        if (result.totalQuantity or 0) > 0 then
            if open[item_key_string(result.itemKey)] then
                read_full(result.itemKey)
            elseif not add(result) then
                info.request_item(result.itemKey.itemID)
                tinsert(pending, result)
            end
            check_aborted(scan_state)
            if state.result and state.result.throttled then
                break
            end
        end
        if i % 100 == 0 then
            do (state.params.on_page_scanned or pass)() end
            aux.coro_wait()
            check_aborted(scan_state)
        end
    end
    local t0 = GetTime()
    while #pending > 0 and GetTime() - t0 < 5 do
        aux.coro_wait()
        check_aborted(scan_state)
        for i = #pending, 1, -1 do
            if add(pending[i]) then
                tremove(pending, i)
                check_aborted(scan_state)
            end
        end
    end
    for _ = 1, #pending do
        note_unread()
    end
    timing_add('items', #results)
    do (state.params.on_page_scanned or pass)() end
    check_aborted(scan_state)
end

-- auxForever: one item's auctions, for code running inside a scan (the sniper). They count as
-- price history like any search.
function M.read_item(item_key)
    local records, complete = search(item_key)
    for _, record in ipairs(records or empty) do
        history.process_auction(record)
    end
    record_view(records, complete, true)
    return records
end

function replicate()
    local scan_state = state
    local t_request = GetTime()
    -- 0.8.2: what the Full scan's parts took, for its closing line (FB-027: measure before guessing)
    local result = {full = {}}
    state.result = result
    local prev_replicate_time = aux.account_data.replicate_time or 0
    state.prev_replicate_time = prev_replicate_time
    state.replicate_answered = false
    local answered
    local shown
    for attempt = 1, 3 do
        if not wait_throttle() then
            check_aborted(scan_state)
            result.throttled = true
            aux.account_data.replicate_time = prev_replicate_time
            result.full.failed = true
            return
        end
        check_aborted(scan_state)
        local remaining = REPLICATE_WAIT - (GetTime() - t_request)
        if remaining <= 0 then
            break
        end
        local wait = listen({'REPLICATE_ITEM_LIST_UPDATE', 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED'})
        C_AuctionHouse.ReplicateItems()
        aux.account_data.replicate_time = time()
        local event = wait(remaining, function(elapsed)
            local second = floor(GetTime() - t_request)
            if second ~= shown then
                shown = second
                do (state.params.on_wait or pass)(second) end
            end
        end)
        check_aborted(scan_state)
        if event == 'REPLICATE_ITEM_LIST_UPDATE' then
            answered = true
            state.replicate_answered = true
            aux.account_data.replicate_time = time()
            break
        elseif event ~= 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED' then
            break
        end
    end
    if not answered then
        aux.account_data.replicate_time = prev_replicate_time
        result.full.failed = true
        aux.print(format('Full scan: the auction house did not answer within %d minutes, so nothing was recorded. It may be busy, or a Full scan ran recently (a Full scan by another addon counts too). You can try again when ready.', REPLICATE_WAIT / 60))
        return
    end
    result.full.server = GetTime() - t_request
    -- the list can arrive in several parts; wait until it stops growing
    local t_arriving = GetTime()
    local count, t0 = C_AuctionHouse.GetNumReplicateItems(), GetTime()
    while GetTime() - t0 < 2 do
        aux.coro_wait()
        if C_AuctionHouse.GetNumReplicateItems() ~= count then
            count, t0 = C_AuctionHouse.GetNumReplicateItems(), GetTime()
        end
    end
    result.full.arriving = GetTime() - t_arriving
    result.full.auctions = count
    local t_reading = GetTime()

    -- auxForever (0.5): each item's prices are gathered while the list is read and recorded once at
    -- the end (core/history.lua); the gathered numbers are dropped after that
    -- 0.8.2.1 (outside review 2026-11-10, R-07 to R-09, FB-027):
    -- - the read pauses by the clock (aux.coro_due), not every 100 auctions
    -- - without an on_auction callback no auction record is built: info.replicate_reader gives the
    --   price key, buyout and count, which is all the price history takes. on_progress(done, total)
    --   says how far it is, once per pause (the bar was redrawn for every auction).
    -- - listings the game has not loaded yet are asked about a share at a time, going round, not
    --   all of them every frame
    local collector = history.new_collector()
    local on_auction, on_progress = state.params.on_auction, state.params.on_progress or pass
    local read = info.replicate_reader()
    local pending, waiting, done = {}, {}, 0
    -- reads one listing; false while the game has not loaded it
    local function take(index, first)
        local item_id
        if on_auction then
            local record
            record, item_id = info.replicate_record(index)
            if record then
                process_auction(record, nil, count, collector)
                done = done + 1
                return true
            end
        else
            local key, buyout, units
            key, buyout, units, item_id = read(index)
            if key then
                if buyout > 0 then
                    history.process_price(key, buyout, units)
                    history.collect_price(collector, key, ceil(buyout / units), units)
                end
                done = done + 1
                return true
            end
            item_id = buyout -- read returns nil and the item ID
        end
        if first then
            pending[index] = item_id or true
            tinsert(waiting, index)
            if item_id then
                info.request_item(item_id)
            end
        end
        return false
    end
    for index = 0, count - 1 do
        take(index, true)
        check_aborted(scan_state)
        if aux.coro_due(index, 100) then
            on_progress(done, count)
            check_aborted(scan_state)
            aux.coro_wait()
        end
    end
    on_progress(done, count)
    check_aborted(scan_state)
    result.full.reading = GetTime() - t_reading
    -- items the client had not cached yet
    local t1 = GetTime()
    local at_index = 1
    while #waiting > 0 and GetTime() - t1 < 30 do
        aux.coro_wait()
        for i = 1, min(#waiting, 200) do
            if at_index > #waiting then
                at_index = 1
            end
            local index = waiting[at_index]
            if take(index) then
                pending[index] = nil
                waiting[at_index] = waiting[#waiting]
                waiting[#waiting] = nil
            else
                at_index = at_index + 1
            end
            check_aborted(scan_state)
            if aux.coro_due(i, 200) then
                break
            end
        end
        on_progress(done, count)
        check_aborted(scan_state)
    end
    result.full.items = GetTime() - t1
    result.full.recorded = done
    -- an item with auctions that never loaded was not seen completely: no market price for it
    for _, item_id in pairs(pending) do
        if item_id ~= true then
            collector.partial[item_id] = true
        end
    end
    local at = GetTime()
    history.finish_collector(collector, #view_handlers > 0 and function(key, flat)
        for _, f in ipairs(view_handlers) do
            f(at, key, flat)
        end
    end or nil)
    check_aborted(scan_state)
end

-- auxForever: /aux debug list. Times the item list of the whole auction house without opening any
-- item, which is what fast mode and the sniper would do: how long it takes and how big it is.
-- Real legacy wire pages, not item-key-derived pseudo-pages. Server requests retain the
-- Q;<page>;<name>;... format from the supplied working addon. Category lists in the newer
-- UI can represent multiple server categories; narrow where possible and validate locally.
local SLOT_IDS={INVTYPE_HEAD=1,INVTYPE_NECK=2,INVTYPE_SHOULDER=3,INVTYPE_BODY=4,INVTYPE_CHEST=5,INVTYPE_WAIST=6,INVTYPE_LEGS=7,INVTYPE_FEET=8,INVTYPE_WRIST=9,INVTYPE_HAND=10,INVTYPE_FINGER=11,INVTYPE_TRINKET=12,INVTYPE_WEAPON=13,INVTYPE_SHIELD=14,INVTYPE_RANGED=15,INVTYPE_CLOAK=16,INVTYPE_2HWEAPON=17,INVTYPE_BAG=18,INVTYPE_TABARD=19,INVTYPE_ROBE=20,INVTYPE_WEAPONMAINHAND=21,INVTYPE_WEAPONOFFHAND=22,INVTYPE_HOLDABLE=23,INVTYPE_AMMO=24,INVTYPE_THROWN=25,INVTYPE_RANGEDRIGHT=26,INVTYPE_QUIVER=27,INVTYPE_RELIC=28}
local function wire_query(q)
    local w={}
    for k,v in pairs(q) do w[k]=v end
    local filters=category_filters(q)
    -- Exact name searches: the original addon submits a name and applies exact matching
    -- client-side. Do not force inferred modern category/level restrictions on a legacy query.
    if q.exact then
        w.min_level=nil; w.max_level=nil; w.quality=nil; w.usable=nil
        return w, {}
    end
    if #filters>0 then
        local function consensus(field)
            local v=filters[1][field]
            for i=2,#filters do if filters[i][field]~=v then return nil end end
            return v
        end
        w.wire_class=consensus('classID'); w.wire_subclass=consensus('subClassID'); w.wire_slot=consensus('inventoryType')
    end
    return w,filters
end
local function category_match(record, filters)
    if #filters==0 then return true end
    local get = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    if not get then return false end
    local _,_,_,slot,_,class,subclass=get(record.link or record.item_id)
    if class==nil then return false end
    local inv=SLOT_IDS[slot]
    for _,f in ipairs(filters) do
        if (f.classID==nil or f.classID==class) and (f.subClassID==nil or f.subClassID==subclass) and (f.inventoryType==nil or f.inventoryType==inv) then return true end
    end
    return false
end
local function gateway_page_records(p,kind)
    local by_index,pending,requested={},{},{}
    for index,row in ipairs(p.rows) do
        local r=info.gateway_record(row,kind)
        if r then by_index[index]=r else
            if not requested[row.entry] then info.request_item(row.entry); requested[row.entry]=true end
            tinsert(pending,index)
        end
    end
    local t0=GetTime()
    while #pending>0 and GetTime()-t0<8 do
        aux.coro_wait()
        for i=#pending,1,-1 do
            local index=pending[i]
            local r=info.gateway_record(p.rows[index],kind)
            if r then by_index[index]=r; tremove(pending,i) end
        end
    end
    local records={}
    for i=1,#p.rows do if by_index[i] then tinsert(records,by_index[i]) end end
    local missing,seen={},{}
    for _,index in ipairs(pending) do
        local id=p.rows[index].entry
        if not seen[id] then tinsert(missing,tostring(id)); seen[id]=true end
    end
    gateway.note_missing(missing)
    return records,#pending
end
local function gateway_walk(q, visit, kind, owner)
    local w,filters=wire_query(q)
    local first=max(0,q.first_page or 0)
    if q.last_page and first>q.last_page then return true,nil,0,0 end
    local page=first
    local ids, original_total, read, whole = {},nil,0,true
    local started=GetTime()
    local max_seconds=state and state.params and state.params.get_all and 7200 or 1800
    while true do
        if page-first>=10000 or GetTime()-started>max_seconds then return false,'page/time limit reached',read,original_total end
        -- Local change: on_walk says what is asked, answered and read (Sniper progress); it sends nothing
        local on_walk=state and state.params.on_walk or pass
        on_walk('ask',page-first+1)
        local p,err=gateway.page(w,page,kind,owner)
        if not p then return false,err,read,original_total end
        if p.partial or (original_total and p.total~=original_total) then whole=false end
        original_total=original_total or p.total
        local last=min(q.last_page or math.huge,max(0,ceil(p.total/50)-1))
        on_walk('answer',page-first+1,last-first+1,p.total)
        local records,missing=gateway_page_records(p,kind)
        on_walk('read',page-first+1,last-first+1,p.total,records)
        if missing>0 then whole=false end
        local fresh={}
        for _,r in ipairs(records) do
            if ids[r.auction_id] then whole=false
            else
                ids[r.auction_id]=true; read=read+1
                if category_match(r,filters) then tinsert(fresh,r) end
            end
        end
        visit(fresh,page,first,last,p.total,missing)
        if page>=last then break end
        if #p.rows==0 then return false,'pagination stopped making progress',read,original_total end
        page=page+1
        aux.coro_wait()
    end
    return whole,whole and nil or 'listing set changed or item data was incomplete',read,original_total
end
local function gateway_failure(err,read)
    state.result=state.result or {}
    state.result.problem=err
    if read and read>0 then state.result.partial_list=true else state.result.no_list=true end
    if not state.params.quiet then aux.print('OctoAux search incomplete: '..tostring(err)..'. /aux throttle shows gateway counters.') end
end
local function gateway_key_query(key)
    local item=info.item(key.itemID)
    if not item then wait_item(key.itemID); item=info.item(key.itemID) end
    if not item then return end
    return {name=strlower(item.name),exact=true}
end
local function key_match(r,key)
    if r.item_id~=key.itemID then return false end
    if key.gateway_price_key then return r.price_key==key.gateway_price_key end
    return (key.itemSuffix or 0)==(r.suffix_id or 0)
end
local function gateway_search(key)
    local q=gateway_key_query(key)
    if not q then note_unread(); return {},false end
    local records={}
    local whole,err,read=gateway_walk(q,function(rows)
        for _,r in ipairs(rows) do if key_match(r,key) then tinsert(records,r) end end
    end,'Q',state.id)
    if not whole then gateway_failure(err,read) end
    last_read=key
    return records,whole
end
-- All direct key refreshes (Sniper, expanding Fast rows, Auctions price checks) use name
-- queries over the same wire backend. No native SendSearchQuery or readiness checks.
search=gateway_search
local function gateway_browse(q,query)
    local groups,results={},{}
    local whole,err,read=gateway_walk(q,function(rows)
        -- Local change: the single auctions of each page, with their real stacks (vendor Sniper)
        do (state.params.on_rows or pass)(rows,query) end
        for _,r in ipairs(rows) do
            local key=item_key_string(r.item_search_key)
            local group=groups[key]
            local unit=r.buyout_price>0 and r.unit_buyout_price or r.unit_bid_price
            if not group then
                group={itemKey=r.item_search_key,totalQuantity=0,minPrice=unit, gateway_record=r}
                groups[key]=group; tinsert(results,group)
            end
            group.totalQuantity=group.totalQuantity+r.count
            if unit>0 and (group.minPrice<=0 or unit<group.minPrice) then group.minPrice=unit; group.gateway_record=r end
            group.containsOwnerItem=group.containsOwnerItem or r.own
        end
    end,'Q',state.id)
    if not whole then gateway_failure(err,read) end
    last_read=nil
    if not whole and #results==0 then return nil,false end
    return results,whole
end
browse_results=gateway_browse
local function gateway_normal(query)
    local collector=history.new_collector()
    local scan_state=state
    local q=query.blizzard_query or empty
    local whole,err,read=gateway_walk(q,function(rows,page,first,last,total,missing)
        do (state.params.on_page_loaded or pass)(page-first+1,max(1,last-first+1),max(0,ceil(total/50)-1),#rows) end
        check_aborted(scan_state)
        for _,r in ipairs(rows) do
            process_auction(r,page,total,collector)
            check_aborted(scan_state)
        end
        do (state.params.on_page_scanned or pass)() end
        check_aborted(scan_state)
    end,'Q',state.id)
    if not whole then gateway_failure(err,read)
    elseif not state.params.no_view and (not q.first_page or q.first_page==0) and not q.last_page then history.finish_collector(collector) end
end
local function gateway_full()
    local started=GetTime()
    local collector=history.new_collector()
    local done=0
    local scan_state=state
    local whole,err,read,total=gateway_walk({},function(rows,page,first,last,total)
        for _,r in ipairs(rows) do
            process_auction(r,page,total,collector)
            done=done+1
            check_aborted(scan_state)
        end
        do (state.params.on_progress or pass)(done,total) end
        check_aborted(scan_state)
    end,'Q',state.id)
    state.result=state.result or {}
    state.result.full={failed=not whole,auctions=total or read or 0,recorded=done,server=GetTime()-started}
    if not whole then gateway_failure(err,read); return end
    aux.account_data.replicate_time=time()
    local at=GetTime()
    history.finish_collector(collector,#view_handlers>0 and function(key,flat)
        for _,f in ipairs(view_handlers) do f(at,key,flat) end
    end or nil)
end
function M.measure_item_list()
    if state then aux.print('A search is running; try again when it is done.'); return end
    local started=GetTime()
    local count=0
    start({type='list',queries={{blizzard_query={}}},on_item_list=function(results) count=#results end,on_complete=function(result)
        aux.print(format('OctoAux item list: %d items in %s; complete=%s',count,format_seconds(GetTime()-started),tostring(saw_everything(result))))
    end})
end
function scan()
    local scan_state=state
    state.query_index=1
    while get_query() do
        do (state.params.on_start_query or pass)(state.query_index) end
        check_aborted(scan_state)
        local q=get_query()
        if state.params.get_all then
            gateway_full()
        elseif q.item_keys then
            scan_item_keys(q.item_keys)
        elseif state.params.fast or state.params.on_item_list then
            local results,whole=gateway_browse(q.blizzard_query or empty,q)
            note_list(results,whole)
            if results then
                if state.params.on_item_list then state.params.on_item_list(results,q)
                else scan_item_list(results) end
            end
        else
            gateway_normal(q)
        end
        check_aborted(scan_state)
        if state.result and (state.result.no_list or state.result.partial_list or state.result.throttled) then break end
        state.query_index=state.query_index+1
    end
    complete()
end
