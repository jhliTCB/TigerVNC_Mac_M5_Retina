#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
RETINA_ROOT=$PWD
RETINA_CONDA=${RETINA_CONDA:-$HOME/miniforge3/bin/conda}
RETINA_PYTHON=${RETINA_PYTHON:-$HOME/miniforge3/bin/python}
if [[ ! -f tigervnc-deps/conda-meta/history ]]; then
  CONDA_PKGS_DIRS="$RETINA_ROOT/conda-pkgs" "$RETINA_CONDA" create -y \
    -p "$RETINA_ROOT/tigervnc-deps" --file "$RETINA_ROOT/dependencies-explicit.txt"
fi
RETINA_CMAKE="$RETINA_ROOT/tigervnc-deps/bin/cmake"
RETINA_PREFIX="$RETINA_ROOT/tigervnc-deps"
RETINA_FLTK="$RETINA_ROOT/fltk-native"
export PATH="$RETINA_FLTK/bin:$RETINA_PREFIX/bin:$PATH"
export PKG_CONFIG_PATH="$RETINA_PREFIX/lib/pkgconfig"
"$RETINA_CMAKE" -S fltk-source/fltk-1.3.11 -B fltk-build -G Ninja \
  -DCMAKE_MAKE_PROGRAM="$RETINA_PREFIX/bin/ninja" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
  -DCMAKE_INSTALL_PREFIX="$RETINA_FLTK" -DCMAKE_PREFIX_PATH="$RETINA_PREFIX" \
  -DOPTION_APPLE_X11=OFF -DOPTION_BUILD_SHARED_LIBS=OFF -DOPTION_USE_GL=OFF \
  -DFLTK_BUILD_TEST=OFF -DOPTION_BUILD_HTML_DOCUMENTATION=OFF -DOPTION_BUILD_PDF_DOCUMENTATION=OFF \
  -DOPTION_USE_SYSTEM_LIBJPEG=ON -DJPEG_INCLUDE_DIR="$RETINA_PREFIX/include" \
  -DJPEG_LIBRARY_RELEASE="$RETINA_PREFIX/lib/libjpeg.dylib"
"$RETINA_CMAKE" --build fltk-build --parallel 8
"$RETINA_CMAKE" --install fltk-build
"$RETINA_CMAKE" -S tigervnc-source/tigervnc-master -B tigervnc-build -G Ninja \
  -DCMAKE_MAKE_PROGRAM="$RETINA_PREFIX/bin/ninja" \
  -DCMAKE_PREFIX_PATH="$RETINA_FLTK;$RETINA_PREFIX" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
  -DBUILD_VIEWER=ON -DENABLE_GNUTLS=ON -DENABLE_NETTLE=ON -DENABLE_NLS=OFF \
  -DENABLE_AUDIO=OFF -DENABLE_H264=OFF -DBUILD_JAVA=OFF \
  -DFLTK_BASE_LIBRARY_RELEASE="$RETINA_FLTK/lib/libfltk.a" \
  -DFLTK_IMAGES_LIBRARY_RELEASE="$RETINA_FLTK/lib/libfltk_images.a;$RETINA_FLTK/lib/libfltk_png.a;$RETINA_PREFIX/lib/libjpeg.dylib;$RETINA_FLTK/lib/libfltk_z.a"
"$RETINA_CMAKE" --build tigervnc-build --target vncviewer --parallel 8
"$RETINA_PYTHON" package_retina.py
printf '\nBuilt app: %s/package/TigerVNC Retina.app\n' "$RETINA_ROOT"
