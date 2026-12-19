from pathlib import Path
import zlib, re
import os, socket, struct, subprocess, threading, time, sys, math, resource

root=Path(__file__).resolve().parent
binary=Path(os.environ.get('RETINA_TEST_BINARY',str(root/'package/TigerVNC Retina.app/Contents/MacOS/vncviewer')))
power_run = bool(os.environ.get('RETINA_TEST_POWER'))
updates = 661 if power_run else 61
rate_test='--render-rate' in sys.argv
width,height=(1710,979) if rate_test else (320,200)
rgb=bytes(c for y in range(height) for x in range(width)
          for c in (x*255//(width-1),y*255//(height-1),255 if (x//16+y//16)%2 else 0))
jpeg=subprocess.check_output([str(root/'tigervnc-deps/bin/cjpeg'),'-quality','95'],
                             input=f'P6\n{width} {height}\n255\n'.encode()+rgb)

def compact(value):
 out=bytearray()
 for i in range(2):
  b=value&127;value>>=7
  out.append(b|(128 if value else 0))
  if not value:return bytes(out)
 out.append(value)
 return bytes(out)

listener=socket.socket();listener.bind(('127.0.0.1',0));listener.listen()
port=listener.getsockname()[1]
server_errors=[]
metal = os.environ.get('RETINA_TEST_METAL','0')
clip_test = bool(os.environ.get('RETINA_TEST_CLIP'))
clip_ok = False
def cut(flags,payload=b''):
 body=struct.pack('!I',flags)+payload
 return struct.pack('!Bxxxi',3,-len(body))+body
recorded = bytearray()

want_resize='--resize' in sys.argv
observed_resize=[]
want_mouse='--mouse' in sys.argv
expect_no_mouse='--expect-no-mouse' in sys.argv
test_scale=int(os.environ.get('RETINA_TEST_SCALE','0'))
test_zoom=int(os.environ.get('RETINA_TEST_ZOOM','100'))
effective_scale=(test_scale or 2)*100.0/test_zoom
observed_mouse=[]
observed_keys=[]
echo=bool(os.environ.get('RETINA_TEST_ECHO'))
def extended(w,h,reason):
 return struct.pack('!HHHHi',reason,0,w,h,-308)+struct.pack('!BxxxIHHHHI',1,0,0,0,w,h,0)
def server():
 global clip_ok
 try:
  with listener.accept()[0] as s:
   s.settimeout(10)
   def read(n):
    b=b''
    while len(b)<n:
     part=s.recv(n-len(b))
     if not part:raise EOFError()
     b+=part
    return b
   s.sendall(b'RFB 003.008\n');assert read(12)==b'RFB 003.008\n'
   s.sendall(b'\x01\x01');assert read(1)==b'\x01'
   s.sendall(struct.pack('!I',0));read(1)
   fmt=struct.pack('!BBBBHHHBBBxxx',32,24,0,1,255,255,255,16,8,0)
   name=b'Retina JPEG compatibility test'
   recorded.extend(struct.pack('!HH',width,height)+fmt+struct.pack('!I',len(name))+name)
   s.sendall(recorded)
   if clip_test:s.sendall(cut(0x1f000001, struct.pack('!I',0)))
   sent=0; started=time.monotonic()
   paint_w,paint_h=width,height
   while True:
    msg=read(1)[0]
    if msg==0:read(19)
    elif msg==2:
     header=read(3);read(struct.unpack('!H',header[1:])[0]*4)
    elif msg==3:
     read(9)
     if not sent:
      packet=b'\x00\x00'+struct.pack('!H',1+int(want_resize)+int(want_mouse))
      if want_resize:packet+=extended(width,height,0)
      if want_mouse:
       # 24px cursor, hotspot (4,6), fully opaque RichCursor.
       cursor=bytes([32,160,240,0])*(24*24)+b'\xff'*(3*24)
       packet+=struct.pack('!HHHHi',4,6,24,24,-239)+cursor
      packet+=struct.pack('!HHHHi',0,0,width,height,7)
      if os.environ.get('RETINA_TEST_PIXELS'):
       from v5_pixels import pattern
       packet=packet[:-4]+bytes(4)+pattern(width,height)
      else:packet+=b'\x90'+compact(len(jpeg))+jpeg
      s.sendall(packet);recorded.extend(packet);sent=1
     elif sent<updates:
      # Terminal-like scrolling: copy old rows upward, repaint the bottom,
      # then apply an odd-sized, unaligned damage rectangle elsewhere.
      time.sleep(max(0, started+sent/20-time.monotonic()) if power_run else .02)
      packet=b'\x00\x00\x00\x03'
      packet+=struct.pack('!HHHHiHH',0,0,paint_w,paint_h-4,1,0,4)
      raw=bytes(c for y in range(4) for x in range(paint_w)
                for c in (sent%256,x%256,y*60,0))
      packet+=struct.pack('!HHHHi',0,paint_h-4,paint_w,4,0)+raw
      odd=bytes(c for y in range(11) for x in range(37)
                for c in (sent*3%256,x*5%256,y*20%256,0))
      packet+=struct.pack('!HHHHi',7,9,37,11,0)+odd
      if os.environ.get('RETINA_TEST_SPARSE'):
       packet=b'\x00\x00\x00\x02'+struct.pack('!HHHHi',7,9,37,11,0)+odd+struct.pack('!HHHHi',paint_w-4,paint_h-4,1,1,0)+b'\xff\x80\x07\x00'
      elif os.environ.get('RETINA_TEST_JPEG'):
       packet=b'\x00\x00\x00\x01'+struct.pack('!HHHHi',0,0,width,height,7)+b'\x90'+compact(len(jpeg))+jpeg
      s.sendall(packet);recorded.extend(packet);sent+=1
    elif msg==4:
     key=struct.unpack('!BxxI',read(7));observed_keys.append(key)
     if echo and key==(1,97):
      seq=observed_keys.count((1,97))
      s.sendall(b'\x00\x00\x00\x01'+struct.pack('!HHHHi',0,0,24,24,0)+bytes((199,72,seq,0))*(24*24))
    elif msg==5:observed_mouse.append(struct.unpack('!BHH',read(5)))
    elif msg==6:
     header=read(7); n=struct.unpack('!i',header[3:])[0]; data=read(abs(n))
     if clip_test and n<0:
      flags=struct.unpack('!I',data[:4])[0]
      if flags==0x08000001:s.sendall(cut(0x02000001))
      elif flags==0x10000001 and not clip_ok:
       payload=zlib.decompressobj().decompress(data[4:])
       assert payload[4:]=='Mac 中文\r\nline 2\0'.encode(), 'local clipboard content mismatch'
       clip_ok=True
       s.sendall(cut(0x08000001))
      elif flags==0x02000001 and clip_ok:
       value='Linux 中文\r\nline 2\0'.encode()
       s.sendall(cut(0x10000001,zlib.compress(struct.pack('!I',len(value))+value)))
    elif msg==150:read(9)
    elif msg==248:
     header=read(8);read(header[-1])
    elif msg==251:
     w,h,n=struct.unpack('!xHHBx',read(7));read(n*16)
     observed_resize.append((w,h))
     paint_w,paint_h=w,h
     s.sendall(b'\x00\x00\x00\x01'+extended(w,h,1))
    else:raise RuntimeError(f'Unexpected RFB message {msg}')
 except (EOFError,ConnectionResetError,socket.timeout):pass
 except Exception as e:server_errors.append(repr(e))

thread=threading.Thread(target=server,daemon=True);thread.start()
env=dict(os.environ,XDG_CONFIG_HOME=str(root/'jpeg-test-config'),
         XDG_STATE_HOME=str(root/'jpeg-test-state'),XDG_DATA_HOME=str(root/'jpeg-test-data'))
log=Path(os.environ.get('RETINA_TEST_LOG',str(root/'jpeg-rfb-test.log')))
usage_before=resource.getrusage(resource.RUSAGE_CHILDREN)
with log.open('wb') as out:
 process=subprocess.Popen([str(binary),f'127.0.0.1::{port}','-SecurityTypes=None',
  *([f'-UseMetal={metal}'] if not os.environ.get('RETINA_TEST_R4') else []),
  '-AcceptClipboard='+str(int(clip_test)), '-SendClipboard='+str(int(clip_test)),
  '-RemoteResize='+('1' if want_resize else '0'),f'-RetinaScale={test_scale}',
  *([f'-DisplayScale={test_zoom}'] if 'RETINA_TEST_ZOOM' in os.environ else []),
  *([f'-MaxRenderFPS={os.environ["RETINA_TEST_FPS"]}'] if 'RETINA_TEST_FPS' in os.environ else []),
  *(['-ShortcutModifiers='] if rate_test else []),
  '-geometry='+os.environ.get('RETINA_TEST_GEOMETRY',('200x120' if want_resize else ('160x100' if effective_scale==2 else '320x200'))),
  '-Shared=1','-FullscreenSystemKeys=0','-AlertOnFatalError=0','-ReconnectOnError=0',
  '-PointerEventInterval=17',
  '-Log=*:stderr:30,CConn:stderr:100,Viewport:stderr:100,MetalDesktop:stderr:100'],env=env,stdout=out,stderr=out)
 try:
  if power_run:
   from v5_power import sample
   sample(process.pid,Path(os.environ['RETINA_TEST_POWER']))
  end=time.monotonic()+(25 if os.environ.get('RETINA_TEST_LIFECYCLE') else 12)
  while time.monotonic()<end:
   text=log.read_text(errors='replace')
   if server_errors:raise RuntimeError(str(server_errors))
   if ('Decoded framebuffer update '+str(updates+int(want_resize))) in text:
    if expect_no_mouse and 'MOUSE-TEST dispatched native events' in text:break
    lifecycle_done=(not os.environ.get('RETINA_TEST_LIFECYCLE') or 'MOUSE-TEST lifecycle complete' in text) and (not os.environ.get('RETINA_TEST_OPTIONS') or 'OPTIONS-TEST complete' in text)
    if os.environ.get('RETINA_TEST_VISIBILITY'):
     restored=text.partition('VISIBILITY-TEST restoring')[2]
     if 'MetalDesktop: Presented' not in restored:
      time.sleep(.05);continue
     hidden=text.partition('VISIBILITY-TEST minimizing')[2].partition('VISIBILITY-TEST restoring')[0]
     assert 'Suspended' in hidden and 'Decoded framebuffer update' in hidden
     assert 'Presented' not in hidden.partition('Suspended')[2]
    if echo and not re.search(r'ECHO-(?:QUARTZ|METAL) 40 ',text):
     time.sleep(.03);continue
    if clip_test and (not clip_ok or 'CLIPBOARD-TEST passed' not in text):
     time.sleep(.05);continue
    if not want_mouse or (lifecycle_done and any(m[0]==2 for m in observed_mouse) and observed_mouse[-1][0]==0):break
   if process.poll() is not None:raise RuntimeError(text)
   time.sleep(.1)
  else:raise RuntimeError('RFB test timed out; mouse='+repr(observed_mouse)+'\n'+log.read_text(errors='replace'))
  assert not server_errors,server_errors
  assert 'Wrong JPEG library version' not in text
  if os.environ.get('RETINA_TEST_KEYBOARD'):
   assert (1,97) in observed_keys and (0,97) in observed_keys,observed_keys
   print('PASS: native keyboard a press/release reached RFB')
  if metal=='1':
   assert 'MetalDesktop: Presented' in text and 'using Quartz' not in text,text[-3500:]
  if os.environ.get('RETINA_TEST_PIXELS'):
   from v5_pixels import verify
   verify(os.environ['RETINA_TEST_PIXELS'],width,height,test_zoom)
  if echo:
   from statistics import median
   times={}
   for seq,ms in re.findall(r'ECHO-(?:QUARTZ|METAL) (\d+) ([\d.]+)',text):
    times.setdefault(int(seq),float(ms))
   assert len(times)==40,len(times)
   print(f'PASS: {len(times)} typed echoes; median {median(times.values()):.1f} ms, p95 {sorted(times.values())[37]:.1f} ms; endpoint '+('drawable presented' if metal=='1' else 'Quartz draw returned'))
  if clip_test: print('PASS: bidirectional UTF-8 multiline clipboard through native private pasteboard and RFB')
  if os.environ.get('RETINA_TEST_DUMP'):
   Path(os.environ['RETINA_TEST_DUMP']).write_bytes(recorded)
  if rate_test:
   match='MetalDesktop: Presented' if metal=='1' else 'Rendered desktop frame'
   time.sleep(.15)
   renders=log.read_text().count(match)
   time.sleep(.3)
   assert log.read_text().count(match)==renders,'idle redraw loop'
   assert renders>=2, 'no displayed updates'
   if os.environ.get('RETINA_TEST_SPARSE') and metal=='1':
    assert re.search(r'Presented 2 rectangles, 408 pixels uploaded',log.read_text()),'unexpected dirty uploads'
   print(f'RENDER_RATE frames={renders} decoded={updates} limit={os.environ.get("RETINA_TEST_FPS","default")}',flush=True)
  if os.environ.get('RETINA_TEST_WHEEL'):
   assert any(mask in (8,16) for mask,x,y in observed_mouse),observed_mouse
   print('PASS: vertical wheel reached the RFB server')
  if want_resize:
   expected=(math.floor(200*effective_scale+1e-9),math.floor(120*effective_scale+1e-9))
   assert observed_resize and observed_resize[0]==expected,observed_resize
   print(f'PASS: 200x120 logical window requested a {expected[0]}x{expected[1]} remote framebuffer; resize acknowledged')
  if expect_no_mouse:
   assert not observed_mouse,observed_mouse
   assert 'Fl_Group 0,0 0x0' in text,text
   print('PASS: reproduced r1 zero-size group; native events produced no RFB mouse messages')
  elif want_mouse:
   ratios=[(test_scale or 2)*100.0/z for z in [100,125,150,175,200]] if os.environ.get('RETINA_TEST_OPTIONS') else [effective_scale]
   for ratio in ratios:
    for mask,x,y in [(0,42,38),(1,41,37),(1,51,47),(0,51,47),(4,107,73),(0,107,73),(2,61,43),(0,61,43)]:
     expected=(mask,math.floor(x*ratio+1e-9),math.floor(y*ratio+1e-9))
     assert observed_mouse.count(expected)>=(4 if os.environ.get('RETINA_TEST_LIFECYCLE') else 1),observed_mouse
   print(f'PASS: native left/middle/right press, drag and release; correct ratios {ratios}; {len(observed_mouse)} messages')
  print(f'PASS: RFB handshake and {updates} server updates processed')
  for line in text.splitlines():
   if 'Retina:' in line or 'Decoded framebuffer update 61' in line:print(line)
 finally:
  process.terminate()
  try:process.wait(timeout=3)
  except subprocess.TimeoutExpired:process.kill();process.wait()
  listener.close()
  if rate_test:
   usage_after=resource.getrusage(resource.RUSAGE_CHILDREN)
   cpu=usage_after.ru_utime+usage_after.ru_stime-usage_before.ru_utime-usage_before.ru_stime
   print(f'VIEWER_CPU_SECONDS={cpu:.6f}')
