import os,random,subprocess,json,pathlib,time
from concurrent.futures import ThreadPoolExecutor
S=pathlib.Path('.'); R=pathlib.Path.home()/'rasc-ablation'
runs=[(t,c,n) for t in('T1','T2') for c in 'ABC' for n in(1,2,3)]
random.seed(20261227); random.shuffle(runs)
ids=[f"w{random.randrange(16**5):05x}" for _ in runs]
(R/'runs').mkdir(exist_ok=True)
key={i:{'task':t,'cond':c,'n':n} for i,(t,c,n) in zip(ids,runs)}
(S/'key.json').write_text(json.dumps(key,indent=1))
env={k:os.environ[k] for k in('HOME','PATH','USER','TMPDIR') if k in os.environ}|{'LANG':'en_US.UTF-8','GIT_AUTHOR_NAME':'dev','GIT_AUTHOR_EMAIL':'dev@example.com','GIT_COMMITTER_NAME':'dev','GIT_COMMITTER_EMAIL':'dev@example.com'}
allow=['Read','Edit','Write','Glob','Grep']+[f'Bash({c}:*)' for c in('grep','rg','ls','cat','head','tail','sed -n','find','wc','git diff','git status','git grep','python3 Scripts/check-rules.py','python3 Scripts/l10n')]
def one(i):
    t,c=key[i]['task'],key[i]['cond']; d=R/'runs'/i
    subprocess.run(['cp','-Rc',str(R/f'tree-{c}'),str(d)],check=True)
    for a in(['init','-q','-b','main'],['add','-A'],['commit','-qm','Start']): subprocess.run(['git',*a],cwd=d,env=env,check=True)
    s=time.time()
    with open(S/f'{i}.jsonl','w') as o:
        p=subprocess.run(['claude','-p',(S/f'{t}.txt').read_text(),'--model','sonnet','--setting-sources','project','--strict-mcp-config','--disable-slash-commands','--no-session-persistence','--output-format','stream-json','--verbose','--permission-mode','dontAsk','--tools','Bash,Read,Edit,Write,Glob,Grep','--allowedTools',*allow],cwd=d,env=env,stdin=subprocess.DEVNULL,stdout=o,stderr=subprocess.STDOUT,timeout=1500)
    print(i,'exit',p.returncode,round(time.time()-s),'s',flush=True)
with ThreadPoolExecutor(6) as e: list(e.map(one,ids))
