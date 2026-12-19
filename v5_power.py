from pathlib import Path
import json, os, plistlib, statistics, subprocess, sys, time
w=Path(__file__).resolve().parent
def sample(pid, dest):
 def proc():
  return list(map(float,subprocess.check_output([str(w/'v5_energy'),str(pid)]).split()))
 time.sleep(4)
 start=time.monotonic()
 cpu0,energy0=proc()
 samples=[]
 for i in range(27):
  d=plistlib.loads(subprocess.check_output(['/usr/sbin/ioreg','-ar','-c','AppleSmartBattery']))[0]
  current=d['InstantAmperage']
  if current>2**63:current-=2**64
  samples.append(dict(t=time.monotonic()-start,voltage=d['Voltage'],ma=current,ac=d['ExternalConnected']))
  time.sleep(max(0,start+i+1-time.monotonic()))
 cpu1,energy1=proc()
 duration=time.monotonic()-start
 dest.write_text(json.dumps(dict(seconds=duration,cpu_s=cpu1-cpu0,viewer_j=energy1-energy0,samples=samples),indent=2))
if __name__=='__main__':
 reports=w/'v5-verification'
 for i,backend in enumerate(['quartz','metal','metal','quartz']):
  prefix=f'power-{i+1}-{backend}'
  env=dict(os.environ, RETINA_TEST_METAL=str(int(backend=='metal')),RETINA_TEST_FPS='30',RETINA_TEST_ZOOM='175',
           RETINA_TEST_GEOMETRY='1496x856',RETINA_TEST_LOG=str(reports/(prefix+'.log')),RETINA_TEST_POWER=str(reports/(prefix+'.json')))
  p=subprocess.run([sys.executable,str(w/'v5_rfb_test.py'),'--render-rate'],env=env,capture_output=True,text=True)
  (reports/(prefix+'.txt')).write_text(p.stdout+p.stderr)
  if p.returncode:raise RuntimeError(p.stderr[-1500:])
  d=json.loads((reports/(prefix+'.json')).read_text())
  watts=statistics.mean(-v['voltage']*v['ma']/1e6 for v in d['samples']) if not any(v['ac'] for v in d['samples']) else None
  print(prefix,'CPU sec',d['cpu_s'],'process J',d['viewer_j'],'battery W',watts,flush=True)
