from pathlib import Path
import shlex, subprocess, sys
root=Path(__file__).resolve().parent
subprocess.run(['/usr/bin/clang++','-std=c++11','-arch','arm64','-mmacosx-version-min=13.0',
    '-DFL_INTERNALS=1','-D__ASSERT_MACROS_DEFINE_VERSIONS_WITHOUT_UNDERSCORES=0',
    '-I'+str(root/'fltk-native/include'),'-c',str(root/'v5_test_driver.mm'),
    '-iquote',str(root/'fltk-source/fltk-1.3.11/FL'),
    '-I'+str(root/'fltk-build'),
    '-I'+str(root/'fltk-source/fltk-1.3.11'),
    '-I'+str(root/'tigervnc-source/tigervnc-master/vncviewer'),
    '-I'+str(root/'tigervnc-source/tigervnc-master/common'),
    '-o',str(root/'v5_test_driver.o')],check=True)
commands=subprocess.check_output([str(root/'tigervnc-deps/bin/ninja'),'-C',str(root/'tigervnc-build'),
    '-t','commands','vncviewer'],text=True).splitlines()
link=shlex.split(commands[-1].removeprefix(': && ').removesuffix(' && :'))
output=root/'vncviewer-v5-test'
for unit in ['MetalDesktop.mm','Viewport.cxx']:
    compile=shlex.split(next(c for c in commands if ' -c ' in c and c.endswith('/'+unit)))
    obj=compile[compile.index('-o')+1]
    instrumented=str(root/('v5-test-'+unit+'.o'))
    compile[compile.index('-o')+1]=instrumented
    compile.insert(1,'-DVNC_TEST_DRAWABLE')
    subprocess.run(compile,cwd=root/'tigervnc-build',check=True)
    link[link.index(obj)]=instrumented
link[link.index('-o')+1]=str(output)
link.insert(link.index('-o'),str(root/'v5_test_driver.o'))
subprocess.run(link,cwd=root/'tigervnc-build',check=True)
print(output)
