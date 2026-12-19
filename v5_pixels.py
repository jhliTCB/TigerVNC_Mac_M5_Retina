"""Compare a captured GPU drawable with an independent software replay."""
import math, struct, time
from pathlib import Path

def pattern(w,h):
 return bytes(c for y in range(h) for x in range(w) for c in (20 if x%17<8 else 210,(x+y)%251,y%223,0))

def verify(path,w,h,zoom):
 # Reconstruct all 60 scrolls and updates, including rows not touched last frame.
 state=bytearray(pattern(w,h))
 for frame in range(1,61):
  state[:-w*16]=state[w*16:]
  state[-w*16:]=bytes(c for y in range(4) for x in range(w) for c in (frame,x%256,y*60,0))
  for y in range(11):
   offset=((9+y)*w+7)*4
   state[offset:offset+148]=bytes(c for x in range(37) for c in (frame*3,x*5,y*20,0))
 time.sleep(.25)
 image=Path(path).read_bytes()
 width,height=struct.unpack_from('=QQ',image)
 mag=zoom/100
 assert (width,height)==(round(w*mag),round(h*mag)),(width,height,w*mag,h*mag)
 assert len(image)==16+4*width*height
 actual=memoryview(image)[16:]
 def axis(i,limit):
  if zoom%100==0:
   k=min(limit-1,int((i+.5)/mag))
   return k,k,0
  v=max(0,min(limit-1,(i+.5)/mag-.5))
  return math.floor(v),math.ceil(v),v%1
 xs=[axis(i,w) for i in range(width)]
 worst=0
 for j in range(height):
  y,yy,fy=axis(j,h)
  for i,(x,xx,fx) in enumerate(xs):
   a,b=(y*w+x)*4,(y*w+xx)*4
   c,d=(yy*w+x)*4,(yy*w+xx)*4
   for channel in range(3):
    expected=(1-fy)*((1-fx)*state[a+channel]+fx*state[b+channel])+fy*((1-fx)*state[c+channel]+fx*state[d+channel])
    worst=max(worst,abs(round(expected)-actual[(j*width+i)*4+channel]))
   assert actual[(j*width+i)*4+3]==255
 assert worst <= 2,(zoom,worst)
 print(f'PASS: GPU drawable {width}x{height} at {zoom}%, every pixel after 60 scroll updates; max channel error {worst}')
