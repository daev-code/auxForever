select(2, ...) 'aux.tabs.bids'

local aux = require 'aux'
local info = require 'aux.util.info'
local money = require 'aux.util.money'
local gui = require 'aux.gui'
local auction_listing = require 'aux.gui.auction_listing'
local search_tab = require 'aux.tabs.search'

frame = CreateFrame('Frame', nil, aux.frame)
frame:SetAllPoints(aux.frame.body)
frame:SetScript('OnUpdate', on_update)
frame:Hide()

frame.listing = gui.panel(frame)
frame.listing:SetPoint('TOP', frame, 'TOP', 0, -8)
frame.listing:SetPoint('BOTTOMLEFT', aux.frame.content, 'BOTTOMLEFT', 0, 0)
frame.listing:SetPoint('BOTTOMRIGHT', aux.frame.content, 'BOTTOMRIGHT', 0, 0)

listing = auction_listing.new(frame.listing, 22, auction_listing.bids_columns)
-- each bid on its own row (0.8, review H-004, finding 1): two bids at one buyout are two auctions
listing.one_row_each = true
listing:SetSort(1, 2, 3, 4, 5, 6, 7, 8, 9, 10)
listing:Reset()
listing.alt_hint = 'Alt-click: buyout  ·  Alt-right-click: bid'
listing:SetHandler('OnClick', function(row, button)
	if IsAltKeyDown() and aux.account_data.action_shortcuts then
		if listing:GetSelection() and listing:GetSelection().record == row.record then
			if button == 'LeftButton' then
				buyout_button:Click()
			elseif button == 'RightButton' then
				bid_button:Click()
			end
		end
	elseif button == 'RightButton' then
		local item_id = row.record.item_id
		aux.set_tab(1)
		search_tab.search_item(item_id)
	end
end)

do
    local btn = gui.button(frame)
    btn:SetPoint('LEFT', aux.status_bar, 'RIGHT', 5, 0)
    btn:SetText('Bid')
    btn:Disable()
    btn:SetScript('OnClick', function() place_bid() end)
    bid_button = btn
end
do
    local btn = gui.button(frame)
    btn:SetPoint('TOPLEFT', bid_button, 'TOPRIGHT', 5, 0)
    btn:SetText('Buyout')
    btn:Disable()
    btn:SetScript('OnClick', function() place_bid(true) end)
    -- exported for the gamepad's Y (gamepad.lua)
    M.buyout_button = btn
end
-- Local change: what the rows add up to, for whole auctions: the bids as the table shows them (yours,
-- or the next one where you were outbid) and the buyouts
do
    local label = gui.label(frame, gui.font_size.small)
    label:SetPoint('LEFT', buyout_button, 'RIGHT', 10, 0)
    label:SetJustifyH('LEFT')
    total_label = label
end

function M.total_text(records)
    local bids, buyouts = 0, 0
    for _, record in ipairs(records) do
        bids = bids + (record.high_bidder and record.high_bid or record.bid_price or 0)
        buyouts = buyouts + (record.buyout_price or 0)
    end
    if #records == 0 then
        return ''
    end
    return #records .. (#records == 1 and ' auction' or ' auctions') .. ', total bid ' .. money.to_string(bids, true)
        .. (buyouts > 0 and ', total buyout ' .. money.to_string(buyouts, true) or '')
end