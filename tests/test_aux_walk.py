"""Reads the tooltips of all items slowly in the background: how many, and how many in one frame."""
from pathlib import Path
s=(Path(__file__).parent/'aux_search.py').read_text(encoding='utf-8'); s=s[:s.index("L.execute(r'''\nlocal get=")]
s=s.replace("function debugprofilestop() return now*1000 end","work=0 function debugprofilestop() return work end")
s=s.replace("W.CreateFontString=W.CreateTexture","W.CreateFontString=W.CreateTexture function W:SetHyperlink() work=work+.3 reads=(reads or 0)+1 end",1)
s=s.replace("items={","known_all=true items={",1)
s=s.replace("local n=items[id] if n then return n,'|cffffffff|Hitem","local n=items[id] or (id and id<=30000 and 'Item '..id) if n then return n,'|cffffffff|Hitem",1)
s+="""
L.execute(r'''
reads=0 local total,worst,frames_used=0,0,0
for i=1,60000 do now=now+.01 reads=0 for j=1,#frames do local f=frames[j] if f.s.OnUpdate and f.shown then pcall(f.s.OnUpdate,f,.01) end end
 total=total+reads if reads>worst then worst=reads end if reads>0 then frames_used=frames_used+1 end if total>=29900 then break end end
print('tooltips read',total,'most in one frame',worst,'= ms',worst*.3,'frames',frames_used)
''')
"""
exec(compile(s,'walk','exec'))
