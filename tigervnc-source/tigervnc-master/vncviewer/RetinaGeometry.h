// Coordinate conversions shared by the macOS Retina viewer and its tests.
#ifndef TIGERVNC_RETINA_GEOMETRY_H
#define TIGERVNC_RETINA_GEOMETRY_H

#include <cmath>

namespace retina {
inline int logicalExtent(int pixels, double scale) {
  return (int)std::ceil(pixels / scale - 1e-9);
}
inline int remoteExtent(int logical, double scale) {
  // Fit the requested pixels within the available logical size. Rounding up
  // here would create a one-point overflow/scrollbar at fractional zooms.
  return (int)std::floor(logical * scale + 1e-9);
}
inline int remoteCoordinate(int logical, double scale, int extent) {
  if (logical < 0) return 0;
  if (logical >= logicalExtent(extent, scale)) return extent - 1;
  int pixel = (int)std::floor(logical * scale + 1e-9);
  return pixel < extent ? pixel : extent - 1;
}
}
#endif
