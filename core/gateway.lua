select(2, ...) 'aux.core.gateway'

-- Wire format from the user's working aux-addon(2).zip, compat.lua.
-- This backend never consults C_AuctionHouse's native readiness flag.
local PREFIX = 'OctoAux'
local PAGE_SIZE = 50
local aux = require 'aux'
local pending, action, next_send = nil, nil, 0
local stats = {sent=0, headers=0, rows=0, ended=0, busy=0, timeouts=0, malformed=0}
local last_query, last_page, last_missing = "none", "none", "none"
local registered
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    local ok, value = pcall(C_ChatInfo.RegisterAddonMessagePrefix,PREFIX)
    registered = ok and (value==nil and 'ok (no return)' or value)
end
local function send(text)
    if _G.OctoAuxCompat or not C_ChatInfo or not C_ChatInfo.SendAddonMessage then return false end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, text, 'WHISPER', UnitName('player'))
    -- Legacy clients return nil for success. A boolean false or a non-success enum is not
    -- required for correctness: an unanswered request is timed out, never treated as empty.
    return ok and result ~= false
end
local function split(text)
    local fields = {}
    for v in (text .. ';'):gmatch('([^;]*);') do fields[#fields+1] = v end
    return fields
end
local function valid_number(n, lo, hi)
    return type(n)=='number' and n==math.floor(n) and n>=lo and n<=hi
end
local function parse_row(text)
    local f = split(text)
    if #f ~= 15 then return end
    local n = {}
    for i=1,14 do
        n[i] = tonumber(f[i])
        if not valid_number(n[i], -2147483648, 4294967295) then return end
    end
    for _,i in ipairs({8,10}) do if n[i]<0 then n[i]=n[i]+4294967296 end end
    if n[1]<=0 or n[2]<=0 or n[3]<=0 or n[4]<0 or n[5]<0 or n[6]<0 or n[7]<0 or n[9]<0 or n[11]<0 then return end
    local property = n[12]
    if property >= 2147483648 then property = property - 4294967296 end
    return {id=n[1], entry=n[2], count=n[3], start=n[4], min_outbid=n[5], buyout=n[6], time_left=n[7], bidder=n[8], bid=n[9], owner=n[10], enchant=n[11], random_property=property, suffix=n[13], charges=n[14], owner_name=f[15]~='' and f[15] or nil}
end
M.parse_row = parse_row
function M.item_string(r)
    return 'item:' .. r.entry .. ':' .. (r.enchant>0 and r.enchant or '') .. ':::::' .. (r.random_property~=0 and r.random_property or '')
end

local function receive(_, event, prefix, text)
    if event == 'AUCTION_HOUSE_CLOSED' then
        -- A protocol page has no request identifier. Drain an abandoned page before another
        -- can start; never let it be delivered as the answer to a different search.
        if pending then pending.abandoned=true end
        if action then action.closed=true end
        return
    end
    if prefix~=PREFIX or type(text)~='string' then return end
    local kind, rest = text:match('^(%a);?(.*)$')
    if kind=='A' and action and not action.done then
        local id, op, err = rest:match('^(%d+);(%d+);(%d+)')
        -- Match the auction ID as well as the operation. The working addon ignores the first
        -- field; if this server reports a different identifier, fail closed (no repeat bid).
        if tonumber(id)==action.id and tonumber(op)==action.op then
            action.done=true; action.error=tonumber(err)
        end
    elseif kind=='X' and rest=='busy' and pending then
        stats.busy=stats.busy+1
        pending.busy=true; pending.done=true; next_send=GetTime()+.5
        if pending.abandoned then pending=nil end
    elseif pending and not pending.done then
        if kind=='H' then
            local k, count, total=rest:match('^(%a);(%d+);(%d+)$')
            if k~=pending.kind then return end
            if pending.header then pending.invalid=true; return end
            total=tonumber(total)
            if not valid_number(total,0,10000000) then pending.invalid=true; return end
            pending.header=true; pending.total=total; pending.reported=tonumber(count); stats.headers=stats.headers+1
        elseif kind=='R' and pending.header then
            local row=parse_row(rest)
            if not row or #pending.rows>=PAGE_SIZE or pending.ids[row.id] then
                pending.invalid=true; stats.malformed=stats.malformed+1; return
            end
            pending.ids[row.id]=true; pending.rows[#pending.rows+1]=row; stats.rows=stats.rows+1
        elseif kind=='E' and rest==pending.kind and pending.header then
            stats.ended=stats.ended+1; pending.done=true
            if pending.abandoned then pending=nil end
        end
    end
end
local frame=CreateFrame('Frame')
frame:RegisterEvent('CHAT_MSG_ADDON')
frame:RegisterEvent('AUCTION_HOUSE_CLOSED')
frame:SetScript('OnEvent',receive)

function M.status()
    return string.format('OctoAux registered=%s, sent=%d, H=%d, R=%d, E=%d, busy=%d, timeout=%d, malformed=%d, pending=%s', tostring(registered),stats.sent,stats.headers,stats.rows,stats.ended,stats.busy,stats.timeouts,stats.malformed,pending and (pending.kind .. (pending.abandoned and '/draining' or '')) or 'no')
end
function M.details()
    return 'Last query: '..last_query..'; last page: '..last_page..'; unresolved item IDs: '..last_missing
end
function M.note_missing(ids)
    last_missing=#ids>0 and table.concat(ids, ',') or 'none'
end
function M.query_text(q,page)
    return string.format('Q;%d;%s;%d;%d;%d;%d;%d;%d;%d',page,(q.name or ''):gsub(';',' '),q.min_level or 0,q.max_level or 0,q.wire_slot or -1,q.wire_class or -1,q.wire_subclass or -1,q.quality or -1,q.usable and 1 or 0)
end
function M.abandon(owner)
    if pending and (not owner or pending.owner==owner) then
        if pending.done then pending=nil else pending.abandoned=true end
    end
end
-- Original aux submits a single page, waits for H/R/E, then moves to the next page.
-- Only an explicit busy reply is safe to retry, because a silent timeout has no correlation ID.
function M.page(q,page,kind,owner)
    kind=kind or 'Q'
    local start=GetTime()
    while pending or action or GetTime()<next_send do
        if GetTime()-start>=20 then return nil,'previous request not drained' end
        aux.coro_wait()
    end
    for attempt=1,3 do
        while GetTime()<next_send do aux.coro_wait() end
        local p={kind=kind,rows={},ids={},page=page,owner=owner}
        pending=p; next_send=GetTime()+.3
        stats.sent=stats.sent+1
        local text=kind=='Q' and query_text(q,page) or (kind..';'..page)
        last_query=text; last_page='awaiting response'; last_missing='none'
        if not send(text) then pending=nil; return nil,_G.OctoAuxCompat and 'disable the separate aux-addon (shared OctoAux channel)' or 'send failed' end
        local t0=GetTime()
        while not p.done and not p.abandoned and GetTime()-t0<20 do aux.coro_wait() end
        if not p.done then
            p.abandoned=true; stats.timeouts=stats.timeouts+1
            return nil,'no complete H/R/E response (late response must drain; relog if it never arrives)'
        end
        if pending==p then pending=nil end
        if p.abandoned then return nil,'abandoned' end
        if not p.busy then
            if not p.header then return nil,'malformed response' end
            local expected=math.min(PAGE_SIZE,math.max(0,p.total-page*PAGE_SIZE))
            p.partial=p.invalid or #p.rows~=expected
            last_page=string.format('page %d, accepted %d, header %s, expected %d, total %d, partial %s',page,#p.rows,tostring(p.reported),expected,p.total,tostring(not not p.partial))
            -- Keep validated rows, but do not claim the page or market view is complete.
            return p
        end
    end
    return nil,'server busy'
end
-- A gateway bid is a separate transport from native auction IDs. Never retry a bid.
function M.bid(id,amount,callback)
    if action or pending or not valid_number(id,1,4294967295) or not valid_number(amount,1,4294967295) then
        return false
    end
    local a={id=id,op=2}; action=a
    if not send('B;'..string.format('%.0f',id)..';'..string.format('%.0f',amount)) then action=nil; return false end
    aux.coro_thread(function()
        local t0=GetTime()
        while not a.done and not a.closed and GetTime()-t0<10 do aux.coro_wait() end
        action=nil
        callback(a.done and a.error==0, a.done and ('gateway error '..tostring(a.error)) or 'timeout')
    end)
    return true
end
