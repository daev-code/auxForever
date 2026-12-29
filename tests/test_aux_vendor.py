"""The vendor Sniper: profit per buyout for whole stacks, minimum profit, unknown vendor price, no buyout."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
L.execute(r'''
local function ok(c,m) if not c then error(m or 'failed',2) end end
local function eq(a,b,m) if a~=b then error((m or '')..': '..tostring(a)..' instead of '..tostring(b),2) end end
local N=assert(loadstring("select(2,...) 'aux.tabs.sniper' return getfenv(1)"))('x',NS)
local D=X.account_data
-- the rule: count, buyout, vendor price for one, minimum profit
eq(N.judge_stack(20,1000,100,500),1000,'stack of 20')
eq(N.judge_stack(20,1500,100,500),500,'exactly the minimum')
eq(N.judge_stack(20,1501,100,500),nil,'one copper short')
eq(N.judge_stack(1,50,100,500),nil,'one item, too little')
eq(N.judge_stack(20,0,100,1),nil,'no buyout')
eq(N.judge_stack(20,100,nil,1),nil,'vendor price unknown')
eq(N.judge_stack(20,100,0,1),nil,'no vendor price')
eq(N.judge_stack(20,2000,100,0),nil,'no profit')
-- vendor prices of the mock: 100 each, except one without and one not loaded
local real=C_Item.GetItemInfo
C_Item.GetItemInfo=function(i) local t={real(i)} local id=tonumber(i) or tonumber(tostring(i):match('item:(%d+)'))
 if id==12784 then t[11]=0 end if id==11144 then t[3]=0 end return unpack(t,1,13) end
NS.compat.GetItemInfo=C_Item.GetItemInfo
ok(D.sniper_mode=='usual' and D.sniper_vendor_profit==100,'defaults')
D.sniper_profit=777 D.sniper_ignored={}
X.set_tab(2)
N.set_mode('vendor') ok(N.vendor_mode(),'mode') ok(not N.percent_input.shown,'percent hidden')
eq(N.profit_setting(),'sniper_vendor_profit') D.sniper_vendor_profit=500
local rows={ -- id, item, count, buyout, owner number
 {1,12360,20,1000,77},  -- 20 x 100 - 1000 = 1000
 {2,12360,1,50,77},     -- cheap for one, but only 50
 {3,12360,20,0,77},     -- no buyout
 {4,12784,20,100,77},   -- no vendor price
 {5,11144,10,500,77},   -- gray, 500
 {6,12360,20,100,171},  -- the player's own
 {7,99999,20,100,77},   -- item the game does not know
 {8,12360,20,1501,77}}  -- 499
local queries={}
local function serve(list,n) for i=1,n or 40 do tick() if sent then queries[#queries+1]=sent sent=nil
 fire('CHAT_MSG_ADDON','OctoAux','H;Q;'..#list..';'..#list)
 for _,r in ipairs(list) do fire('CHAT_MSG_ADDON','OctoAux',('R;%d;%d;%d;5;0;%d;3600000;0;0;%d;0;0;0;0;Bob'):format(r[1],r[2],r[3],r[4],r[5])) end
 fire('CHAT_MSG_ADDON','OctoAux','E;Q') end end end
N.start() serve(rows)
ok(not err,err)
local function found() local t={} for _,d in ipairs(N.shown_deals()) do t[-d.auction_id]=d end return t end
local f=found()
ok(f[1] and f[5],'deals found') eq(f[1].deal_profit,1000) eq(f[5].deal_profit,500) eq(X.size(f),2,'only these')
eq(f[1].count,20) eq(f[1].buyout_price,1000,'whole stack price')
ok(queries[1]:match(';%-1;0$'),'grays asked for: '..queries[1])
for _,q in ipairs(queries) do ok(q:match('^Q;%d+;;'),'nothing opened on its own, nothing bought: '..q) end
-- the player's minimum counts at once
D.sniper_vendor_profit=600 N.settings_changed() eq(X.size(found()),1,'higher minimum') D.sniper_vendor_profit=500
-- sold
serve({rows[5],rows[2]}) f=found() ok(f[1].deal_gone and not f[5].deal_gone,'gone')
-- a full list keeps the best
N.clear_deals() local many={} for i=1,50 do many[i]={100+i,12360,20,1000+i,77} end
N.MAX_DEALS=10 serve(many) ok(#N.deals<=10,'capped')
local best=true for _,d in ipairs(N.deals) do if d.deal_profit<990 then best=false end end ok(best,'the best stay')
-- back: its own minimum, no vendor deals left
N.set_mode('usual') eq(#N.deals,0,'cleared') eq(D.sniper_profit,777) ok(N.percent_input.shown)
eq(N.profit_setting(),'sniper_profit') ok(not err,err)
''')
print('vendor Sniper: ok')
