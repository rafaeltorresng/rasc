import json,random,subprocess,pathlib,os,re
from concurrent.futures import ThreadPoolExecutor
S=pathlib.Path('.'); R=pathlib.Path.home()/'rasc-ablation'; key=json.loads((S/'key.json').read_text())
env={k:os.environ[k] for k in('HOME','PATH','USER','TMPDIR') if k in os.environ}|{'LANG':'en_US.UTF-8'}
J=R/'judge'; J.mkdir(exist_ok=True)
def one(a):
    t,seed=a; ids=[i for i in key if key[i]['task']==t]; random.Random(seed).shuffle(ids); parts=[]
    for n,i in enumerate(ids):
        d=subprocess.run(['git','diff','--','.',':!docs',':!README.md',':!AGENTS.md',':!CONTRIBUTING.md'],cwd=R/'runs'/i,capture_output=True,text=True).stdout
        d=re.sub(r'^index .*\n','',d,flags=re.M); parts.append(f'<change id="{n+1}">\n{d}\n</change>')
    p=f"""Nine engineers were given the same task in the same Swift repository. Judge each change only by its diff. Be strict and use the whole scale; equal work gets equal scores.

<task>
{(S/f'{t}.txt').read_text()}
</task>

{chr(10).join(parts)}

Score each change, whole or half points:
- edge: correct in the edge cases, 0-2
- fit: small, and in the style of the code around it, 0-2
- words: the words people read, the comments and the changelog line are clear, true and short, 0-2

Reply with only JSON: [{{"id":1,"edge":0,"fit":0,"words":0,"why":"at most 20 words"}}, ...]"""
    o=subprocess.run(['claude','-p','--model','opus','--setting-sources','project','--strict-mcp-config','--disable-slash-commands','--no-session-persistence','--tools','','--output-format','json'],input=p,cwd=J,env=env,capture_output=True,text=True,timeout=900)
    r=json.loads(o.stdout); txt=r['result']; a=json.loads(txt[txt.index('['):txt.rindex(']')+1])
    return t,seed,r.get('total_cost_usd'),{ids[x['id']-1]:x for x in a}
with ThreadPoolExecutor(4) as e: res=list(e.map(one,[(t,s) for t in('T1','T2') for s in(1,2)]))
out={}
for t,s,c,m in res:
    print(t,s,c,len(m))
    for i,x in m.items(): out.setdefault(i,[]).append(x)
(S/'judge.json').write_text(json.dumps(out,indent=1))
