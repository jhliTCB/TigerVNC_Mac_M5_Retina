#include <FL/Fl_Window.H>
#include <FL/x.H>
#include "MetalDesktop.h"
#include "PlatformPixelBuffer.h"
#include <core/LogWriter.h>
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <cmath>
#include <vector>

static core::LogWriter metalLog("MetalDesktop");

// The parent FLView continues to receive mouse events, keys and paste actions.
@interface VNCMetalView : NSView
@end
@implementation VNCMetalView
- (NSView*)hitTest:(NSPoint)point { return nil; }
- (BOOL)acceptsFirstResponder { return NO; }
- (CALayer*)makeBackingLayer { return [CAMetalLayer layer]; }
@end

// Pixel positions are relative to the clipped drawable. The sampling origin
// stays anchored to the remote desktop, including when scrolling at 175%.
static NSString* const shader = @R"metal(
#include <metal_stdlib>
using namespace metal;
vertex float4 desktopVertex(uint i [[vertex_id]]) {
  constexpr float2 p[] = {{-1,-1},{3,-1},{-1,3}};
  return float4(p[i],0,1);
}
fragment float4 desktopPixel(float4 pos [[position]], texture2d<float> tex [[texture(0)]],
                             constant float4& map [[buffer(0)]]) {
  float2 p = map.xy + pos.xy * map.z;
  constexpr sampler nearFilter(coord::pixel, address::clamp_to_edge, filter::nearest);
  constexpr sampler linearFilter(coord::pixel, address::clamp_to_edge, filter::linear);
  float4 color = map.w > 0 ? tex.sample(nearFilter,p) : tex.sample(linearFilter,p);
  return float4(color.rgb,1);
}
)metal";

@interface VNCDecorationView : NSView
@end
@implementation VNCDecorationView
- (NSView*)hitTest:(NSPoint)point { return nil; }
- (BOOL)acceptsFirstResponder { return NO; }
@end

struct MetalDesktop::State {
  VNCDecorationView* decorations[2];
  VNCMetalView* view;
  id<MTLCommandQueue> queue;
  id<MTLRenderPipelineState> pipeline;
  id<MTLTexture> texture;
  id<MTLCommandBuffer> inFlight;
  id observer;
  float map[4] = {};
  double backing = 0;
  bool refresh = true;
  bool suspended = false;
};

MetalDesktop* MetalDesktop::create(Fl_Window* window)
{
  NSWindow* native = (NSWindow*)fl_xid(window);
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  if (!native || !device) return nullptr;
  NSError* error = nil;
  id<MTLLibrary> library = [device newLibraryWithSource:shader options:nil error:&error];
  MTLRenderPipelineDescriptor* desc = [MTLRenderPipelineDescriptor new];
  desc.vertexFunction = [library newFunctionWithName:@"desktopVertex"];
  desc.fragmentFunction = [library newFunctionWithName:@"desktopPixel"];
  desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  id<MTLRenderPipelineState> pipeline = library ?
    [device newRenderPipelineStateWithDescriptor:desc error:&error] : nil;
  id<MTLCommandQueue> queue = [device newCommandQueue];
  if (!pipeline || !queue) {
    metalLog.error("Metal initialization failed: %s", error.localizedDescription.UTF8String ?: "no queue");
    return nullptr;
  }
  State* s = new State();
  s->queue = queue;
  s->pipeline = pipeline;
  s->view = [[VNCMetalView alloc] initWithFrame:NSZeroRect];
  s->view.wantsLayer = YES;
  CAMetalLayer* layer = (CAMetalLayer*)s->view.layer;
  layer.device = device;
#ifdef VNC_TEST_DRAWABLE
  layer.framebufferOnly = NO;
#endif
  layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  layer.colorspace = space;
  CGColorSpaceRelease(space);
  [native.contentView addSubview:s->view];
  s->observer = [NSNotificationCenter.defaultCenter
    addObserverForName:NSWindowDidChangeOcclusionStateNotification object:native queue:nil
    usingBlock:^(NSNotification* note) {
      if (((NSWindow*)note.object).occlusionState & NSWindowOcclusionStateVisible) {
        s->refresh = true;
        window->redraw();
      }
    }];
  metalLog.info("Using Metal (%s)", device.name.UTF8String);
  return new MetalDesktop(s);
}

MetalDesktop::~MetalDesktop()
{
  [NSNotificationCenter.defaultCenter removeObserver:s->observer];
  for (auto& v : s->decorations) [v removeFromSuperview];
  [s->view removeFromSuperview];
  delete s;
}

bool MetalDesktop::layout(const core::Rect& clip, int originX, int originY, double scale)
{
  NSView* parent = s->view.superview;
  double backing = parent.window.backingScaleFactor;
  if (backing <= 0) backing = 1;
  NSRect frame = NSMakeRect(clip.tl.x, clip.tl.y, clip.width(), clip.height());
  if (!parent.isFlipped) frame.origin.y = NSHeight(parent.bounds) - NSMaxY(frame);
  float ratio = scale / backing;
  float map[] = {float((clip.tl.x-originX)*scale), float((clip.tl.y-originY)*scale),
                 ratio, float(std::abs(1.0/ratio - std::round(1.0/ratio)) < 1e-5)};
  bool changed = !NSEqualRects(s->view.frame,frame) || s->backing != backing ||
                 memcmp(map,s->map,sizeof(map));
  if (changed) {
    memcpy(s->map,map,sizeof(map));
    s->backing = backing;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    s->view.frame = frame;
    CAMetalLayer* layer = (CAMetalLayer*)s->view.layer;
    layer.contentsScale = backing;
    layer.drawableSize = [parent convertSizeToBacking:frame.size];
    [CATransaction commit];
  }
  return changed || s->refresh;
}

