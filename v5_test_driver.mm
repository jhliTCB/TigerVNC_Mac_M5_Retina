// Test-only object linked into a separate Viewer; never shipped in the app.
// Deliver native events to this process's own window, without global input.
#include <FL/Fl.H>
#include <FL/Fl_Window.H>
#include <FL/x.H>
#include <FL/Fl_Choice.H>
#include <FL/Fl_Button.H>
#include <core/Configuration.h>
#include "OptionsDialog.h"
#include "parameters.h"
#include "cocoa.h"
#include "fltk/Fl_Navigation.h"
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include "PlatformPixelBuffer.h"
#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <typeinfo>
#include <cassert>
extern int fl_send_system_handlers(void*);

// Construct a process-local wheel event for the real responder hit by AppKit.
@interface VNCWheelTestEvent : NSEvent {
@public NSWindow* target;
}
@end
@implementation VNCWheelTestEvent
- (NSWindow*)window { return target; }
- (CGFloat)deltaX { return 0; }
- (CGFloat)deltaY { return 1; }
@end


static void dump(Fl_Widget* w, int depth=0) {
  fprintf(stderr,"MOUSE-TEST %*s%s %d,%d %dx%d\n",depth*2,"",
          typeid(*w).name(),w->x(),w->y(),w->w(),w->h());
  if (Fl_Group* g=w->as_group())
    for(int i=0;i<g->children();i++) dump(g->child(i),depth+1);
}
static NSPoint injectedPoint;
static bool injecting=false;
static NSWindow* testWindow=nil;
static IMP originalMouseLocation,originalSendEvent;
static NSPoint injectedMouseLocation(id self,SEL selector) {
  return self==testWindow && injecting?injectedPoint:((NSPoint(*)(id,SEL))originalMouseLocation)(self,selector);
}
static void filteredSendEvent(id self,SEL selector,NSEvent* event) {
  // Ignore unrelated physical mouse activity in this test window only.
  // This keeps the recorded packets deterministic while the user works.
  NSEventType type=event.type;
  if(self==testWindow && !injecting && (type==NSEventTypeMouseMoved || type==NSEventTypeLeftMouseDown ||
    type==NSEventTypeLeftMouseUp || type==NSEventTypeLeftMouseDragged ||
    type==NSEventTypeRightMouseDown || type==NSEventTypeRightMouseUp ||
    type==NSEventTypeRightMouseDragged || type==NSEventTypeOtherMouseDown ||
    type==NSEventTypeOtherMouseUp || type==NSEventTypeOtherMouseDragged))return;
  ((void(*)(id,SEL,NSEvent*))originalSendEvent)(self,selector,event);
}
static void send(Fl_Window* w,NSEventType type,int x,int y) {
  NSWindow* n=(NSWindow*)fl_xid(w);
  // Keep the native NSWindow's class unchanged. Intercept the two methods
  // only within this test process, and filter solely the test desktop.
  Class original=object_getClass(n);
  if(!originalMouseLocation) {
    Method method=class_getInstanceMethod(original,@selector(mouseLocationOutsideOfEventStream));
    originalMouseLocation=method_getImplementation(method);
    class_addMethod(original,@selector(mouseLocationOutsideOfEventStream),
                    (IMP)injectedMouseLocation,method_getTypeEncoding(method));
    method=class_getInstanceMethod(original,@selector(sendEvent:));
    originalSendEvent=method_getImplementation(method);
    class_addMethod(original,@selector(sendEvent:),(IMP)filteredSendEvent,method_getTypeEncoding(method));
  }
  testWindow=n;
  injectedPoint=NSMakePoint(x,w->h()-y);
  injecting=true;
  NSEvent* e=[NSEvent mouseEventWithType:type
    location:NSMakePoint(x,w->h()-y) modifierFlags:0
    timestamp:[NSProcessInfo processInfo].systemUptime
    windowNumber:n.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
  // mouseEventWithType: defaults buttonNumber to zero even for right/other.
  CGEventRef cg=CGEventCreateCopy([e CGEvent]);
  int button=(type==NSEventTypeRightMouseDown || type==NSEventTypeRightMouseUp)?1:
    ((type==NSEventTypeOtherMouseDown || type==NSEventTypeOtherMouseUp)?2:0);
  CGEventSetIntegerValueField(cg,kCGMouseEventButtonNumber,button);
  e=[NSEvent eventWithCGEvent:cg];
  [n sendEvent:e];
  CFRelease(cg);
  injecting=false;
}
static Fl_Widget* findViewport(Fl_Widget* w) {
  if(strstr(typeid(*w).name(),"Viewport"))return w;
  if(Fl_Group* g=w->as_group())for(int i=0;i<g->children();i++)
    if(Fl_Widget* v=findViewport(g->child(i)))return v;
  return nullptr;
}
static Fl_Widget* findLabel(Fl_Widget* w,const char* label,bool groupOnly=false) {
  if(w->label() && strcmp(w->label(),label)==0 && (!groupOnly || w->as_group()))return w;
  if(Fl_Group* g=w->as_group())for(int i=0;i<g->children();i++)
    if(Fl_Widget* v=findLabel(g->child(i),label,groupOnly))return v;
  return nullptr;
}
static Fl_Widget* findType(Fl_Widget* w,const char* name) {
  if(strstr(typeid(*w).name(),name))return w;
  if(Fl_Group* g=w->as_group())for(int i=0;i<g->children();i++)
    if(Fl_Widget* v=findType(g->child(i),name))return v;
  return nullptr;
}
static void applyZoom(int percentage,bool cancel=false) {
  int previous=(int)displayScale;
  OptionsDialog::showDialog();
  Fl_Window* dialog=Fl::first_window();
  Fl_Widget* page=findLabel(dialog,"Scaling",true);
  Fl_Widget* navigation=findType(dialog,"Fl_Navigation");
  assert(page && navigation);
  // Fl_Navigation privately inherits Fl_Group; its C-style downcast is only
  // needed in this test driver to select the same page as the sidebar button.
  ((Fl_Navigation*)navigation)->value(page);
  Fl_Choice* choice=(Fl_Choice*)findType(page,"Fl_Choice");
  assert(choice && choice->size()==6 && choice->value()==(previous-100)/25);
  choice->value((percentage-100)/25);
  Fl_Button* metal = (Fl_Button*)findLabel(page,"Use Metal renderer");
  assert(metal);
  bool previousMetal=useMetal;
  bool newMetal=(percentage==125 || percentage==175 || percentage==100);
  metal->value(newMetal);
  Fl_Choice* fps=(Fl_Choice*)findLabel(page,"Frame rate:");
  assert(fps && fps->size()==5);
  int priorFPS=(int)maxRenderFPS;
  int selected=(percentage-100)/25%4;
  const int rates[]={15,30,60,0};
  fps->value(selected);
  Fl::flush();
  if(const char* path=getenv("RETINA_TEST_OPTIONS_CAPTURE")) {
    if(percentage==150 && !cancel) {
      NSWindow* n=(NSWindow*)fl_xid(dialog);
      NSView* view=n.contentView;
      NSBitmapImageRep* rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
      [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
      [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[NSString stringWithUTF8String:path] atomically:YES];
    }
  }
  Fl_Widget* button=findLabel(dialog,cancel?"Cancel":"OK");
  assert(button);button->do_callback();
  assert((int)displayScale==(cancel?previous:percentage));
  assert((bool)useMetal==(cancel?previousMetal:newMetal));
  assert((int)maxRenderFPS==(cancel?priorFPS:rates[selected]));
  if(!cancel && percentage==150 && getenv("RETINA_TEST_SAVE_PATH")) {
    const char* path=getenv("RETINA_TEST_SAVE_PATH");
    saveViewerParameters(path,"127.0.0.1::5999");
    displayScale.setParam(100);
    loadViewerParameters(path);
    assert((int)displayScale==150);
  }
  fprintf(stderr,"OPTIONS-TEST %s %d%% -> %d%%\n",cancel?"Cancel":"OK",percentage,(int)displayScale);
}
// Allocate a named pasteboard only in the instrumented viewer process.
static NSPasteboard* board;
static id testPasteboard(id,SEL) { return board; }
extern void fl_trigger_clipboard_notify(int);
static void verifyPaste(void*) {
  NSString* data = [board stringForType:NSPasteboardTypeString];
  if ([data isEqualToString:@"Linux 中文\nline 2"]) {
    fprintf(stderr,"CLIPBOARD-TEST passed\n");
    return;
  }
  Fl::repeat_timeout(.05,verifyPaste);
}

// Test-only GPU readback observes the actual render target after drawing.
static double strokes[41];
static unsigned sentKeys;
void testQuartzEcho(PlatformPixelBuffer& source) {
  if (!getenv("RETINA_TEST_ECHO") || source.width()<10 || source.height()<10) return;
  int stride;
  auto* marker=source.getBuffer(core::Rect(8,8,9,9),&stride);
  unsigned seq=marker[2];
  if(marker[0]==199 && marker[1]==72 && seq>0 && seq<=sentKeys) {
    fprintf(stderr,"ECHO-QUARTZ %u %.3f\n",seq,(CACurrentMediaTime()-strokes[seq])*1000);
  }
}
void testCaptureDrawable(id<MTLCommandBuffer> cmd,id<CAMetalDrawable> drawable) {
  auto texture=drawable.texture;
  if (getenv("RETINA_TEST_ECHO")) {
    id<MTLBuffer> marker=[texture.device newBufferWithLength:256 options:MTLResourceStorageModeShared];
    id<MTLBlitCommandEncoder> blit=[cmd blitCommandEncoder];
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(8,8,0)
               sourceSize:MTLSizeMake(1,1,1) toBuffer:marker destinationOffset:0
      destinationBytesPerRow:256 destinationBytesPerImage:256];
    [blit endEncoding];
    // Copy the timestamp table now. The presentation callback is asynchronous.
    NSData* times=[NSData dataWithBytes:strokes length:sizeof(strokes)];
    [drawable addPresentedHandler:^(id<MTLDrawable> d) {
      const uint8_t* m=(const uint8_t*)marker.contents;
      if(m[0]==199 && m[1]==72 && m[2]>0 && m[2]<=40 && d.presentedTime>0) {
        double start=((const double*)times.bytes)[m[2]];
        if(start>0) fprintf(stderr,"ECHO-METAL %u %.3f\n",m[2],(d.presentedTime-start)*1000);
      }
    }];
    [marker release];
  }
  const char* path = getenv("RETINA_TEST_PIXELS");
  if (!path) return;
  NSUInteger row = (4*texture.width+255)&~255UL;
  id<MTLBuffer> buf = [texture.device newBufferWithLength:row*texture.height
                              options:MTLResourceStorageModeShared];
  id<MTLBlitCommandEncoder> blit = [cmd blitCommandEncoder];
  [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
              sourceSize:MTLSizeMake(texture.width,texture.height,1)
                toBuffer:buf destinationOffset:0 destinationBytesPerRow:row
           destinationBytesPerImage:row*texture.height];
  [blit endEncoding];
  NSString* filename=[NSString stringWithUTF8String:path];
  NSUInteger w=texture.width,h=texture.height;
  [cmd addCompletedHandler:^(id<MTLCommandBuffer> buffer){
    if (buffer.status != MTLCommandBufferStatusCompleted) return;
    NSMutableData* data=[NSMutableData dataWithBytes:&w length:sizeof(w)];
    [data appendBytes:&h length:sizeof(h)];
    for(NSUInteger y=0;y<h;y++) [data appendBytes:(char*)buf.contents+y*row length:w*4];
    [data writeToFile:filename atomically:YES];
  }];
  [buf release];
}

static void typeEcho(void* data) {
  Fl_Window* w=(Fl_Window*)data;
  NSWindow* n=(NSWindow*)fl_xid(w);
  Fl::focus(findViewport(w));
  strokes[++sentKeys]=CACurrentMediaTime();
  for (auto t:{NSEventTypeKeyDown,NSEventTypeKeyUp}) {
    auto e=[NSEvent keyEventWithType:t location:NSZeroPoint modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:n.windowNumber context:nil
        characters:@"a" charactersIgnoringModifiers:@"a" isARepeat:NO keyCode:0];
    assert(fl_send_system_handlers(e));
  }
  if (sentKeys<40) Fl::add_timeout(.110+(sentKeys%4)*.011,typeEcho,data);
}
static int stage=0;
static int eventIndex=0;
static int fullscreenWait=0;
struct MouseStep { NSEventType type; int x,y; };
static const MouseStep steps[]={
  {NSEventTypeMouseMoved,41,37},{NSEventTypeMouseMoved,42,38},
  {NSEventTypeLeftMouseDown,41,37},{NSEventTypeLeftMouseDragged,51,47},
  {NSEventTypeLeftMouseUp,51,47},{NSEventTypeRightMouseDown,107,73},
  {NSEventTypeRightMouseUp,107,73},{NSEventTypeOtherMouseDown,61,43},
  {NSEventTypeOtherMouseUp,61,43}
};
static void tick(void*) {
  Fl_Window* w=Fl::first_window();
  if(!w || !w->label() || !strstr(w->label(),"Retina JPEG")) {
    Fl::repeat_timeout(.1,tick);return;
  }
  if(getenv("RETINA_TEST_LIFECYCLE") && stage>=2) {
    NSWindow* n=(NSWindow*)fl_xid(w);
    bool native=(n.styleMask & NSWindowStyleMaskFullScreen)!=0;
    if((native!=(stage==2) || bool(w->fullscreen_active())!=(stage==2)) && fullscreenWait++<60) {
      Fl::repeat_timeout(.1,tick);return;
    }
    fprintf(stderr,"FULLSCREEN-TEST stage=%d native=%d fltk=%d style=%lu behavior=%lu\n",stage,native,w->fullscreen_active(),(unsigned long)n.styleMask,(unsigned long)n.collectionBehavior);
    assert(native==(stage==2) && bool(w->fullscreen_active())==(stage==2));
    if(stage==3)assert(w->w()==240 && w->h()==160);
  }
  if(eventIndex==0)dump(w);
  Fl_Widget* v=findViewport(w);
  if(!v){fprintf(stderr,"MOUSE-TEST no viewport\n");exit(1);}
  if(eventIndex==0 && !sentKeys && getenv("RETINA_TEST_ECHO")) typeEcho(w);
  if(eventIndex==0 && stage==0 && getenv("RETINA_TEST_KEYBOARD")) {
    Fl::focus(v);
    NSWindow* n=(NSWindow*)fl_xid(w);
    for(NSEventType type:{NSEventTypeKeyDown,NSEventTypeKeyUp}) {
      NSEvent* e=[NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:n.windowNumber context:nil
        characters:@"a" charactersIgnoringModifiers:@"a" isARepeat:NO keyCode:0];
      assert(fl_send_system_handlers(e));
    }
    fprintf(stderr,"KEYBOARD-TEST native a down/up sent\n");
  }
  if (getenv("RETINA_TEST_CLIP") && eventIndex==0 && stage==(getenv("RETINA_TEST_LIFECYCLE")?2:0)) {
    Fl::focus(v);
    [board clearContents];
    [board setString:@"Mac 中文\nline 2" forType:NSPasteboardTypeString];
    fl_trigger_clipboard_notify(1);
    Fl::add_timeout(.05,verifyPaste);
  }
  int x=v->x(),y=v->y();
  const MouseStep& step=steps[eventIndex++];
  send(w,step.type,x+step.x,y+step.y);
  if(eventIndex==2 && getenv("RETINA_TEST_WHEEL")) {
    NSWindow* n=(NSWindow*)fl_xid(w);
    NSPoint p=NSMakePoint(v->x()+42,n.contentView.isFlipped?v->y()+38:w->h()-v->y()-38);
    NSView* target=[n.contentView hitTest:p];
    assert(target && ![target isKindOfClass:NSClassFromString(@"VNCMetalView")]);
    VNCWheelTestEvent* e=[VNCWheelTestEvent new];
    e->target=n;
    [target scrollWheel:e];
    [e release];
  }
  if(eventIndex==2 && getenv("RETINA_TEST_CURSOR")) {
    // Inspect this window's retained cursor. currentCursor is global and can
    // refer to another app because these tests never move the physical mouse.
    NSCursor* cursor=Fl_X::i(w)->cursor;
    double ratio=cocoa_framebuffer_scale(w);
    assert(cursor && std::abs(cursor.image.size.width-24/ratio)<1e-6);
    assert(std::abs(cursor.image.size.height-24/ratio)<1e-6);
    assert(std::abs(cursor.hotSpot.x-4/ratio)<1e-6 && std::abs(cursor.hotSpot.y-6/ratio)<1e-6);
    fprintf(stderr,"CURSOR-TEST %.6g points, hotspot %.6g,%.6g\n",24/ratio,4/ratio,6/ratio);
  }
  if(eventIndex<int(sizeof(steps)/sizeof(steps[0]))){Fl::repeat_timeout(.04,tick);return;}
  eventIndex=0;
  fprintf(stderr,"MOUSE-TEST dispatched native events, stage=%d\n",stage);fflush(stderr);
  if(getenv("RETINA_TEST_OPTIONS")) {
    if(stage==0)applyZoom(200,true);
    if(stage<5){
      stage++;
      applyZoom(stage==5?100:100+stage*25);
      Fl::repeat_timeout(.2,tick);
    } else {fprintf(stderr,"OPTIONS-TEST complete\n");fflush(stderr);}
  } else if(getenv("RETINA_TEST_LIFECYCLE")) {
    if(stage==0){w->size(240,160);stage++;Fl::repeat_timeout(.5,tick);}
    else if(stage==1){
      NSWindow* n=(NSWindow*)fl_xid(w);
      [NSApp activateIgnoringOtherApps:YES];
      [n makeKeyAndOrderFront:nil];
      [[n standardWindowButton:NSWindowZoomButton] performClick:nil];
      fullscreenWait=0;stage++;Fl::repeat_timeout(1.8,tick);
    } else if(stage==2){w->fullscreen_off();fullscreenWait=0;stage++;Fl::repeat_timeout(1.8,tick);}
    else {fprintf(stderr,"MOUSE-TEST lifecycle complete\n");fflush(stderr);}
  }
}
static void restoreDesktop(void* data) {
  NSWindow* w=(NSWindow*)data;
  assert(w.isMiniaturized);
  fprintf(stderr,"VISIBILITY-TEST restoring\n");
  [w deminiaturize:nil];
  [w makeKeyAndOrderFront:nil];
  [w release];
}
static void hideDesktop(void*) {
  Fl_Window* w=Fl::first_window();
  if(!w || !w->shown() || !findViewport(w)) {
    Fl::repeat_timeout(.04,hideDesktop);
    return;
  }
  NSWindow* n=(NSWindow*)fl_xid(w);
  fprintf(stderr,"VISIBILITY-TEST minimizing\n");
  [n miniaturize:nil];
  Fl::add_timeout(2.6,restoreDesktop,[n retain]);
}
static void answerReconnect(void*) {
  for(Fl_Window* w=Fl::first_window();w;w=Fl::next_window(w)) {
    if(Fl_Widget* button=findLabel(w,"Reconnect")) {
      fprintf(stderr,"RECONNECT-TEST pressed Reconnect\n");
      button->do_callback();
      return;
    }
  }
  Fl::repeat_timeout(.1,answerReconnect);
}
__attribute__((constructor)) static void start() { if (getenv("RETINA_TEST_CLIP")) {
    board=[[NSPasteboard pasteboardWithUniqueName] retain];
    method_setImplementation(class_getClassMethod([NSPasteboard class],@selector(generalPasteboard)),
                             (IMP)testPasteboard);
  }
  if(getenv("RETINA_TEST_RECONNECT")) Fl::add_timeout(.1,answerReconnect);
  if(getenv("RETINA_TEST_VISIBILITY")) Fl::add_timeout(.22,hideDesktop);
  else Fl::add_timeout(2,tick); }
