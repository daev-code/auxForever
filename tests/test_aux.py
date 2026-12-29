"""Prices and settings kept in the old format under a realm's name are taken over by the current version."""
import lupa.lua51 as lupa
from pathlib import Path
T=Path(__file__).resolve().parent; A=T.parent/'auxForever'; L=lupa.LuaRuntime(encoding='utf-8')
rd=lambda p:p.read_text(encoding='utf-8')
L.execute(r'''
strfind,strmatch,gsub,strlower,strupper,strsub,strlen,format=string.find,string.match,string.gsub,string.lower,string.upper,string.sub,string.len,string.format
tinsert,tremove,sort,floor,ceil,min,max,time,date=table.insert,table.remove,table.sort,math.floor,math.ceil,math.min,math.max,os.time,os.date
strsplit=nil
function wipe(t) for k in pairs(t) do t[k]=nil end return t end
function GetRealmName() return REALM end
function GetCurrentRegionName() return REGION end
C_GameRules={IsGameRuleActive=function() return false end}; Enum={GameRule={}}
function UnitName() return "Dorn" end
function UnitFactionGroup() return "Alliance" end
function issecretvalue() return false end
''')
main=rd(A/'auxForever.lua'); util=rd(A/'util.lua')
def run(region,realm):
    g=L.globals(); g.REGION=region; g.REALM=realm
    L.execute(rd(T/'saved/auxForever.lua'))
    NS=L.eval('{}'); loadf=L.eval('function(s,n,ns) return assert(loadstring(s,n))("auxForever",ns) end')
    loadf(rd(A/'libs/package.lua'),'package',NS)
    g.NS=NS
    # aux module pieces needed: util + migration + load body
    a=main.index('-- one character'); b=main.index('tab_info = {}')
    head="select(2, ...) 'aux'\nM.event={} M.coro_thread=function() end local post={DURATION_8=2} local gui={settle_theme=function(t) return t end}\nM.account_data=nil\n"
    loadf(util,'util',NS)
    loadf(head+main[a:b],'main',NS)
    env=L.eval("(function() local ns=NS; local f=loadstring(\"select(2,...) 'aux' return _M\"); return f('x',ns) end)()")
    env.event.AUX_LOADED()
    fd=env.faction_data
    n=sum(1 for _ in fd.history)
    loadf("select(2, ...) 'aux.util.info'",'info',NS)
    loadf(rd(A/'util/persistence.lua'),'persistence',NS)
    loadf(rd(A/'core/history.lua'),'history',NS)
    env.event.PLAYER_LOGIN()
    h=L.eval("(function() local f=loadstring(\"select(2,...) 'aux.core.history' return _M\"); return f('x',NS) end)()")
    bad=0;val=0
    for k in list(fd.history.keys()):
        v=h.value(k); val+=v is not None; bad+= not (v and v>0)
    print(region,repr(realm),'key',env.realm_key(),'prices',n,'readable',val,'bad',bad,'searches',len(list(env.realm_data.recent_searches)),'undercut',env.account_data.post_undercut,'daily tip',env.character_data.tooltip.daily)
    old=sum(1 for k in fd.history if h.today()-(h.last_seen_day(fd.history[k]) or 0)>90); print('  older than 90 days, will be forgotten by aux:',old)
    assert n==600 and val==600 and bad==0 and old==60 and h.value('1000:0')==5000
    assert len(list(env.realm_data.recent_searches))==3 and env.account_data.post_undercut
run(None,"Test'Realm"); run('US',"Test'Realm"); run('EU',"Test'Realm")
