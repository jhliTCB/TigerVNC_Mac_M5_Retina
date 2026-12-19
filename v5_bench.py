from pathlib import Path
from statistics import median
import os, re, sys, subprocess, json
w=Path(__file__).resolve().parent
reports=w/'v5-verification'
reports.mkdir(exist_ok=True)
results=[]
for pattern in ['scroll','sparse','jpeg']:
 for fps in [15,30]:
  pairs=[]
  for i in range(3):
   for backend in (['quartz','metal'] if i%2==0 else ['metal','quartz']):
    extra={'RETINA_TEST_METAL':str(int(backend=='metal')), 'RETINA_TEST_FPS':str(fps),
           'RETINA_TEST_GEOMETRY':'1496x856','RETINA_TEST_ZOOM':'175',
           'RETINA_TEST_DUMP':str(reports/(pattern+'.rfb'))}
    if pattern!='scroll':extra['RETINA_TEST_'+pattern.upper()]='1'
    report=subprocess.check_output([sys.executable,str(w/'v5_rfb_test.py'),'--render-rate'],
                                  env=dict(os.environ,**extra),text=True)
    row=dict(pattern=pattern,fps=fps,backend=backend,repeat=i+1,
           cpu=float(re.search(r'VIEWER_CPU_SECONDS=(\S+)',report)[1]),
           frames=int(re.search(r'frames=(\d+)',report)[1]))
    results.append(row)
    (reports/'bench.json').write_text(json.dumps(results,indent=2))
    print(row,flush=True)
  print(pattern,fps,{b:median(r['cpu'] for r in results if r['pattern']==pattern and r['fps']==fps and r['backend']==b) for b in ['metal','quartz']},flush=True)
 output=subprocess.check_output([str(w/'tigervnc-build/tests/perf/decperf'),str(reports/(pattern+'.rfb'))],text=True)
 (reports/(pattern+'-decode.txt')).write_text(output)
 print(output,flush=True)