MetalDesktop::Result MetalDesktop::present(PlatformPixelBuffer& source,
                                          const core::Region& changed)
{
  NSWindow* window = s->view.window;
  // Prime a newly attached layer once. AppKit may publish its first occlusion
  // change after the initial draw. Preserve queued damage until it is visible.
  bool hidden = !window || NSIsEmptyRect(s->view.frame) || window.isMiniaturized ||
    (s->inFlight && !(window.occlusionState & NSWindowOcclusionStateVisible));
  if (hidden) {
    if (!s->suspended)
      metalLog.debug("Suspended: viewport %.0fx%.0f, window visible %d, occlusion %lu",
                     NSWidth(s->view.frame), NSHeight(s->view.frame), window.isVisible,
                     (unsigned long)window.occlusionState);
    s->suspended = true;
    return Hidden;
  }
  s->suspended = false;
  // One command at a time. Never modify the shared texture while the GPU
  // samples it, and never wait for the GPU on the input thread.
  if (s->inFlight) {
    if (s->inFlight.status == MTLCommandBufferStatusError) return Failed;
    if (s->inFlight.status != MTLCommandBufferStatusCompleted) return Busy;
    s->inFlight = nil;
  }
  CAMetalLayer* layer = (CAMetalLayer*)s->view.layer;
  core::Region upload(changed);
  if (s->texture.width != (NSUInteger)source.width() || s->texture.height != (NSUInteger)source.height()) {
    if (source.width() > 16384 || source.height() > 16384) return Failed;
    auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                  width:source.width() height:source.height() mipmapped:NO];
    desc.storageMode = MTLStorageModeShared;
    desc.usage = MTLTextureUsageShaderRead;
    s->texture = [layer.device newTextureWithDescriptor:desc];
    if (!s->texture) return Failed;
    upload.reset(source.getRect());
  }
  id<CAMetalDrawable> drawable = [layer nextDrawable];
  if (!drawable) return Failed;
  std::vector<core::Rect> rects;
  upload.get_rects(&rects);
  size_t pixels = 0;
  for (const auto& r : rects) {
    int stride;
    const uint8_t* data = source.getBuffer(r,&stride);
    [s->texture replaceRegion:MTLRegionMake2D(r.tl.x,r.tl.y,r.width(),r.height())
                  mipmapLevel:0 withBytes:data bytesPerRow:size_t(stride)*4];
    pixels += size_t(r.width())*r.height();
  }
  auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
  auto target = pass.colorAttachments[0];
  target.texture = drawable.texture;
  target.loadAction = MTLLoadActionDontCare;
  target.storeAction = MTLStoreActionStore;
  id<MTLCommandBuffer> command = [s->queue commandBuffer];
  id<MTLRenderCommandEncoder> encoder = [command renderCommandEncoderWithDescriptor:pass];
  if (!encoder) return Failed;
  [encoder setRenderPipelineState:s->pipeline];
  [encoder setFragmentTexture:s->texture atIndex:0];
  [encoder setFragmentBytes:s->map length:sizeof(s->map) atIndex:0];
  [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [encoder endEncoding];
#ifdef VNC_TEST_DRAWABLE
  extern void testCaptureDrawable(id<MTLCommandBuffer>, id<CAMetalDrawable>);
  testCaptureDrawable(command, drawable);
#endif
  [command presentDrawable:drawable];
  [command commit];
  s->inFlight = command;
  s->refresh = false;
  metalLog.debug("Presented %zu rectangles, %zu pixels uploaded",rects.size(),pixels);
  return Presented;
}

void MetalDesktop::decoration(int slot, Surface* surface, int x, int y, unsigned alpha)
{
  VNCDecorationView* v = s->decorations[slot];
  if (!surface) {
    [v removeFromSuperview];
    s->decorations[slot] = nil;
    return;
  }
  NSView* parent = s->view.superview;
  if (!v) {
    s->decorations[slot] = v = [VNCDecorationView new];
    v.wantsLayer = YES;
    [parent addSubview:v];
  }
  int w = surface->width(), h = surface->height();
  NSRect frame = NSMakeRect(x, parent.isFlipped ? y : NSHeight(parent.bounds)-y-h, w, h);
  // FLTK surfaces can be freed on the next timer tick; retain owned pixels.
  NSData* bytes = [NSData dataWithBytes:surface->pixels() length:size_t(w)*h*4];
  CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)bytes);
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef image = CGImageCreate(w,h,8,32,w*4,space,
    kCGImageAlphaPremultipliedFirst | (unsigned)kCGBitmapByteOrder32Little,
    provider,nullptr,false,kCGRenderingIntentDefault);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  v.frame = frame;
  v.layer.contents = (__bridge id)image;
  v.layer.opacity = alpha/255.0;
  [CATransaction commit];
  CGImageRelease(image);
  CGColorSpaceRelease(space);
  CGDataProviderRelease(provider);
}
