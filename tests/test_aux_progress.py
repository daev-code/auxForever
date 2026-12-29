"""What the Sniper says while it runs: pages, rate, round time, time left, countdown, waits, a lost answer,
Stop and switching mode in the middle of a round."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
L.execute(r'''
local function ok(c,m) if not c then error(m or 'failed',2) end end
local function eq(a,b,m) if a~=b then error((m or '')..': '..tostring(a)..' instead of '..tostring(b),2) end end
local N=assert(loadstring("select(2,...) 'aux.tabs.sniper' return getfenv(1)"))('x',NS)
local D=X.account_data D.sniper_ignored={} D.sniper_vendor_profit=500 D.sniper_mode='vendor' N.ROUND_PAUSE=2
X.set_tab(2)
local asked,sends=nil,0
local PAGES,cheap=4,{}
local function answer() local page=tonumber(asked:match('^Q;(%d+)')) asked=nil
 fire('CHAT_MSG_ADDON','OctoAux','H;Q;50;'..PAGES*50)
 for i=1,50 do local id=page*50+i fire('CHAT_MSG_ADDON','OctoAux',('R;%d;%d;20;5;0;%d;3600000;0;0;77;0;0;0;0;Bob'):format(id,i==1 and 12784 or 12360,cheap[id] or 5000)) end
 fire('CHAT_MSG_ADDON','OctoAux','E;Q') end
local function step(n) for i=1,n or 1 do tick() if sent then ok(single or sent:match('^Q;%d+;;'),'only the list is asked: '..sent) asked=sent sent=nil sends=sends+1 end end ok(not err,err) end
local function reach() for i=1,30 do if asked then return end step() end error('no request',2) end
local function plain(t) return ((t or ''):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r','')) end
local function line() local a,b=N.status() return a..'  '..b end
eq((N.status()),'Stopped') eq(N.progress_value(),0) eq(N.found_text(),'')
-- first round: page by page, no time left yet
cheap[60]=1000
N.start() reach() eq(line(),'Searching  page 1') eq(N.progress_value(),0) eq(N.seconds_left(),nil)
answer() step(2) reach() ok(line():match('^Searching  page 2 of 4  .  Arcanite Reaper and 1 more$') or line():match('page 2 of 4.*Arcanite Reaper and 1 more$'),line())
eq(N.progress_value(),.25) ok(N.progress_text():match('^Round 1  .*50 of 200 auctions.*50 in all$'),N.progress_text()) ok(not N.progress_text():match('left'))
answer() step() ok(N.found_text():match('^Found 1 this round, 1 since Start, the last just now$'),N.found_text()) eq(N.progress_value(),.5)
-- the lines on screen
step(2) ok(plain(N.status_label.text):match('^Searching   page 3 of 4'),N.status_label.text) ok(N.progress_label.text:match('100 of 200')) ok(plain(N.found_label.text):match('^Found 1'))
-- a stall: said with seconds, the bar stands still, the rate falls, nothing is asked again
local rate=tonumber(N.progress_text():match('([%d,]+)/s')) ok(rate and rate>1,N.progress_text())
local n=sends eq(N.stalled(),nil) step(12) local s,what=N.stalled() ok(s and s>4 and what=='the server',tostring(s)) ok(line():match('^Waiting  [45]s for the server: page 3 of 4$'),line())
eq(N.progress_value(),.5,'no made up progress') eq(sends,n) ok(tonumber(N.progress_text():match('([%d,]+)/s'))<rate,'measured rate') 
answer() step() eq(N.stalled(),nil) reach() answer() step(2)
-- the pause counts down, the round was timed
eq((N.status()),'Pausing') ok(line():match('next round in [12]s'),line()) ok(N.progress_text():match('^Round 1  .*took %d+s.*200 of 200 auctions'),N.progress_text()) eq(N.progress_value(),0)
-- second round: the time left, falling to nothing
reach() local left=N.seconds_left() ok(left and left>2,tostring(left)) ok(N.progress_text():match('^Round 2 .*about %d+s left'),N.progress_text()) ok(N.found_text():match('^Found 0 this round, 1 since Start'),N.found_text())
for i=1,3 do answer() step(2) reach() end ok(N.seconds_left()<left,'less left') ok(N.progress_text():match('350 in all'),N.progress_text())
ok(N.progress_details():match('Last full round: 200 auctions on 4 pages in %d+s'),N.progress_details()) ok(N.progress_details():match('Server answers: '))
-- switching mode in the middle: the round starts over, its old time does not count
N.set_mode('usual') eq(N.progress_value(),0) eq(N.seconds_left(),nil) N.set_mode('vendor') asked=nil
-- the late answer of the dropped page belongs to nobody
fire('CHAT_MSG_ADDON','OctoAux','H;Q;0;0') fire('CHAT_MSG_ADDON','OctoAux','E;Q') reach() ok(line():match('^Searching  page 1'),line()) eq(N.seconds_left(),nil)
answer() step(2) reach()
-- a lost answer ends the round with the reason
for i=1,60 do step() if not N.active then break end end ok(N.problem_text() and N.problem_text():match('^Last round stopped at page 2 of 4: the server stopped answering$'),tostring(N.problem_text())) eq((N.status()),'Pausing')
step(2) ok(plain(N.found_label.text):match('stopped answering'),N.found_label.text)
-- Stop
N.stop() eq((N.status()),'Stopped') eq(N.progress_value(),0) eq(N.stalled(),nil) eq(N.problem_text(),nil) ok(N.progress_text():match('^Checked 400 auctions in 2 rounds$') or N.progress_text():match('^Checked %d+ auctions in %d+ rounds$'),N.progress_text())
-- usual price mode: possible deals are opened one by one, by name
fire('CHAT_MSG_ADDON','OctoAux','H;Q;0;0') fire('CHAT_MSG_ADDON','OctoAux','E;Q') -- the lost answer, late
single=true PAGES=1 for i=1,50 do cheap[i]=1000 end D.sniper_profit=10 N.MIN_DAYS=99 N.set_mode('usual') N.start() asked=nil reach() eq(line(),'Searching  page 1') answer()
for i=1,10 do if N.checking and asked then break end step() end ok(N.checking,'checking') ok(asked:match('^Q;0;arcanite'),asked) ok(line():match('^Checking  Arcanite %a+ %(1 of %d%)$'),line()) eq(N.progress_value(),0)
step(8) ok(line():match('^Waiting  %ds for the server: Arcanite'),line()) eq(N.progress_value(),0) ok(N.progress_text():match('50 of 50 auctions'),N.progress_text()) N.stop()
''')
print('Sniper progress: ok')
