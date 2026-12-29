"""The search table shows bid and buyout for one item and for the whole stack."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
L.execute(r'''
local function ok(c,m) if not c then error(m,2) end end local function eq(a,b,m) if a~=b then error((m or '')..': '..tostring(a)..' instead of '..tostring(b),2) end end
X.tab_info[1].OPEN()
local function plain(v) return (tostring(v or ''):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|cn.-:',''):gsub('|r',''):gsub('|T.-|t','')) end
local function search(rows)
 S.set_filter('arcanite') S.execute() for i=1,40 do tick() if sent then sent=nil fire('CHAT_MSG_ADDON','OctoAux','H;Q;'..#rows..';'..#rows)
  for k,r in ipairs(rows) do fire('CHAT_MSG_ADDON','OctoAux',('R;%d;%d;%d;%d;0;%d;3600000;0;0;%d;0;0;0;0;%s'):format(2000+k,r[1],r[2],r[3],r[4],70+k,r[5] or 'Bob')) end fire('CHAT_MSG_ADDON','OctoAux','E;Q') end ok(not err,err) end
 local t=S.current_search().table for _,v in ipairs(t.rowInfo) do t.expanded[v.expandKey]=true end t:ResizeColumns(1000) t:SetSort(11) return t end
local t=search{{12360,20,1000,2000},{12360,20,1000,2000,'Ann'},{12360,5,400,600},{12360,1,150,150}}
local col={} for i,c in ipairs(t.columns) do if type(c.title)=='string' then col[(c.title:gsub('\n',' '))]=i end end
local z=col['Stack size'] local b1,bs,p1,ps,q=col['Bid (per item)'],col['Bid (per stack)'],col['Buyout (per item)'],col['Buyout (per stack)'],col['Auctions'] ok(z and b1 and bs and p1 and ps and q,'columns')
eq(bs,b1-1) eq(ps,p1-1) eq(p1,#t.columns-1,'per item next to the percentage')
local got={} for _,r in ipairs(t.rows) do if r:IsShown() and r.record then got[#got+1]=table.concat({plain(r.cells[q].text.text),plain(r.cells[z].text.text),plain(r.cells[b1].text.text),plain(r.cells[bs].text.text),plain(r.cells[p1].text.text),plain(r.cells[ps].text.text)},' | ') end end
local M=assert(loadstring("select(2,...) 'aux.util.money' return _M"))('x',NS) M.set_full_parts(t.has_copper) local function m(n) return plain(M.to_string(n,true,false)) end
eq(#got,3,'rows') eq(got[1],'2 | 20 | '..table.concat({m(50),m(1000),m(100),m(2000)},' | '),'two stacks of 20') eq(got[2],'1 | 5 | '..table.concat({m(80),m(400),m(120),m(600)},' | '),'a stack of 5') eq(got[3],'1 | 1 | --- | --- | '..m(150)..' | '..m(150),'a single one') M.set_full_parts(false)
ok(t.headCells[ps].shown and t.headCells[bs].shown,'shown') local w=0 for _,c in pairs(t.headCells) do if c.shown then w=w+(c.wide or 0) end end
-- sorting by the stack price
t:SetSort(ps) eq(t.rows[1].record.buyout_price,150) t:SetSort(-ps) eq(t.rows[1].record.buyout_price,2000)
-- only single items: the columns stay
t=search{{12360,1,100,150},{12360,1,100,160}} for _,c in ipairs{b1,bs,p1,ps} do ok(t.headCells[c].shown,'always there') end
-- two items: the prices of one are folded into a row with the total
t=search{{12360,20,1000,2000},{12360,5,400,600},{12784,1,100,150}} for k in pairs(t.expanded) do t.expanded[k]=nil end t:SetSort(1) local seen={} for _,r in ipairs(t.rows) do if r:IsShown() and r.record then seen[r.record.item_id]=plain(r.cells[q].text.text)..' of '..plain(r.cells[z].text.text) end end eq(seen[12360],'2 of ','mixed sizes') eq(seen[12784],'1 of 1')
t=search{{12360,20,1000,2000},{12360,20,1000,2100},{12784,1,100,150}} for k in pairs(t.expanded) do t.expanded[k]=nil end t:SetSort(1) local one for _,r in ipairs(t.rows) do if r:IsShown() and r.record and r.record.item_id==12360 then one=plain(r.cells[q].text.text)..' of '..plain(r.cells[z].text.text) end end eq(one,'2 of 20','one size')
t:SetSort(-z) eq(t.rows[1].record.count,20) t:SetSort(q) eq(t.rows[1].record.item_id,12784)
''')
print('stack price columns: ok')
