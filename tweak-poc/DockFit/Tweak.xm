#include <initializer_list>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../Logic.h"

static char DFKey;
@interface DFState : NSObject
@property(nonatomic,weak) UIView *background;
@property(nonatomic,assign) CGRect nativeFrame;
@property(nonatomic,assign) CGRect lastApplied;
@property(nonatomic,assign) BOOL applied;
@end
@implementation DFState
@end

static id DFGet(id obj, NSString *name) {
 SEL s=NSSelectorFromString(name);
 NSMethodSignature *sig=[obj methodSignatureForSelector:s];
 if(!sig||sig.numberOfArguments!=2||sig.methodReturnType[0]!='@') return nil;
 return ((id(*)(id,SEL))objc_msgSend)(obj,s);
}
static UIView *DFFindClass(UIView *root, Class cls, NSUInteger depth) {
 if(!root||!cls||depth>5) return nil;
 if([root isKindOfClass:cls]) return root;
 for(UIView *v in root.subviews) { UIView *found=DFFindClass(v,cls,depth+1); if(found) return found; }
 return nil;
}
static BOOL DFIsBackground(UIView *v,UIView *dock,UIView *list) {
 return [v isKindOfClass:UIView.class]&&v!=dock&&v!=list&&v.superview&&
 [v isDescendantOfView:dock]&&![list isDescendantOfView:v]&&![v isDescendantOfView:list];
}
static UIView *DFBackground(UIView *dock,UIView *list) {
 for(NSString *key in @[@"backgroundView",@"_backgroundView",@"dockBackgroundView"]) {
  id value=DFGet(dock,key); if(DFIsBackground(value,dock,list)) return value;
 }
 // Only verified object ivars with an explicit background name, not arbitrary memory.
 for(const char *name : {"_backgroundView","_dockBackgroundView"}) {
  Ivar iv=class_getInstanceVariable([dock class],name);
  if(iv&&ivar_getTypeEncoding(iv)[0]=='@') {
   id value=object_getIvar(dock,iv); if(DFIsBackground(value,dock,list)) return value;
  }
 }
 // Fail closed instead of replacing arbitrary views.
 return nil;
}
static PFRect PF(CGRect r){return (PFRect){r.origin.x,r.origin.y,r.size.width,r.size.height};}
static CGRect CG(PFRect r){return CGRectMake(r.x,r.y,r.w,r.h);}
static void DFIcons(UIView *view,UIView *target,Class iconClass,PFRect *rect,NSUInteger depth,NSUInteger *count) {
 if(!view||depth>7||view.hidden||view.alpha<.01||*count>64) return;
 if([view isKindOfClass:iconClass]) {
  if(!DFGet(view,@"icon")) return;
  UIView *shape=DFGet(view,@"iconImageView");
  if(![shape isKindOfClass:UIView.class]||![shape isDescendantOfView:view]) shape=view;
  CGRect b=[shape convertRect:shape.bounds toView:target];
  if(pf_valid(PF(b))) { *rect=pf_union(*rect,PF(b)); ++*count; }
  return;
 }
 for(UIView *v in view.subviews) DFIcons(v,target,iconClass,rect,depth+1,count);
}
// Find only actual Home Screen page indicators, excluding dock descendants.
// All rectangles are converted to the background parent's coordinate system.
static void DFDotLimit(UIView *v,UIView *dock,UIView *target,PFRect icons,PFRect proposed,double *limit,NSUInteger depth,NSUInteger *budget) {
 if(!v||!*budget||depth>18||v.hidden||v.alpha<.01||v==dock) return;
 --*budget;
 NSString *name=NSStringFromClass(v.class);
 BOOL dot=[v isKindOfClass:UIPageControl.class]||([name hasPrefix:@"SB"]&&[name containsString:@"PageControl"]);
 BOOL pill=[name hasPrefix:@"SB"]&&[name containsString:@"Search"]&&
  ([name containsString:@"Pill"]||[name containsString:@"Button"]||[name containsString:@"Affordance"]);
 BOOL material=[v isKindOfClass:UIVisualEffectView.class]||[name containsString:@"MaterialView"]||[name containsString:@"BackdropView"];
 if(dot||pill||material) {
  CGRect r=[v convertRect:v.bounds toView:target];
  PFRect p=PF(r);
  BOOL centered=fabs((p.x+p.w/2)-(proposed.x+proposed.w/2))<40;
  BOOL smallMaterial=!material||(centered&&p.w>=24&&p.w<=230&&p.h>=10);
  if(pf_valid(p)&&p.h<=80&&smallMaterial&&p.y+p.h/2<icons.y+icons.h/2&&
     p.x<proposed.x+proposed.w&&p.x+p.w>proposed.x&&p.y+p.h+5>proposed.y&&p.y<icons.y+4)
   *limit=fmax(*limit,p.y+p.h+5);
  // Traverse the actual pill's blur children too; some page controls are smaller than their backdrop.
 }
 if([name hasSuffix:@"IconView"]) return;
 for(UIView *sub in v.subviews.reverseObjectEnumerator) DFDotLimit(sub,dock,target,icons,proposed,limit,depth+1,budget);
}
static NSDictionary *prefs;
static void DFLoad() {
 prefs=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.dockfit.plist"] ?: @{};
}
static double DFNumber(NSString *key,double fallback,double min,double max) {
 id n=prefs[key]; if(![n isKindOfClass:NSNumber.class]) return fallback;
 double d=[n doubleValue]; return isfinite(d)?fmin(max,fmax(min,d)):fallback;
}
static void DFApply(UIView *dock) {
 if(!dock.window||!NSThread.isMainThread) return;
 DFState *state=objc_getAssociatedObject(dock,&DFKey);
 UIView *list=DFFindClass(dock,NSClassFromString(@"SBDockIconListView"),0);
 if(!list) list=DFFindClass(dock,NSClassFromString(@"SBIconListView"),0);
 UIView *bg=list?DFBackground(dock,list):nil;
 if(state.applied && state.background && (state.background!=bg||!DFNumber(@"Enabled",1,0,1))) {
  if(pf_equal(PF(state.background.frame),PF(state.lastApplied))) state.background.frame=state.nativeFrame;
  state.applied=NO;
 }
 if(!bg||bg.hidden||!DFNumber(@"Enabled",1,0,1)||!CGAffineTransformIsIdentity(bg.transform)) return;
 if(!state||state.background!=bg) {
  state=[DFState new]; state.background=bg; objc_setAssociatedObject(dock,&DFKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 }
 CGRect current=bg.frame;
 if(!state.applied||!pf_equal(PF(current),PF(state.lastApplied))) state.nativeFrame=current;
 if(!pf_valid(PF(state.nativeFrame))) return;
 // Geometry in the actual background's parent coordinates.
 PFRect icons={0,0,0,0}; NSUInteger count=0;
 Class iconClass=NSClassFromString(@"SBIconView");
 if(!iconClass) return;
 DFIcons(list,bg.superview,iconClass,&icons,0,&count);
 BOOL manual=DFNumber(@"Manual",0,0,1);
 if(!manual&&(!count||count>64)) {
  if(state.applied && pf_equal(PF(bg.frame),PF(state.lastApplied))) bg.frame=state.nativeFrame;
  state.applied=NO; return;
 }
 PFRect result=pf_fit(icons,PF(state.nativeFrame),manual,
  DFNumber(@"PaddingX",20,0,60), DFNumber(@"PaddingY",18,0,60),
  DFNumber(@"Width",state.nativeFrame.size.width,20,500),
  DFNumber(@"Height",state.nativeFrame.size.height,20,500),
  DFNumber(@"OffsetX",0,-200,200),DFNumber(@"OffsetY",0,-300,300));
 // Keep the 20/18pt padding wherever space permits, but trim overflowing edges
 // rather than shifting the background off its icons.
 UIWindow *window=dock.window;
 if(DFNumber(@"ConstrainToScreen",1,0,1)) {
  PFRect screen=PF([window convertRect:window.bounds toView:bg.superview]);
  double inset=DFNumber(@"ScreenInset",6,0,20);
  PFRect bounds={screen.x+inset,screen.y+inset,screen.w-2*inset,screen.h-2*inset};
  if(pf_valid(bounds)) result=pf_intersect(result,bounds);
 }
 if(!manual&&count&&pf_valid(result)&&DFNumber(@"AvoidPageDots",1,0,1)) {
  double top=result.y; NSUInteger budget=1400;
  // Scan only when existing geometry is close to the Home Screen page controls.
  DFDotLimit(window,dock,bg.superview,icons,result,&top,0,&budget);
  // When no visible pill/backdrop candidate is found, reserve a conservative 8pt upper padding
  // for multi-row docks (the user screenshot shows the Search pill occupying this space).
  if(top<=result.y&&count>4) top=fmax(top,icons.y-8);
  // Never cut into the upper icon row, even if a containing material view is oversized.
  top=pf_dock_safe_top(result.y,top,icons.y,8);
  if(top>result.y&&top<result.y+result.h) {
   result.h-=top-result.y; result.y=top;
  }
 }
 if(!pf_valid(result)||result.w>dock.window.bounds.size.width+80||result.h>dock.window.bounds.size.height/2) return;
 CGRect target=CG(result);
 if(!pf_equal(PF(current),result)) bg.frame=target;
 state.lastApplied=target; state.applied=YES;
}
%group DockFit
%hook SBDockView
-(void)layoutSubviews {
 %orig;
 DFApply((UIView *)self);
}
%end
%end
%ctor {
 if(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion==16&&NSClassFromString(@"SBDockView")) {
  DFLoad(); %init(DockFit);
 }
}
