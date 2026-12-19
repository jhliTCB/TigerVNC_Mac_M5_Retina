from pathlib import Path
import os,subprocess,sys
w=Path(__file__).resolve().parent
out=w/'v5-verification'
def run(name,cmd,env):
 r=subprocess.run(cmd,env=env,capture_output=True,text=True,timeout=40)
 (out/(name+'.txt')).write_text(r.stdout+r.stderr)
 print(name,'PASS' if r.returncode==0 else 'FAIL',flush=True)
 if r.returncode: print((r.stdout+r.stderr)[-1200:],flush=True)
 return r.returncode==0
ok=run('reconnect',[sys.executable,str(w/'v5_reconnect.py')],os.environ)
for backend in ['quartz','metal']:
 for fps in [15,30]:
  name=f'echo-{backend}-{fps}'
  env=dict(os.environ,RETINA_TEST_ECHO='1',RETINA_TEST_GEOMETRY='1496x856',RETINA_TEST_ZOOM='175',
           RETINA_TEST_BINARY=str(w/'vncviewer-v5-test'),RETINA_TEST_METAL=str(int(backend=='metal')),
           RETINA_TEST_LOG=str(out/(name+'-viewer.log')),RETINA_TEST_FPS=str(fps))
  ok=run(name,[sys.executable,str(w/'v5_rfb_test.py'),'--render-rate'],env) and ok
raise SystemExit(0 if ok else 1)
