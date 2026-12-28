import os,pty,sys,time,select,json,glob,tempfile,subprocess
here=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
claims=tempfile.mkdtemp()
env=dict(os.environ,AGENT_PICKER_URL="/nonexistent",AGENT_PICKER_LOOPS_CLAIMS=claims,AGENT_PICKER_LOOPS_CLAIM_ONLY="1",
 AGENT_PICKER_ASK_PROJECT="0",AGENT_PICKER_HOST="orb-test",AGENT_PICKER_DRY="1",TERM="xterm",ORB_LOOPS_BIN=f"{here}/orb-loops",AGENT_PICKER_LOOPS_BIN=f"{here}/orb-loops")
pid,fd=pty.fork()
if pid==0: os.execve(f"{here}/picker/agent-picker",["agent-picker"],env)
buf=b""
def rd(t=0.6):
    global buf
    end=time.time()+t
    while time.time()<end:
        r,_,_=select.select([fd],[],[],0.1)
        if r:
            try: buf+=os.read(fd,65536)
            except OSError: return
def send(x): os.write(fd,x.encode()); rd()
rd(1); send("\n")            # claude, enter
assert b"how should it run" in buf, "mode screen"
send("2")
assert b"New loop" in buf, "wizard"
for a in ["nightly\n","fix flaky tests\n","daily 03:00\n","\n","3d\n","\n","code:0\n","5\n","\n","\n","\n","n\n","y\n","y\n"]:
    send(a)
rd(2.5)
out=glob.glob(claims+"/*.json"); assert len(out)==1, (out, buf[-600:])
d=json.load(open(out[0])); print(d)
assert d["name"]=="nightly" and d["schedule"]=="daily 03:00" and d["stop-on"]=="code:0" and d["fail-lifetime"]=="3d" and d["max-runs"]=="5" and d["agent"]=="claude"
# and the host takes it
ldir=tempfile.mkdtemp()
r=subprocess.run([f"{here}/orb-loops","ingest",claims],env=dict(env,ORB_LOOPS_DIR=ldir),capture_output=True,text=True); print(r.stdout,r.stderr)
assert "ingested" in r.stdout
print("picker pty ok")
