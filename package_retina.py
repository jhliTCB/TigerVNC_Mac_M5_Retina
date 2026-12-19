from pathlib import Path
import json, plistlib, shutil, subprocess, sys

root=Path(__file__).resolve().parent
source=root/'tigervnc-source/tigervnc-master'
deps=root/'tigervnc-deps'
app=root/'package/TigerVNC Retina.app'
contents=app/'Contents'
for p in ['MacOS','Frameworks','Resources','Resources/Licenses']:
 (contents/p).mkdir(parents=True,exist_ok=True)
binary=contents/'MacOS/vncviewer'
shutil.copy2(root/'tigervnc-build/vncviewer/vncviewer',binary)
info=plistlib.loads((source/'release/Info.plist.in').read_bytes())
for key,value in list(info.items()):
 if isinstance(value,str): info[key]=value.replace('@VERSION@','1.16.80').replace('@BUILD@','1')
info.update(CFBundleDisplayName='TigerVNC Retina v5',CFBundleName='TigerVNC Retina v5',
 CFBundleIdentifier='org.local.tigervnc.retina',CFBundleVersion='1.16.80.6',
 NSHighResolutionCapable=True,LSMinimumSystemVersion='13.0')
(contents/'Info.plist').write_bytes(plistlib.dumps(info))
icon=source/'media/icons/tigervnc.icns'
if not icon.exists():
 matches=list(source.rglob('*.icns'))
 if matches: icon=matches[0]
if icon.exists(): shutil.copy2(icon,contents/'Resources/tigervnc.icns')
shutil.copy2(source/'LICENCE.TXT',contents/'Resources/Licenses/TigerVNC-GPL.txt')
shutil.copy2(root/'fltk-source/fltk-1.3.11/COPYING',contents/'Resources/Licenses/FLTK-COPYING.txt')

def linked(p):
 lines=subprocess.check_output(['/usr/bin/otool','-L',str(p)],text=True).splitlines()[1:]
 return [x.strip().split(' (')[0] for x in lines]

seen=set(); queue=[binary]
while queue:
 item=queue.pop(0)
 for lib in linked(item):
  if lib.startswith(('/System/','/usr/lib/')): continue
  name=Path(lib).name
  new=contents/'Frameworks'/name
  if item==new: continue
  old=deps/'lib'/name
  if not old.exists(): raise RuntimeError('Unresolved dependency: '+lib)
  if name not in seen:
   seen.add(name);shutil.copy2(old,new);queue.append(new)
  subprocess.run(['/usr/bin/install_name_tool','-change',lib,'@executable_path/../Frameworks/'+name,str(item)],check=True,capture_output=True)

for lib in (contents/'Frameworks').glob('*.dylib'):
 subprocess.run(['/usr/bin/install_name_tool','-id','@rpath/'+lib.name,str(lib)],check=True,capture_output=True)
for item in [binary,*list((contents/'Frameworks').glob('*.dylib'))]:
 # Remove all developer-machine search paths. Every non-system dependency above
 # now points explicitly into the app bundle.
 data=subprocess.check_output(['/usr/bin/otool','-l',str(item)],text=True).splitlines()
 for i,line in enumerate(data):
  if line.strip()=='cmd LC_RPATH':
   path=data[i+2].strip().split(' (')[0].removeprefix('path ')
   subprocess.run(['/usr/bin/install_name_tool','-delete_rpath',path,str(item)],check=True,capture_output=True)
 for dependency in linked(item):
  assert dependency.startswith(('/System/','/usr/lib/','@executable_path/../Frameworks/','@rpath/')),dependency
 subprocess.run(['/usr/bin/codesign','--force','--sign','-',str(item)],check=True,capture_output=True)

for metadata in (deps/'conda-meta').glob('*.json'):
 data=json.loads(metadata.read_text())
 if not any(Path(f).name in seen for f in data.get('files',[])): continue
 candidates=list((root/'conda-pkgs').glob(data['name']+'-'+data['version']+'-*/info/licenses'))
 if candidates: shutil.copytree(candidates[-1],contents/'Resources/Licenses'/data['name'],dirs_exist_ok=True)
subprocess.run(['/usr/bin/codesign','--force','--sign','-',str(app)],check=True,capture_output=True)
subprocess.run(['/usr/bin/codesign','--verify','--deep','--strict',str(app)],check=True,capture_output=True)
print(app)
print('Bundled libraries:',', '.join(sorted(seen)))
