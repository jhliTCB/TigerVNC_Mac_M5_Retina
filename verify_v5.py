from pathlib import Path
import os, subprocess, sys
w=Path(__file__).resolve().parent
out=w/'v5-verification'
out.mkdir(exist_ok=True)
cases=[
 ('restore-175',dict(ZOOM=175,PIXELS=out/'restored.bgra',VISIBILITY=1,GEOMETRY='450x300'),[]),
 ('clipboard-fullscreen',dict(CLIP=1,LIFECYCLE=1,CURSOR=1,ZOOM=175),['--mouse']),
 ('keys',dict(KEYBOARD=1,CURSOR=1,WHEEL=1,ZOOM=175,FPS=15),['--mouse']),
 ('options',dict(OPTIONS=1,CURSOR=1),['--mouse']),
 ('options-resize',dict(OPTIONS=1,CURSOR=1),['--mouse','--resize']),
 *[(f'resize-{z}',dict(ZOOM=z),['--resize']) for z in [100,125,150,175,200]],
 *[(f'pixels-{z}',dict(ZOOM=z,PIXELS=out/(f'image-{z}.bgra'),GEOMETRY='450x300'),[]) for z in [100,125,150,175,200]],
]
failed=[]
for name,vals,args in cases:
 if len(sys.argv)>1 and name not in sys.argv[1:]:continue
 log=out/(name+'-viewer.log')
 env=dict(os.environ,RETINA_TEST_METAL='1',RETINA_TEST_LOG=str(log))
 if '--mouse' in args or 'PIXELS' in vals:env['RETINA_TEST_BINARY']=str(w/'vncviewer-v5-test')
 env.update({'RETINA_TEST_'+k:str(v) for k,v in vals.items()})
 p=subprocess.run([sys.executable,str(w/'v5_rfb_test.py'),*args],env=env,capture_output=True,text=True,timeout=40)
 (out/(name+'.txt')).write_text(p.stdout+p.stderr)
 print(name,'PASS' if p.returncode==0 else 'FAIL',flush=True)
 if p.returncode:
  failed.append(name);print((p.stdout+p.stderr)[-2000:],flush=True)
if failed:raise SystemExit(str(failed))
