"""Runs aux's real files in a loose mock client and does one gateway search for 'arcanite'."""
import re,lupa.lua51 as lupa
from pathlib import Path
T=Path(__file__).resolve().parent; A=T.parent/'auxForever'; L=lupa.LuaRuntime(encoding='utf-8')
L.execute(r'''
strfind,strmatch,gsub,strlower,strupper,strsub,strlen,format,strrep,gmatch,strbyte,strchar=string.find,string.match,string.gsub,string.lower,string.upper,string.sub,string.len,string.format,string.rep,string.gmatch,string.byte,string.char
tinsert,tremove,sort,floor,ceil,min,max,abs,mod,date,time,sin,cos=table.insert,table.remove,table.sort,math.floor,math.ceil,math.min,math.max,math.abs,math.fmod,os.date,os.time,function(x) return math.sin(math.rad(x)) end,function(x) return math.cos(math.rad(x)) end
function wipe(t) for k in pairs(t) do t[k]=nil end return t end
function strsplit(d,s) local t={} for p in (s..d):gmatch('(.-)'..d) do t[#t+1]=p end return unpack(t) end
function strtrim(s) return s:match('^%s*(.-)%s*$') end
now=1000 function GetTime() return now end function debugprofilestop() return now*1000 end
frames={} printed={}
local W={} local mt
local function new(kind,name,parent) local f=setmetatable({kind=kind,s={},ev={},shown=true,parent=parent,name=name},mt) if name then _G[name]=f end frames[#frames+1]=f return f end
mt={__index=function(t,k) local v=W[k] if v~=nil then return v end if type(k)=='string' and (k:match('^Create') or k:match('^Get%w+Texture$')) then return k:match('^Get') and W.GetThumbTexture or W.CreateTexture end if type(k)=='string' and k:match('^[A-Z]%l') then return function() end end end}
function W:SetScript(e,f) self.s[e]=f end function W:HookScript(e,f) end function W:GetScript(e) return self.s[e] end
function W:RegisterEvent(e) self.ev[e]=true end function W:UnregisterEvent(e) self.ev[e]=nil end
function W:GetWidth() return self.w or 800 end W.GetHeight=function(self) return self.h or 500 end
function W:GetSize() return 800,500 end function W:GetLeft() return 0 end function W:GetRight() return 800 end function W:GetTop() return 500 end function W:GetBottom() return 0 end
function W:GetCenter() return 400,250 end function W:GetEffectiveScale() return 1 end function W:GetScale() return 1 end function W:GetAlpha() return 1 end
function W:IsShown() return self.shown end function W:IsVisible() return self.shown end
function W:Show() self.shown=true end function W:Hide() self.shown=false end function W:SetShown(v) self.shown=v end
function W:SetText(t) self.text=t end function W:GetText() return self.text or '' end function W:GetStringWidth() return 20 end W.GetStringHeight=W.GetStringWidth
function W:CreateTexture() return new('Texture',nil,self) end W.CreateFontString=W.CreateTexture W.CreateMaskTexture=W.CreateTexture W.CreateAnimationGroup=W.CreateTexture W.CreateAnimation=W.CreateTexture
function W:GetFontString() self.fs=self.fs or new('fs') return self.fs end function W:SetFontString(f) self.fs=f end
function W:GetName() return self.name end function W:GetParent() return self.parent end function W:GetFont() return 'x',12,'' end
function W:GetThumbTexture() self.th=self.th or new('t') return self.th end W.GetNormalTexture=W.GetThumbTexture W.GetPushedTexture=W.GetThumbTexture W.GetHighlightTexture=W.GetThumbTexture
function W:GetFrameLevel() return 1 end function W:GetPoint() return 'CENTER',UIParent,'CENTER',0,0 end function W:GetNumPoints() return 1 end function W:GetChecked() return false end function W:GetNumber() return tonumber(self.text) or 0 end
function W:GetObjectType() return self.kind end function W:GetVerticalScroll() return 0 end function W:GetValue() return 0 end function W:GetMinMaxValues() return 0,0 end function W:GetMaxLines() return 100 end function W:GetNumRegions() return 0 end function W:GetRegions() end function W:GetChildren() end
function CreateFrame_(k,n,p,t) local f=new(k,n,p) if n and t and t:find('Scroll') then for _,x in ipairs{'ScrollBar','ScrollBarScrollUpButton','ScrollBarScrollDownButton'} do new('x',n..x,f) end end return f end
CreateFrame=CreateFrame_
UIParent=new('Frame','UIParent') GameTooltip=new('GameTooltip','GameTooltip') ItemRefTooltip=new('GameTooltip') Minimap=new('Frame')
DEFAULT_CHAT_FRAME={AddMessage=function(_,m) printed[#printed+1]=m end}
function CreateColor(r,g,b,a) return {r=r,g=g,b=b,a=a} end
function hooksecurefunc() end SlashCmdList={} UISpecialFrames={} StaticPopupDialogs={} function PlaySound() end SOUNDKIT=setmetatable({},{__index=function() return 1 end})
LIGHTYELLOW_FONT_COLOR_CODE='' FONT_COLOR_CODE_CLOSE='|r' ITEM_QUALITY_COLORS={} for i=0,7 do ITEM_QUALITY_COLORS[i]={r=1,g=1,b=1,hex='|cffffffff'} end
function GetRealmName() return "Test'Realm" end function UnitName() return 'Dorn' end function UnitFactionGroup() return 'Alliance' end function UnitLevel() return 60 end function UnitGUID() return 'Player-1-0000AB' end function UnitClass() return 'Paladin','PALADIN',2 end
function GetMoney() return 1e6 end function issecretvalue() return false end function InCombatLockdown() return false end function IsShiftKeyDown() return false end IsControlKeyDown,IsAltKeyDown,IsModifierKeyDown=IsShiftKeyDown,IsShiftKeyDown,IsShiftKeyDown
function GetCursorPosition() return 0,0 end function GetLocale() return 'enUS' end function GetBuildInfo() return '1.60.1','1','x',16001 end
function FauxScrollFrame_Update() end function FauxScrollFrame_GetOffset(f) return f.offset or 0 end function FauxScrollFrame_SetOffset(f,o) f.offset=o end
Enum=setmetatable({},{__index=function(t,k) local v=setmetatable({},{__index=function(t2,k2) local n=0 for _ in pairs(t2) do n=n+1 end rawset(t2,k2,n) return n end}) rawset(t,k,v) return v end})
items={[12360]='Arcanite Bar',[12784]='Arcanite Reaper',[11144]='Truesilver Rod',[16206]='Arcanite Rod',[12761]='Plans: Arcanite Reaper'}
C_Item={GetItemInfo=function(i) local id=tonumber(i) or tonumber(tostring(i):match('item:(%d+)')) local n=items[id] if n then return n,'|cffffffff|Hitem:'..id..'::::::::60:::::|h['..n..']|h|r',1,60,55,'Trade Goods','Trade Goods',20,'',134000,100,7,0 end end,
 GetItemInfoInstant=function(i) local id=tonumber(i) or tonumber(tostring(i):match('item:(%d+)')) return id,'Trade Goods','Trade Goods','',134000,7,0 end}
C_Container={} C_Timer={After=function() end} C_CVar={GetCVar=function() end} C_AddOns={LoadAddOn=function() end} C_AuctionHouse=setmetatable({},{__index=function() return function() end end})
C_ChatInfo={RegisterAddonMessagePrefix=function() return true end,SendAddonMessage=function(p,t) sent=t end}
C_GameRules={IsGameRuleActive=function() return false end}
AuctionCategories={}
C_Item.GetItemQualityColor=function() return 1,1,1,'ffffffff' end C_Sound={PlaySound=function() end}
function GetItemInfo(i) local id=tonumber(i) or tonumber(tostring(i):match('item:(%d+)')) local n=items[id] if n then return n,'item:'..id..':0:0:0',1,55,'Trade Goods','Trade Goods',20,'','Interface\\Icons\\x' end end
function GetItemQualityColor() return 1,1,1,'|cffffffff' end
TooltipDataProcessor={AddTooltipPostCall=function() end} TooltipUtil={} Settings=setmetatable({},{__index=function() return function() return setmetatable({},{__index=function() return function() end end}) end end}) C_TooltipInfo={} C_MerchantFrame={}
function GetInventoryItemLink() end function GetNumSpellTabs() return 0 end
setmetatable(_G,{__index=function(_,k) if type(k)=='string' and k:match('^aux') and k:match('%d') then local f=CreateFrame('x') rawset(_G,k,f) return f end if type(k)=='string' and k:match('^[A-Z][A-Z0-9]*_[A-Z0-9_]+$') and not k:match('^AUX') then return '%s' end end})
''')
L.execute((T/'saved/auxForever.lua').read_text(encoding='utf-8'))
NS=L.eval('{}'); load=L.eval('function(s,n,ns) return assert(loadstring(s,n))("auxForever",ns) end')
toc=[l.strip().replace('\\','/') for l in (A/'auxForever.toc').read_text(encoding='utf-8').splitlines() if l.strip() and not l.startswith('#')]
for f in toc: load((A/f).read_text(encoding='utf-8-sig').removeprefix('\ufeff'),'@'+f,NS)
print('loaded',len(toc))
g=L.globals(); g.NS=NS
L.execute(r'''
function fire(e,...) for i=1,#frames do local f=frames[i] if f.ev[e] and f.s.OnEvent then f.s.OnEvent(f,e,...) end end end
function tick() now=now+.4 for i=1,#frames do local f=frames[i] if f.s.OnUpdate and f.shown then local ok,e=xpcall(function() f.s.OnUpdate(f,.4) end,debug.traceback) if not ok then err=e end end end end
for _,e in ipairs{{'ADDON_LOADED','auxForever'},{'PLAYER_LOGIN'},{'AUCTION_HOUSE_SHOW'}} do local ok,m=xpcall(function() fire(e[1],e[2]) end,debug.traceback) if not ok then print(e[1],m) end end
''')
L.execute(r'''
local get=loadstring("local n,ns=... ns(n) return getfenv(1)")
S=assert(loadstring("select(2,...) 'aux.tabs.search' return _M"))('x',NS)
X=assert(loadstring("select(2,...) 'aux' return _M"))('x',NS)
''')
L.execute(r'''
local function pg() local n=0 for i=1,50 do local ids={12360,12784,11144,16206,12761} local id=ids[i%4+1]
 fire('CHAT_MSG_ADDON','OctoAux',('R;%d;%d;%d;%d;%d;%d;%d;0;0;%d;0;0;0;0;Seller%d'):format(1000+i,id,i%3+1,5000*i,0,i%5==0 and 0 or 7000*i,3600000*(i%9),i,i%7)) end end
for i,t in ipairs(X.tab_info) do print(i,t.name) end
local ok,e=xpcall(function() X.tab_info[1].OPEN() end,debug.traceback) if not ok then print('open:',e) end
X.account_data.full_search=true
S.set_filter('arcanite')
ok,e=xpcall(function() S.execute() end,debug.traceback) if not ok then print('exec:',e) end
for i=1,12 do tick() if sent then print('sent',sent) local q=sent sent=nil fire('CHAT_MSG_ADDON','OctoAux','H;Q;50;50') pg() fire('CHAT_MSG_ADDON','OctoAux','E;Q') end if err then print('ERROR',err) err=nil end end
local c=S.current_search() local r1=c.table.rows[1] print('first row:',r1.cells[1].text.text,(r1.cells[3].text.text or ''):gsub('|','!'),r1.cells[3].icon~=nil,r1.record.texture) print('records',#c.records,'complete',c.complete,'visible rows',(function() local n=0 for _,r in ipairs(c.table.rows) do if r:IsShown() then n=n+1 end end return n end)(),'of',#c.table.rows)
''')
print(list(L.globals().printed.values()))
L.execute(r'''
print('--- every imported item through recording')
local H=assert(loadstring("select(2,...) 'aux.core.history' return _M"))('x',NS)
local keys,bad={},0 for k in pairs(X.faction_data.history) do keys[#keys+1]=k end
for _,k in ipairs(keys) do
 local ok,e=xpcall(function() H.process_price(k,12345,5) H.record_view(k,{100,5,200,3}) H.value(k) H.latest(k) end,debug.traceback)
 if not ok then bad=bad+1 if bad<3 then print(k,e) end end end
print('items',#keys,'errors',bad)
''')
L.execute(r'''
print('--- odd rows')
local base={2001,12360,5,5000,0,70000,3600000,0,0,77,0,0,0,0,'Bob'}
local function try(name,ch,setup)
 local r={} for i,v in ipairs(base) do r[i]=v end for i,v in pairs(ch) do r[i]=v end
 err=nil if setup then setup() end
 S.set_filter('arcanite') local ok,e=xpcall(function() S.execute() end,debug.traceback) if not ok then print(name,'exec',e) end
 for i=1,40 do tick() if sent then sent=nil fire('CHAT_MSG_ADDON','OctoAux','H;Q;1;1') for k=1,#r do r[k]=tostring(r[k]) end fire('CHAT_MSG_ADDON','OctoAux','R;'..table.concat(r,';')) fire('CHAT_MSG_ADDON','OctoAux','E;Q') end end
 local c=S.current_search() local n=0 for _,x in ipairs(c.table.rows) do if x:IsShown() then n=n+1 end end
 print(name,'records',#c.records,'complete',c.complete,'incomplete',c.incomplete,'rows',n,err and ('ERR '..err:sub(1,400)) or '')
end
try('plain',{}) try('no owner',{[15]=''}) try('bid',{[8]=99,[9]=6000,[5]=300}) try('my bid',{[8]=171,[9]=6000}) try('mine',{[10]=171}) try('no buyout',{[6]=0})
try('no owner no buyout',{[6]=0,[15]=''}) try('time -1',{[7]=-5}) try('enchant',{[11]=1900}) try('random',{[12]=1200}) try('suffix',{[13]=55}) try('charges -1',{[14]=-1}) try('unknown item',{[2]=99999}) try('start 0',{[4]=0})
for i,m in ipairs(printed) do if i>2 then print(m) end end
''')
