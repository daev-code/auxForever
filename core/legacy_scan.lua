select(2, ...) 'aux.core.legacy_scan'

-- Derived from the supplied aux-addon/core/scan.lua (shirsig): ordered query
-- pages, PAGE_SIZE=50, sequential auction callbacks, then next page. Forever's
-- wire protocol cannot return legacy 50-auction pages; the transport exposes
-- each native item-key result as a logical page and walks its rows in batches
-- of 50, preserving the native UI's page/resume and item-key semantics.
local PAGE_SIZE = 50

function M.page_bounds(query, total)
    local first_page = query.first_page or 0
    local last_page = min(max(total - 1, 0), query.last_page or max(total - 1, 0))
    return first_page, last_page
end

function M.scan_page(records, page, ops)
    local i = 1
    while i <= #records do
        local last = min(i + PAGE_SIZE - 1, #records)
        while i <= last do
            ops.on_auction(records[i], page)
            ops.check()
            i = i + 1
        end
        if i <= #records then
            ops.yield()
            ops.check()
        end
    end
    ops.on_page_scanned()
    ops.check()
end

function M.run(query, item_keys, ops)
    if #item_keys == 0 then return end
    local first_page, last_page = page_bounds(query, #item_keys)
    local page = first_page
    while page <= last_page do
        local records = ops.read(item_keys[page + 1], page) or empty
        ops.check()
        ops.on_page_loaded(page - first_page + 1, last_page - first_page + 1,
            max(0, #item_keys - 1), #records)
        ops.check()
        scan_page(records, page, ops)
        if ops.stopped() then return end
        page = page + 1
    end
end
