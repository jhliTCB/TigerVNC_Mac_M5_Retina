// macOS presentation of the desktop. FLTK owns input, focus and window geometry.
#pragma once

#include <core/Region.h>

class Surface;
class Fl_Window;
class PlatformPixelBuffer;
class MetalDesktop {
public:
  static MetalDesktop* create(Fl_Window* window);
  ~MetalDesktop();
  // Visible portion in window points, plus the offset into the remote image.
  bool layout(const core::Rect& clip, int originX, int originY, double scale);
  void decoration(int slot, Surface* surface, int x, int y, unsigned alpha);
  enum Result { Presented, Busy, Hidden, Failed };
  Result present(PlatformPixelBuffer& source, const core::Region& changed);
private:
  struct State;
  explicit MetalDesktop(State* state) : s(state) {}
  State* s;
};
