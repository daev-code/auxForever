"""The Filter Builder's category boxes, also when the game's auction window was loaded before aux could see it."""
import pathlib,sys
src=(pathlib.Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8')
exec(src[:src.index("L.execute(r'''\nlocal function pg()")])
L.execute(r'''
local function ok(c,m) if not c then error(m,2) end end local function eq(a,b,m) if a~=b then error((m or '')..': '..tostring(a)..' instead of '..tostring(b),2) end end
ALL='All' for _,b in ipairs{S.exact_checkbox,S.usable_checkbox} do b.SetChecked=function(self,v) self.on=v end b.GetChecked=function(self) return self.on or false end end
AuctionCategories={} X.tab_info[1].OPEN()
S.set_subtab(S.FILTER) eq(S.class_dropdown:GetIndex(),1,'only All yet')
-- the categories come later, and aux missed the moment
AuctionCategories={{name='Weapons',filters={{classID=2}},subCategories={{name='Axes',filters={{classID=2,subClassID=0}},subCategories={}},{name='Swords',filters={{classID=2,subClassID=7}},subCategories={}}}},
 {name='Armor',filters={{classID=4}},subCategories={{name='Plate',filters={{classID=4,subClassID=4}},subCategories={{name='Head',filters={{classID=4,subClassID=4,inventoryType=1}}}}}}},{name='Trade Goods',filters={{classID=7}},subCategories={}}}
S.set_subtab(S.RESULTS) S.set_subtab(S.FILTER)
local C,T,Z=S.class_dropdown,S.subclass_dropdown,S.slot_dropdown
eq(C:GetIndex(),1) ok(not T.shown,'no type for All') C:SetIndex(4) eq(C:GetText(),'Trade Goods') C:SetIndex(3) eq(C:GetText(),'Armor') ok(T.shown,'types of armor') T:SetIndex(2) eq(T:GetText(),'Plate') ok(Z.shown,'slots') Z:SetIndex(2) eq(Z:GetText(),'Head')
-- the choice reaches the search text and the server
local text=S.search_box:GetText() ok(text:lower():find('armor') and text:lower():find('plate') and text:lower():find('head'),'in the search: '..text)
S.execute() local q for i=1,6 do tick() q=q or sent end eq(q,'Q;0;;0;0;1;4;4;-1;0') ok(not err,err)
-- opening it again keeps what was chosen
S.set_subtab(S.RESULTS) S.set_subtab(S.FILTER) eq(C:GetText(),'Armor') eq(T:GetText(),'Plate') eq(Z:GetText(),'Head')
-- an exact search, as a right-click on an item makes it: the boxes stay, faded, and choosing one turns Exact off
S.set_subtab(S.RESULTS) S.search_box:SetText('arcanite bar/exact') S.set_subtab(S.FILTER) ok(S.exact_checkbox:GetChecked(),'exact') ok(C.shown and S.quality_dropdown.shown and S.min_level_input.shown,'still there') local faded C.SetAlpha=function(_,a) faded=a end S.exact_update() eq(faded,.4) ok(S.exact_note:GetText():find('not used'),'says why')
eq(S.search_box:GetText(),'arcanite bar/exact') C:SetIndex(4) ok(not S.exact_checkbox:GetChecked(),'off') eq(faded,1) eq(S.exact_note:GetText(),'') eq(S.search_box:GetText():lower(),'arcanite bar/trade goods')
S.search_box:SetText('arcanite bar/exact') S.load_builder() ok(S.exact_checkbox:GetChecked()) S.quality_dropdown:SetIndex(3) ok(not S.exact_checkbox:GetChecked(),'rarity too') ok(not err,err)
''')
print('categories: ok')
