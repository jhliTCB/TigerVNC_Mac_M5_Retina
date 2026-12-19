"""Use the native reconnect prompt with a loopback server that resets once."""
from pathlib import Path
import os,socket,struct,subprocess,time
w=Path(__file__).resolve().parent
reports=w/'v5-verification'
def layout(w,h,reason):
 return struct.pack('!HHHHiBxxxIHHHHI',reason,0,w,h,-308,1,0,0,0,w,h,0)
def update(*rects):
 return struct.pack('!BBH',0,0,len(rects))+b''.join(rects)
def run(srv,p):
 targets=[]
 for run,(width,height) in enumerate([(1200,800),(640,480)]):
  with srv.accept()[0] as s:
   s.settimeout(8)
   def read(n):
    data=bytearray()
    while len(data)<n:
     chunk=s.recv(n-len(data))
     if not chunk:raise EOFError()
     data.extend(chunk)
    return bytes(data)
   s.sendall(b'RFB 003.008\n');assert read(12)==b'RFB 003.008\n'
   s.sendall(b'\x01\x01');assert read(1)==b'\x01'
   s.sendall(bytes(4));read(1)
   name=b'Reconnect size test'
   s.sendall(struct.pack('!HHBBBBHHHBBBxxxI',width,height,32,24,0,1,255,255,255,16,8,0,len(name))+name)
   first=True
   while True:
    kind=read(1)[0]
    if kind==0:read(19)
    elif kind==2:read(4*int.from_bytes(read(3)[1:],'big'))
    elif kind==3:
     read(9)
     if first:
      s.sendall(update(layout(width,height,0),struct.pack('!HHHHi',0,0,4,4,0)+bytes([255,120,0,0])*16))
      first=False
    elif kind==5:read(5)
    elif kind==251:
     x,y,n=struct.unpack('!xHHBx',read(7));read(16*n)
     targets.append((x,y))
     s.sendall(update(layout(x,y,1)))
     if not run:
      time.sleep(.18)
      s.setsockopt(socket.SOL_SOCKET,socket.SO_LINGER,struct.pack('ii',1,0))
     break
    else:raise RuntimeError(kind)
   if run:time.sleep(.4)
 assert targets[0]==targets[1] and targets[1] not in [(640,480),(1200,800)],targets
 return targets
if __name__=='__main__':
 log=reports/'reconnect-viewer.log'
 with socket.socket() as srv,log.open('wb') as output:
  srv.bind(('127.0.0.1',0));srv.listen();srv.settimeout(12)
  env=dict(os.environ,RETINA_TEST_RECONNECT='1',XDG_CONFIG_HOME=str(w/'jpeg-test-config'),
           XDG_DATA_HOME=str(w/'jpeg-test-data'),XDG_STATE_HOME=str(w/'jpeg-test-state'))
  p=subprocess.Popen([str(w/'vncviewer-v5-test'),'127.0.0.1::'+str(srv.getsockname()[1]),'-UseMetal=1',
     '-DisplayScale=175','-ReconnectOnError=1','-AlertOnFatalError=0','-RemoteResize=1','-Shared=1',
     '-FullscreenSystemKeys=0','-SendClipboard=0','-AcceptClipboard=0','-ShortcutModifiers=',
     '-Log=*:stderr:30,MetalDesktop:stderr:100'],env=env,stdout=output,stderr=output)
  try:targets=run(srv,p)
  finally:
   p.terminate();p.wait(timeout=5)
 data=log.read_text()
 assert 'RECONNECT-TEST pressed Reconnect' in data and data.count('Using Metal')==2,data
 assert all('Presented' in block for block in data.split('Using Metal')[1:]),data
 print('PASS: two connections in one viewer, native Reconnect, different starting desktop sizes, negotiated',targets)
