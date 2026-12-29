"""The price lines in item tooltips: no vendor line, darker colors."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
L.execute(r'''
local function ok(c,m) if not c then error(m or 'failed',2) end end
local T=assert(loadstring("select(2,...) 'aux.core.tooltip' return getfenv(1)"))('x',NS)
ok(X.character_data.tooltip.merchant_sell==false,'vendor line off') ok(T.muted('|cffffffff1|r x')=='|cff9e9e9e1|r x',T.muted('|cffffffff1|r x'))
-- turned off once; turned on again by the player it stays on
local saved=X.character_settings({tooltip={merchant_sell=true}}) ok(saved.tooltip.merchant_sell==false,'off once') saved.tooltip.merchant_sell=true X.character_settings(saved) ok(saved.tooltip.merchant_sell==true,'the player decides')
local lines={} local tip={AddLine=function(_,t,r) lines[#lines+1]={t,r} end}
T.history=T.history or {} local H=assert(loadstring("select(2,...) 'aux.core.history' return getfenv(1)"))('x',NS) H.M.latest=function() return 12345,0,60 end H.M.value=function() return 20000 end
T.is_auctionable=function() return true end T.M.is_auctionable=T.is_auctionable
T.extend_tooltip(tip,select(2,C_Item.GetItemInfo(12360)),1,{id=12360})
local value for _,l in ipairs(lines) do ok(not l[1]:find('^Vendor'),l[1]) if l[1]:find('^Value') then value=l end end ok(value and value[2]==.5,'value line')
local bright for r,g,b in value[1]:gmatch('|cff(%x%x)(%x%x)(%x%x)') do bright=true for _,p in ipairs{r,g,b} do ok(tonumber(p,16)<=159,value[1]) end end ok(bright,'colors kept')
''')
print('tooltip lines: ok')
