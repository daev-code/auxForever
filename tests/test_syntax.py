import re,sys,lupa.lua51 as lupa
from pathlib import Path
L=lupa.LuaRuntime(encoding=None); f=L.eval('function(s,n) local ok,e=loadstring(s,n) return e end')
for a in [Path(__file__).resolve().parents[1]/'auxForever']:
    n=bad=0
    for p in a.rglob('*.lua'):
        n+=1; s=p.read_bytes().removeprefix(b'\xef\xbb\xbf'); e=f(s,p.name.encode())
        if e: bad+=1; print(a.name,e[:200])
    miss=[]
    def refs(base,file):
        t=file.read_text(encoding='utf-8-sig',errors='replace')
        items=[l.strip() for l in t.splitlines() if l.strip() and not l.startswith('#')] if file.suffix=='.toc' else re.findall(r'<(?:Script|Include)\s+file="([^"]+)"',t)
        for i in items:
            i=re.sub(r'\s*\[.*?\]','',i)
            q=file.parent/i.replace('\\','/')
            if not q.exists(): miss.append(i)
            elif q.suffix.lower()=='.xml': refs(base,q)
    refs(a,next(a.glob(a.name+'.toc')))
    print(a.name,'files',n,'syntax errors',bad,'missing',miss)
    if bad or miss: sys.exit(1)
