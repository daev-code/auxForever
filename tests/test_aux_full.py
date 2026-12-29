"""aux searches in full by default; the Fast / Full switch only shows when it's on in Settings."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
L.execute(r'''
local function ok(c,m) if not c then error(m,2) end end
local D=X.account_data
ok(D.fast_search==false,'hidden from the start')
local real={} local points={}
X.tab_info[1].OPEN()
local F,U=S.fast_button,S.full_button
ok(F and U,'buttons')
local target; S.search_box.SetPoint=function(_,p,to) if p=='RIGHT' then target=to end end
local function look(on) S.update_fast_switch() ok(F.shown==on and U.shown==on,'shown '..tostring(on)) ok(target==(on and F or S.start_button),'search box reaches up to the right button') end
local q=assert(loadstring("select(2,...) 'aux.util.filter' return _M"))('x',NS).queries('arcanite')
look(false) ok(S.fast_choice(q)==false,'full')
D.full_search=false ok(S.fast_choice(q)==false,'an old saved Fast choice does not count while the switch is hidden')
-- a paused search: the box makes room for Resume
S.current_search().continuation=1 S.update_continuation() ok(target==S.resume_button and S.resume_button.shown,'resume') S.current_search().continuation=nil
-- the switch in Settings
local W=X.fast_search_switch ok(W,'setting') W.on_click() ok(D.fast_search==true,'on') look(true) ok(S.fast_choice(q)==true,'fast again')
U.s.OnClick(U) ok(D.full_search and S.fast_choice(q)==false,'Full clicked') F.s.OnClick(F) ok(S.fast_choice(q)==true,'Fast clicked')
W.on_click() ok(D.fast_search==false,'off') look(false) ok(S.fast_choice(q)==false,'full once more')
ok(not err,err)
''')
L.execute(r'''assert(X.account_data.post_undercut==true,'undercut on when the auction house opens') X.account_data.post_undercut=false fire('AUCTION_HOUSE_CLOSED') fire('AUCTION_HOUSE_SHOW') assert(X.account_data.post_undercut==true,'and on the next visit')''')
print('Fast / Full: ok')
