select(2, ...) 'aux.core.stack'

-- Local change: makes stacks of a chosen size in the bags, as aux did in the 1.12 client. It only
-- moves items between bag slots; it never posts anything.

local aux = require 'aux'
local info = require 'aux.util.info'

MOVE_TIMEOUT = 5

local running

function aux.event.CLOSE()
    stop()
end

-- The moves that give `wanted` stacks of exactly `size`. slots: {count, slot} of the item; empties:
-- free slots; max_stack: the most one slot holds. Returns the moves {from, to, amount} in order and
-- how many such stacks there are after them (fewer than wanted when items or free slots run out).
function M.plan(slots, empties, size, wanted, max_stack)
    local piles, free, moves = {}, {}, {}
    for _, s in ipairs(slots) do tinsert(piles, {count = s.count, slot = s.slot}) end
    for _, slot in ipairs(empties) do tinsert(free, slot) end
    local function move(from, to, amount)
        tinsert(moves, {from = from.slot, to = to.slot, amount = amount})
        from.count, to.count = from.count - amount, to.count + amount
        if from.count == 0 then
            tremove(piles, aux.key(piles, from))
            tinsert(free, from.slot)
        end
    end
    while true do
        local exact, big, tight, large, small = 0, nil, nil, nil, nil
        for _, p in ipairs(piles) do
            if p.count == size then
                exact = exact + 1
            elseif p.count > size then
                if not big or p.count > big.count then big = p end
                if not tight or p.count < tight.count then tight = p end
            else
                if not large or p.count > large.count then
                    small = large and (not small or large.count < small.count) and large or small
                    large = p
                elseif not small or p.count < small.count then
                    small = p
                end
            end
        end
        if exact >= wanted then
            return moves, exact
        elseif big and #free > 0 then
            local new = {count = 0, slot = tremove(free, 1)}
            tinsert(piles, new)
            move(big, new, size)
        elseif large and small then
            move(small, large, min(size - large.count, small.count))
        else
            -- no free slot: the excess of one stack onto another of them
            local target
            for _, p in ipairs(piles) do
                if tight and p ~= tight and p.count ~= size and p.count + tight.count - size <= max_stack then
                    target = p
                    break
                end
            end
            if not target then
                return moves, exact
            end
            move(tight, target, tight.count - size)
        end
    end
end

-- how many stacks of exactly this size are in the bags (links and counts only)
function M.count_exact(item_key, size)
    local n = 0
    for slot in info.inventory() do
        local key, count = info.container_price_key(unpack(slot))
        if key == item_key and count == size then
            n = n + 1
        end
    end
    return n
end

-- a stack of exactly this size that can be posted now
function M.find(item_key, size)
    for slot in info.inventory() do
        local item = info.container_item(unpack(slot))
        if item and item.price_key == item_key and item.count == size and item.auctionable and not item.locked then
            return item.item_location
        end
    end
end

-- the smallest stack with more than size in it that can be posted from now
function M.find_larger(item_key, size)
    local best
    for slot in info.inventory() do
        local item = info.container_item(unpack(slot))
        if item and item.price_key == item_key and item.count > size and item.auctionable and not item.locked and (not best or item.count < best.count) then
            best = item
        end
    end
    return best and best.item_location
end

local function bag_slots(item_key)
    local slots, empties, max_stack, locked = {}, {}, 1, false
    for slot in info.inventory() do
        local item = info.container_item(unpack(slot))
        if item and item.price_key == item_key and item.auctionable then
            tinsert(slots, {count = item.count, slot = slot})
            max_stack = item.max_stack or 1
            locked = locked or item.locked
        elseif not C_Container.GetContainerItemInfo(unpack(slot)) then
            -- ordinary bags only: a quiver or reagent bag may refuse the item
            local _, family = C_Container.GetContainerNumFreeSlots(slot[1])
            if slot[1] <= 4 and family == 0 then
                tinsert(empties, slot)
            end
        end
    end
    return slots, empties, max_stack, locked
end

local function look(slot, item_key)
    local contents = C_Container.GetContainerItemInfo(unpack(slot))
    if not contents then
        return 0, false
    end
    local key = info.container_price_key(unpack(slot))
    return key == item_key and contents.stackCount or -1, contents.isLocked
end

-- one move; nil when it did not happen as planned
local function carry_out(move, item_key, job)
    local from, to = look(move.from, item_key), look(move.to, item_key)
    local t0 = GetTime()
    while select(2, look(move.from, item_key)) or select(2, look(move.to, item_key)) do
        if job.stopped or GetTime() - t0 > MOVE_TIMEOUT then return end
        aux.coro_wait()
    end
    if from ~= look(move.from, item_key) or to ~= look(move.to, item_key) or from < move.amount or to < 0 or CursorHasItem() then
        return
    end
    if move.amount < from then
        C_Container.SplitContainerItem(move.from[1], move.from[2], move.amount)
    else
        C_Container.PickupContainerItem(unpack(move.from))
    end
    if not CursorHasItem() then
        return
    end
    C_Container.PickupContainerItem(unpack(move.to))
    t0 = GetTime()
    while true do
        local left, left_locked = look(move.from, item_key)
        local there, there_locked = look(move.to, item_key)
        if left == from - move.amount and there == to + move.amount and not left_locked and not there_locked then
            return true
        end
        if job.stopped or GetTime() - t0 > MOVE_TIMEOUT then
            if CursorHasItem() then ClearCursor() end
            return
        end
        aux.coro_wait()
    end
end

function M.busy()
    return running ~= nil
end

function M.stop()
    if running then
        running.stopped = true
    end
end

-- Makes up to `wanted` stacks of `size`, then calls callback(how many there are, why not more):
-- 'cursor' (something is on the mouse pointer), 'locked', 'gone', 'space' or 'failed'.
function M.arrange(item_key, size, wanted, callback)
    if running then
        return
    end
    local slots, empties, max_stack, locked = bag_slots(item_key)
    if CursorHasItem() then
        return callback(0, 'cursor')
    elseif locked then
        return callback(0, 'locked')
    end
    if #slots == 0 then
        return callback(0, 'gone')
    end
    local moves, exact = plan(slots, empties, size, wanted, max_stack)
    if exact == 0 then
        return callback(0, 'space')
    end
    local job = {}
    running = job
    aux.coro_thread(function()
        local failed
        for _, move in ipairs(moves) do
            if job.stopped or not carry_out(move, item_key, job) then
                failed = true
                break
            end
        end
        running = nil
        callback(count_exact(item_key, size), failed and 'failed' or exact < wanted and 'space' or nil)
    end, function()
        running = nil
        callback(0, 'failed')
    end)
end
