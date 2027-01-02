"""The totals of everything listed on the Auctions and Bids tabs."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
L.execute(r'''
local function ok(c,m) if not c then error(m or 'failed',2) end end
local function eq(a,b,m) if a~=b then error((m or '')..': '..tostring(a)..' instead of '..tostring(b),2) end end
local function env(n) return assert(loadstring("select(2,...) '"..n.."' return getfenv(1)"))('x',NS) end
local A,B,money=env'aux.tabs.auctions',env'aux.tabs.bids',env'aux.util.money'
local function plain(v) return (tostring(v or ''):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|cn.-:',''):gsub('|r',''):gsub('|T.-|t','')) end
local function m(n) return plain(money.to_string(n,true)) end
local function key(id) return {itemID=id,itemLevel=0,itemSuffix=0} end
-- your auctions: 20 at 1s each, 5 at 2s each, one sold for 7s, one with only a bid
local owned={{auctionID=1,itemKey=key(12360),status=0,quantity=20,buyoutAmount=100,timeLeftSeconds=3600},{auctionID=2,itemKey=key(12784),status=0,quantity=5,buyoutAmount=200,timeLeftSeconds=3600},
 {auctionID=3,itemKey=key(12784),status=1,quantity=1,buyoutAmount=700,timeLeftSeconds=3600},{auctionID=4,itemKey=key(11144),status=0,quantity=1,bidAmount=50,timeLeftSeconds=3600}}
Enum.AuctionStatus={Active=0,Sold=1}
C_AuctionHouse.GetNumOwnedAuctions=function() return #owned end C_AuctionHouse.GetOwnedAuctionInfo=function(i) return owned[i] end
C_AuctionHouse.CanCancelAuction=function() return true end C_AuctionHouse.GetCancelCost=function() return 0 end
A.scan_auctions() local sum=0 for _,r in ipairs(A.listing.records) do sum=sum+A.row_total(r) end eq(A.grand_total(),sum,'every row') eq(sum,3700)
A.update_controls() local s=plain(A.summary_label.text) eq(s:match('^4 auctions, total (.-): 1 sold$'),m(3700),s)
owned={} A.scan_auctions() A.update_controls() eq(A.summary_label.text,'No auctions')
-- bids: the highest on one, outbid on the other, which has no buyout
local bids={{auctionID=5,itemKey=key(12360),timeLeft=2,minBid=1100,bidAmount=1000,buyoutAmount=3000,bidder=UnitGUID('player')},{auctionID=6,itemKey=key(12784),timeLeft=2,minBid=600,bidAmount=500,bidder='other'}}
C_AuctionHouse.GetNumBids=function() return #bids end C_AuctionHouse.GetBidInfo=function(i) return bids[i] end
B.scan_auctions() eq(plain(B.total_label.text),'2 auctions, total bid '..m(1600)..', total buyout '..m(3000))
bids={bids[2]} B.scan_auctions() eq(plain(B.total_label.text),'1 auction, total bid '..m(600),'no buyout')
bids={} B.scan_auctions() eq(B.total_label.text,'','empty') ok(not err,err)
''')
print('totals on Auctions and Bids: ok')
