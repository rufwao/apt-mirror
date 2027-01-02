#pragma once
#include <math.h>
#include <stdbool.h>
typedef struct { double x,y,w,h; } PFRect;
static inline bool pf_valid(PFRect r) {
 return isfinite(r.x)&&isfinite(r.y)&&isfinite(r.w)&&isfinite(r.h)&&r.w>0&&r.h>0;
}
static inline PFRect pf_union(PFRect a, PFRect b) {
 if(!pf_valid(a)) return b;
 if(!pf_valid(b)) return a;
 double x=fmin(a.x,b.x), y=fmin(a.y,b.y);
 return (PFRect){x,y,fmax(a.x+a.w,b.x+b.w)-x,fmax(a.y+a.h,b.y+b.h)-y};
}
static inline PFRect pf_fit(PFRect icons, PFRect native, bool manual,
 double px,double py,double width,double height,double dx,double dy) {
 if(!pf_valid(native)||(!manual&&!pf_valid(icons))) return native;
 PFRect r=manual?(PFRect){native.x+(native.w-width)/2,native.y+(native.h-height)/2,width,height}:
  (PFRect){icons.x-px,icons.y-py,icons.w+2*px,icons.h+2*py};
 r.x+=dx; r.y+=dy; return pf_valid(r)?r:native;
}
static inline bool pf_equal(PFRect a,PFRect b) {
 return fabs(a.x-b.x)<.25&&fabs(a.y-b.y)<.25&&fabs(a.w-b.w)<.25&&fabs(a.h-b.h)<.25;
}
static inline bool pf_bottom_pan(double startY,double height,double dx,double dy) {
 return isfinite(startY)&&isfinite(height)&&isfinite(dx)&&isfinite(dy)&&height>0&&
 startY>=height-40&&startY<=height&&dy<=-55&&-dy>1.6*fabs(dx);
}

// The PoC must leave compact Control Center and interactive module content alone.
static inline bool pf_cc_background_gesture(bool enabled, bool expanded, bool outside, bool interactive) {
 return enabled&&expanded&&outside&&!interactive;
}

static inline PFRect pf_intersect(PFRect a,PFRect b) {
 if(!pf_valid(a)||!pf_valid(b)) return (PFRect){0,0,0,0};
 double x=fmax(a.x,b.x),y=fmax(a.y,b.y);
 double w=fmin(a.x+a.w,b.x+b.w)-x,h=fmin(a.y+a.h,b.y+b.h)-y;
 return w>0&&h>0?(PFRect){x,y,w,h}:(PFRect){0,0,0,0};
}

static inline bool pf_bottom_pan_fast(double startY,double height,double dx,double dy) {
 return isfinite(startY)&&isfinite(height)&&isfinite(dx)&&isfinite(dy)&&height>0&&
 startY>=height-40&&startY<=height&&dy<=-35&&-dy>1.4*fabs(dx);
}

// Preserve the native animation but cap acceleration so the visible motion lasts >=70ms.
static inline double pf_animation_factor(double duration,double speed,double requested) {
 if(!isfinite(duration)||!isfinite(speed)||!isfinite(requested)||duration<=0||speed<=0||requested<=1) return 1;
 return fmax(1,fmin(requested,duration/(speed*0.07)));
}

// Keep a minimum top padding around icons even when an obstacle's container overshoots.
static inline double pf_dock_safe_top(double desired,double requested,double icon_top,double min_pad) {
 if(!isfinite(desired)||!isfinite(requested)||!isfinite(icon_top)||!isfinite(min_pad)||min_pad<0) return desired;
 return fmax(desired,fmin(requested,icon_top-min_pad));
}

// Observe bottom-edge motion early, before the system's nested modal collapses.
static inline bool pf_cc_early_edge(double startY,double height,double dx,double dy) {
 return isfinite(startY)&&isfinite(height)&&isfinite(dx)&&isfinite(dy)&&height>0&&
 startY>=height-40&&startY<=height&&dy<=-14&&-dy>1.5*fabs(dx);
}
static inline bool pf_cc_tap_end(double dx,double dy,double elapsed) {
 return isfinite(dx)&&isfinite(dy)&&isfinite(elapsed)&&elapsed>=0&&elapsed<=.45&&hypot(dx,dy)<=10;
}

static inline double pf_cc_fade_seconds(double ms) {
 if(!isfinite(ms)) return .16;
 return fmin(500,fmax(50,ms))/1000;
}

// A verified QuickCC2 list allows taps only outside its panel or on bare
// non-interactive backgrounds; row/scroll/control interactions always win.
static inline bool pf_cc_quick_blank(bool hard,bool scroll,bool outside,bool bare,bool interactive) {
 return !hard&&!scroll&&!interactive&&(outside||bare);
}

// Only a known presentation dimmer outside the modal may override the generic
// hard/interactive rejection. Real cells/scroll controls are filtered upstream.
static inline bool pf_cc_quick_surface(bool hard,bool scroll,bool outside,bool bare,bool interactive,bool dimmer) {
 if(scroll) return false;
 if(outside&&dimmer) return true;
 return !hard&&(outside||(bare&&!interactive));
}
static inline bool pf_cc_quick_pan_start(bool hard,bool scroll,double distanceFromBottom) {
 return !hard&&isfinite(distanceFromBottom)&&distanceFromBottom>=0&&distanceFromBottom<=(scroll?20:40);
}

// A plain UIControl is only a QuickCC2 dismiss backdrop if it is large,
// list-owned (direct or known close action), and outside actual scroll content.
// Do not override an unrelated control action.
static inline bool pf_cc_quick_backdrop(bool large,bool direct,bool closeAction,bool otherAction,bool inScroll) {
 return large&&!inScroll&&!otherAction&&(direct||closeAction);
}
