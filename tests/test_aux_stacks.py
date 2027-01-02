"""Posting in stacks: the plan for the bags, a whole batch from one click, stopping, the fallback when the
game wants a click for each post, and the sliders."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
for CASE in ('direct','sold','wrong price','blocked','refused','silent','plan','gear'):
  exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
  L.globals().CASE=CASE
  L.execute(r'''
local function ok(c,m) if not c then error(m or 'failed',2) end end
local function eq(a,b,m) if a~=b then error((m or '')..': '..tostring(a)..' instead of '..tostring(b),2) end end
local function env(n) return assert(loadstring("select(2,...) '"..n.."' return getfenv(1)"))('x',NS) end
local K,P=env'aux.core.stack',env'aux.tabs.post'
-- the plan, checked by carrying it out
local function plan(counts,free,size,wanted,most)
 local slots,empties,bag={}, {}, {}
 for i,c in ipairs(counts) do slots[i]={count=c,slot=i} bag[i]=c end
 for i=1,free do empties[i]=#counts+i bag[#counts+i]=0 end
 local before=0 for _,c in pairs(bag) do before=before+c end
 local moves,made=K.plan(slots,empties,size,wanted,most or 20)
 local after,exact=0,0
 for _,m in ipairs(moves) do ok(m.amount>0 and bag[m.from]>=m.amount,'takes what is there') bag[m.from]=bag[m.from]-m.amount bag[m.to]=bag[m.to]+m.amount ok(bag[m.to]<=(most or 20),'fits') end
 for _,c in pairs(bag) do after=after+c if c==size then exact=exact+1 end end
 eq(after,before,'nothing lost') ok(exact>=math.min(made,wanted),'made as said') return made,#moves
end
eq(plan({20},4,5,4),4) eq(plan({17},9,5,3),3) eq(select(2,plan({5,20},9,5,1)),0,'already there')
eq(plan({3,3},0,5,1),1,'joined') eq(plan({3,1},5,5,1),0,'too few') eq(plan({20},0,5,2),0,'no room') eq(plan({20,8},0,10,1),1,'excess moved')
eq(plan({20,20},1,20,2),2) eq(plan({18,20},0,10,2),0) eq(plan({7,7,7},2,10,2),2) eq(plan({1,1,1},0,1,3),3)
math.randomseed(4) for i=1,3000 do local c={} for k=1,math.random(5) do c[k]=math.random(20) end plan(c,math.random(0,3),math.random(20),math.random(6)) end
-- limits and price
eq(P.stack_limit({commodity=true,max_stack=20},50),20) eq(P.stack_limit({commodity=true,max_stack=20},7),7) eq(P.stack_limit({max_stack=20},50),1,'not a trade good: one at a time')
C_AuctionHouse.SupportsCopperValues=function() return true end
eq(P.stack_price(466.7,5),2330,'whole copper for each item')
-- a bag of 12 Arcanite Bars and the auction house
HOURS='Hours' C_Item.DoesItemExist=function(l) return bag[l.s]~=nil end
bag={[1]={12360,12}} local cursor local posts,lose={},nil
ItemLocation={CreateFromBagAndSlot=function(_,b,s) return {s=s,IsValid=function() return true end} end}
local C=C_Container
C.GetContainerNumSlots=function(b) return b==0 and 6 or 0 end C.GetContainerNumFreeSlots=function() return 1,0 end
C.GetContainerItemLink=function(b,s) local i=b==0 and bag[s] return i and (C_Item.GetItemInfo(i[1]) and select(2,C_Item.GetItemInfo(i[1]))) or nil end
C.GetContainerItemInfo=function(b,s) local i=b==0 and bag[s] return i and {stackCount=i[2],isLocked=false,iconFileID=1} or nil end
C.GetContainerItemDurability=function() end
C.SplitContainerItem=function(b,s,n) ok(not cursor) bag[s][2]=bag[s][2]-n cursor={bag[s][1],n} end
C.PickupContainerItem=function(b,s) if cursor then if bag[s] then bag[s][2]=bag[s][2]+cursor[2] else bag[s]=cursor end cursor=nil else cursor=bag[s] bag[s]=nil end end
function CursorHasItem() return cursor~=nil end function ClearCursor() cursor=nil end
local H=C_AuctionHouse
H.IsSellItemValid=function() return true end H.GetItemCommodityStatus=function() return Enum.ItemCommodityStatus.Commodity end
H.GetAvailablePostCount=function(l) if CASE=="gear" then return 99 end return bag[l.s] and bag[l.s][2] or 0 end H.CalculateCommodityDeposit=function() return 0 end
local in_click,mute=false,false
H.PostCommodity=function(loc,dur,n,unit)
 if not in_click then
  if CASE=='blocked' then fire('ADDON_ACTION_BLOCKED','auxForever','PostCommodity()') return false end
  if CASE=='refused' then fire('AUCTION_HOUSE_SHOW_ERROR',1) return false end
  if CASE=='silent' then return false end
 end
 if mute then return false end
 posts[#posts+1]={n=n,unit=unit,dur=dur,slot=bag[loc.s][2],click=in_click}
 local take=lose or n for s=loc.s,loc.s+5 do local k=(s-1)%6+1 if bag[k] and take>0 then local x=math.min(take,bag[k][2]) bag[k][2]=bag[k][2]-x take=take-x if bag[k][2]==0 then bag[k]=nil end end end return false end
H.PostItem=function() error('PostItem used') end
-- the mock's number boxes and sliders
for _,b in ipairs{P.stack_size_input,P.stack_count_input} do local l=b.slider ok(l,'slider')
 b.SetNumber=function(self,n) if tostring(n)~=self.text then self.text=tostring(n) if self.busy then return end self.busy=true self.change(self) self.busy=nil end end
 l.SetMinMaxValues=function(self,a,z) self.lo,self.hi=a,z self:SetValue(self.v or a) end l.SetValue=function(self,v) v=math.max(self.lo or v,math.min(self.hi or v,v)) if v~=self.v then self.v=v self.s.OnValueChanged(self,v) end end end
-- the listings the server answers with
local own={} local asked=0
local function run(n) for i=1,n or 12 do tick() fire('BAG_UPDATE') fire('BAG_UPDATE_DELAYED') if sent then asked=asked+1 ok(sent:match('^Q;'),'only searches are sent: '..sent) sent=nil
 fire('CHAT_MSG_ADDON','OctoAux','H;Q;'..(#own+1)..';'..(#own+1)) fire('CHAT_MSG_ADDON','OctoAux','R;900;12360;20;5;0;20000;3600000;0;0;77;0;0;0;0;Bob')
 for i,o in ipairs(own) do fire('CHAT_MSG_ADDON','OctoAux',('R;%d;12360;%d;5;0;%d;3600000;0;0;171;0;0;0;0;Dorn'):format(910+i,o[1],o[2])) end
 fire('CHAT_MSG_ADDON','OctoAux','E;Q') end end ok(not err,err) end
X.set_tab(3) ok(P.next_item_after('',nil),'in the list')
local Z,B=P.stack_size_input,P.stack_count_input
local function click() in_click=true P.post_auction() in_click=false end
local function reason() return P.disabled_reason() or '' end
local function button() P.update_item_configuration() return (P.post_button.fs and P.post_button.fs.text or P.post_button.text or ''):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r','') end
local function said(text) for _,m in ipairs(printed) do if m:find(text,1,true) then return true end end return false end
local function fill(b,size,count) bag=b P.update_inventory_records(true) P.update_item(P.next_item_after('',nil)) run() P.set_unit_start_price(400) P.set_unit_buyout_price(466) P.keep_player_price() P.set_buyout_selection() Z:SetNumber(size) B:SetNumber(count) run(6) eq(reason(),'') posts={} end
local function left() local n=0 for _,i in pairs(bag) do n=n+i[2] end return n end
if CASE~='direct' then X.account_data.post_direct=false end
if CASE=='direct' then
 local D=X.account_data D.stacks_checked=true
 local need=true local real=H.PostCommodity H.PostCommodity=function(...) if need and not in_click then fire('ADDON_ACTION_BLOCKED','auxForever','PostCommodity()') return false end return real(...) end
 -- right: known from then on, one click for each stack, nothing split
 fill({{12360,20}},5,3) own={{5,2330}} click() eq(#posts,1,'the first click posts') eq(posts[1].slot,20,'from the whole stack') run(40) ok(D.post_direct==true,'works') ok(said('no longer split')) eq(button(),'Click to post 2 of 3')
 click() eq(#posts,2) run(12) click() eq(#posts,3) run(20) eq(posts[3].slot,10) eq(left(),5) eq(P.batch_progress(),nil)
 own={} fill({{12360,12}},5,2) local before=asked click() eq(#posts,1) run(12) click() eq(#posts,2) run(12) eq(asked,before+1,'not looked up again') eq(left(),2)
 -- small stacks still have to be joined
 fill({{12360,3},{12360,3}},5,1) click() eq(#posts,0) run(20) click() eq(#posts,1) run(20) eq(left(),1)
 -- listed wrong: split again from then on, posting goes on
 D.post_direct=nil own={} fill({{12360,20}},5,2) own={{5,466}} click() run(40) ok(D.post_direct==false) eq(#posts,1) eq(P.batch_progress(),nil) ok(said('not 5 for')) own={}
 fill({{12360,20}},5,2) click() eq(#posts,0,'split first') run(20) click() eq(#posts,1) eq(posts[1].slot,5) P.stop_batch() run(20)
 -- the whole stack leaves the bags
 D.post_direct=nil fill({{12360,20},{12360,20}},5,2) lose=20 click() run(20) ok(D.post_direct==false) eq(#posts,1) eq(P.batch_progress(),nil) eq(reason(),'') lose=nil
 -- refused: split, and the next click posts it
 D.post_direct=nil fill({{12360,20}},5,2) local r2=H.PostCommodity H.PostCommodity=function(loc,dur,n,...) if bag[loc.s][2]~=n then fire('AUCTION_HOUSE_SHOW_ERROR',1) return false end return r2(loc,dur,n,...) end
 click() run(20) eq(#posts,0) ok(D.post_direct==false) eq(button(),'Click to post 1 of 2') click() eq(#posts,1) run(20) click() eq(#posts,2) run(20) eq(left(),10) H.PostCommodity=r2
 -- no answer: never sent again
 D.post_direct=nil fill({{12360,20}},5,2) mute=true click() run(40) ok(D.post_direct==false) eq(P.batch_progress(),nil) mute=false eq(left(),20)
 -- not found in the listings: still not known, the rest is split
 D.post_direct=nil own={} fill({{12360,20}},5,2) click() eq(#posts,1) run(40) eq(D.post_direct,nil) eq(button(),'Click to post 2 of 2') click() run(20) eq(#posts,2) eq(posts[2].slot,5)
 return
end
if CASE=='gear' then
 -- gear: one call for all, as before; a stackable item that is no trade good: one unit at a time
 local real,calls=C_Item.GetItemInfo,{} local one=true
 C_Item.GetItemInfo=function(i) local t={real(i)} if t[1] and one then t[8]=1 end return unpack(t,1,13) end NS.compat.GetItemInfo=C_Item.GetItemInfo
 X.account_data.items={} X.account_data.item_ids={}
 H.GetItemCommodityStatus=function() return Enum.ItemCommodityStatus.Item end H.CalculateItemDeposit=function() return 0 end
 H.PostItem=function(loc,dur,n,bid,buyout) calls[#calls+1]={n=n,bid=bid,buyout=buyout,held=bag[loc.s][2]} for s=1,6 do if n>0 and bag[s] then n=n-1 bag[s][2]=bag[s][2]-1 if bag[s][2]==0 then bag[s]=nil end end end return false end
 fill({{12784,1},{12784,1},{12784,1}},1,2) P.set_unit_start_price(400) eq(P.sold_in_stacks(P.selected_item),false) eq(button(),'Post 2 items') click() run(20) eq(#calls,1) eq(calls[1].n,2) eq(calls[1].bid,400) eq(calls[1].buyout,466) eq(left(),1)
 one=false calls={} X.account_data.stacks_checked=true
 bag={{12360,3}} P.update_inventory_records(true) P.selected_item=nil P.update_item(P.next_item_after('',nil)) run() P.set_unit_start_price(0) P.set_unit_buyout_price(50) P.keep_player_price() P.set_buyout_selection() eq(Z.max_value,1) B:SetNumber(2) run(6) click() run(30)
 eq(#calls,2) for _,c in ipairs(calls) do eq(c.n,1) eq(c.held,1,'from a stack of one') eq(c.buyout,50) end eq(left(),1) return
end
if CASE=='plan' then
 -- sliders and boxes
 fill({{12360,12}},5,2) eq(Z:GetNumber(),5) eq(Z.slider.v,5) eq(Z.slider.hi,12,'no more than in the bags') eq(B.slider.hi,2) eq(B.slider.v,2)
 Z.slider:SetValue(3) eq(Z:GetNumber(),3) eq(B:GetNumber(),4,'as many as fit') eq(B.slider.hi,4) eq(B.slider.v,4) eq(P.read_settings().stack_size,3,'kept')
 B.slider:SetValue(2) eq(B:GetNumber(),2) eq(Z:GetNumber(),3) Z.s.OnMouseWheel(Z,1) eq(Z:GetNumber(),4) eq(Z.slider.v,4) Z.slider.s.OnMouseWheel(Z.slider,-1) eq(Z:GetNumber(),3)
 B:SetNumber(99) eq(B:GetNumber(),4,'bounded') eq(B.slider.v,4) B.minus.s.OnClick() eq(B.slider.v,3) for i=1,9 do B.minus.s.OnClick() end eq(B:GetNumber(),1)
 fill({{12360,20},{12360,15}},20,1) eq(Z.slider.hi,20,'a full stack at most')
 button() local function over() button() return (P.leftover_label.text or ''):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|cn.-:',''):gsub('|r','') end
 eq((over()),"15 left over, won't be posted") Z:SetNumber(17) eq((over()),"1 left over, won't be posted") Z:SetNumber(7) eq((over()),'') B:SetNumber(2) eq((over()),"21 left over, won't be posted")
 -- Use all: the largest size without leftovers (35 = 2 lots in the bags -> 2 x 17 leaves 1, 5 x 7 none)
 eq(P.even_size(27,20),9) eq(P.even_size(40,20),20) eq(P.even_size(12,20),12) eq(P.even_size(34,20),17) eq(P.even_size(23,20),1) eq(P.even_size(1,20),1)
 for held=1,200 do local z=P.even_size(held,20) eq(held%z,0) for k=z+1,math.min(held,20) do ok(held%k~=0,'the largest') end end
 local U=P.use_all_button button() ok(U.aux_enabled,'on') ok(P.use_all_tip():match('5 × 7'),P.use_all_tip()) U.s.OnClick(U) eq(Z:GetNumber(),7) eq(B:GetNumber(),5) eq((over()),'') ok(not U.aux_enabled,'nothing to change')
 B:SetNumber(2) button() ok(U.aux_enabled) U.s.OnClick(U) eq(Z:GetNumber(),7) eq(B:GetNumber(),5,'same size, all stacks')
 -- the reading stopped: a warning, but the last price can be posted; not once a price is typed
 eq(P.price_warning(),nil) P.refresh_entries() eq(reason(),'Reading the listings...') env'aux.core.scan'.abort() for i=1,3 do tick() end eq(reason(),'') P.validate_parameters() ok((P.post_message.text or ''):find('may be old',1,true),P.post_message.text) ok(P.post_button.aux_enabled,'can post')
 P.keep_player_price() P.validate_parameters() ok(not (P.post_message.text or ''):find('may be old',1,true)) run(20)
 -- the listings: a row for each stack size, with the price of the whole stack
 local key=P.selected_item.key local shown local set=P.buyout_listing.SetData P.buyout_listing.SetData=function(self,rows) shown=rows end
 local mem=P.buyout_records if mem then mem[key]={} end
 local base={price_key=key,item_key=key,unit_blizzard_bid=1,duration=3,owner='Bob',auction_count=1}
 for _,a in ipairs{{20,2000},{20,2000},{5,500},{20,1990},{1,150}} do local r={} for k,v in pairs(base) do r[k]=v end r.count,r.buyout_price,r.unit_buyout_price=a[1],a[2],a[2]/a[1] P.record_auction(r) end
 P.update_auction_listings() local function plain(v) return (tostring(v):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|cn.-:',''):gsub('|r',''):gsub('|T.-|t','')) end
 local got={} for _,r in ipairs(shown) do eq(#r.cols,6) got[plain(r.cols[1].value)..' × '..plain(r.cols[2].value)..' '..(r.record.unit_price or 0)]=plain(r.cols[4].value) if r.record.unit_price==100 then eq(plain(r.cols[5].value),'1s 00c','per item, next to the percentage') end end
 local money=assert(loadstring("select(2,...) 'aux.util.money' return _M"))('x',NS)
 money.set_full_parts(true) eq(got['2 × 20 100'],plain(money.to_string(2000,true)),'two stacks of 20') eq(got['1 × 5 100'],plain(money.to_string(500,true)),'a stack of 5 at the same price') eq(got['1 × 20 99.5'],plain(money.to_string(1990,true)),'the real total') eq(got['1 × 1 150'],plain(money.to_string(150,true)),'a single one')
 money.set_full_parts(false) P.buyout_listing.SetData=set
 -- several full stacks: the game's own count is that of one bag stack
 fill({{12360,20},{12360,20},{12360,20}},20,3) eq(B.slider.hi,3,'all full stacks') eq(B:GetNumber(),3) Z:SetNumber(10) eq(B.slider.hi,6) Z:SetNumber(20) eq(B:GetNumber(),3)
 eq(P.check_stack({size=5,total=2330},{{auction_id=1,count=5,buyout_price=2330}},{}),true) eq(P.check_stack({size=5,total=2330},{{auction_id=1,count=20,buyout_price=9}},{[1]=true}),nil,'an older auction')
 return
end
if CASE=='wrong price' then
 own={} fill({{12360,12}},5,2) own={{5,466}} click() run(30) eq(#posts,1,'no second stack') ok(reason():match('^Stopped: listed as 5'),reason()) click() run(20) eq(#posts,1) ok(not X.account_data.stacks_checked) return
end
if CASE=='sold' then
 -- one click, two stacks of 5, 2 left; the first is looked up once
 fill({{12360,5},{12360,7}},5,2) ok(button():match('^Post 2 × 5 for 23.* 30.* a stack$'),button())
 fill({{12360,12}},5,1) eq(button(),'Make a stack of 5') fill({{12360,12}},5,2) eq(button(),'Make first stack (2 × 5)')
 local before=asked own={{5,2330}} click() eq(#posts,0,'the stack is made first') run(2) ok((P.batch_progress() or ''):match('of 2'),'progress') run(40)
 eq(#posts,2,'both') for _,p in ipairs(posts) do eq(p.n,5) eq(p.unit,466) eq(p.slot,5,'from a stack of 5') end eq(left(),2) ok(said('Checked in the listings')) ok(X.account_data.stacks_checked)
 eq(asked,before+2,'one check, one refresh at the end') eq(P.get_unit_buyout_price(),466) eq(P.batch_progress(),nil) run(30) eq(#posts,2,'nothing more by itself')
 -- everything posted: the next item in the list, or nothing when that is off
 local two={{12360,5},{12784,3}} fill(two,5,1) eq(P.selected_item.item_id,12360) click() run(30) eq(P.selected_item and P.selected_item.item_id,12784,'next item')
 X.account_data.post_next=false fill({{12360,5},{12784,3}},5,1) click() run(30) eq(#posts,1) eq(P.selected_item,nil,'nothing selected') ok((P.post_message.text or ''):find('Posted',1,true),'still says so')
 fill({{12360,5},{12784,3}},5,1) bag[1]=nil run(3) eq(P.selected_item,nil,'also when it left the bags')
 local N=P.next_item_checkbox local real=N.GetChecked N.GetChecked=function() return true end N.s.OnClick(N) eq(X.account_data.post_next,true) N.GetChecked=function() return false end N.s.OnClick(N) eq(X.account_data.post_next,false) N.GetChecked=real
 local set N.SetChecked=function(_,v) set=v end X.set_tab(1) X.set_tab(3) eq(set,false,'the box shows the setting') X.account_data.post_next=true X.set_tab(1) X.set_tab(3) eq(set,true) run()
 -- edits during a batch change nothing
 fill({{12360,20}},4,5) click() run(4) P.set_unit_buyout_price(1) Z:SetNumber(1) B:SetNumber(1) P.duration_dropdown.index=1 run(60)
 eq(#posts,5) for _,p in ipairs(posts) do eq(p.n,4) eq(p.unit,466,'price of the click') eq(p.dur,posts[1].dur) end eq(left(),0)
 -- Stop in the middle; a double-click is not a stop
 fill({{12360,20}},2,10) click() click() run(8) local n=#posts ok(n>=1 and n<10,'under way '..n) eq(button(),'Stop') click() run(20) ok(#posts<=n+1,'stopped') n=#posts eq(left(),20-2*n) eq(B:GetNumber(),10-n,'the rest is still set') run(20) eq(#posts,n)
 -- another item, tab or closing the auction house
 fill({{12360,20}},2,10) click() run(6) fire('AUCTION_HOUSE_CLOSED') n=#posts for i=1,20 do tick() fire('BAG_UPDATE') end ok(#posts<=n+1 and #posts<10,'closed') fire('AUCTION_HOUSE_SHOW') X.set_tab(3)
 fill({{12360,20}},2,10) click() run(6) X.set_tab(1) n=#posts run(20) ok(#posts<=n+1 and #posts<10,'other tab') X.set_tab(3) run()
 fill({{12360,20},{12784,3}},2,10) click() run(6) for _,r in ipairs(P.visible_inventory()) do if r.item_id==12784 then P.update_item(r) end end n=#posts run(20) ok(#posts<=n+1 and #posts<10,'other item') eq(P.selected_item.item_id,12784)
 -- bags full: 20 cannot be split
 local full={{12360,20}} for i=2,6 do full[i]={12761,1} end fill(full,5,2) click() run(12) eq(#posts,0) ok(said('No free bag space')) eq(left(),25)
 -- too few for the second stack
 fill({{12360,7}},5,1) B.text='2' click() run(20) eq(#posts,1) ok(said('Posted 1 of 2 × 5 Arcanite Bar. Not enough left')) eq(left(),2)
 -- no answer: never sent again
 fill({{12360,12}},5,2) mute=true local calls=0 local real=H.PostCommodity H.PostCommodity=function(...) calls=calls+1 return real(...) end click() run(40) eq(calls,1,'one try') ok(said('No answer from the auction house')) H.PostCommodity=real mute=false eq(left(),12)
 return
end
if CASE=='blocked' or CASE=='refused' then
 X.account_data.stacks_checked=true
 -- a ready stack: the first post is in the click, the second is turned down and waits
 fill({{12360,5},{12360,10}},5,3) click() eq(#posts,1,'in the click') run(20) eq(#posts,1) eq(button(),'Click to post 2 of 3') ok(P.stop_button.shown) eq(reason(),'') run(20) eq(#posts,1,'waits')
 if CASE=='blocked' then ok(said('wants a click for every stack')) else ok(said('refused this stack')) end
 P.set_unit_buyout_price(1) click() eq(#posts,2) run(12) eq(button(),'Click to post 3 of 3') click() run(12) eq(#posts,3) for _,p in ipairs(posts) do eq(p.unit,466) eq(p.n,5) ok(p.click) end eq(P.batch_progress(),nil) ok((P.post_message.text or ''):find('Posted 3 × 5',1,true),P.post_message.text)
 -- the next batch knows: only the next stack is made, then a click each
 fill({{12360,12}},4,3) click() run(20) eq(#posts,0) eq(K.count_exact('12360:0',4),1,'only the next one') eq(button(),'Click to post 1 of 3') click() eq(#posts,1) run(12) eq(K.count_exact('12360:0',4),2,'4 made, 4 left over') eq(button(),'Click to post 2 of 3') P.stop_button.s.OnClick() eq(P.batch_progress(),nil) run(12) eq(#posts,1,'dropped') eq(left(),8)
 -- one free slot is enough for a whole batch
 fill({{12360,20},{12784,1},{12784,1},{12784,1},{12784,1}},5,4) click() run(20) for i=1,4 do eq(#posts,i-1) eq(button(),'Click to post '..i..' of 4') local free=0 for s=1,6 do if not bag[s] then free=free+1 end end ok(free<=1 or i==4,'slots') click() run(20) end eq(#posts,4) for _,p in ipairs(posts) do eq(p.n,5) eq(p.slot,5) end
 -- the bags changed while it waited
 fill({{12360,12}},4,3) click() run(20) bag[1]=nil click() run(12) eq(#posts,0) ok(said('Your bags changed'))
 return
end
if CASE=='silent' then
 X.account_data.stacks_checked=true
 fill({{12360,5},{12360,10}},5,3) click() run(40) eq(#posts,1) eq(P.batch_progress(),nil,'ended') ok(said('Posted 1 of 3')) ok(said('No answer'))
 fill({{12360,10}},5,2) click() run(12) eq(button(),'Click to post 1 of 2') click() run(12) click() run(12) eq(#posts,2) eq(left(),0)
 -- a different number leaves the bags
 fill({{12360,20}},4,3) click() run(12) lose=7 click() run(20) eq(#posts,1) ok(reason():match('^Stopped: 7 left'),reason()) click() run(20) eq(#posts,1)
end
  ''')
print('posting in stacks: ok')
