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
  DFNumber(@"PaddingX",12,0,60), DFNumber(@"PaddingY",10,0,60),
  DFNumber(@"Width",state.nativeFrame.size.width,20,500),
  DFNumber(@"Height",state.nativeFrame.size.height,20,500),
  DFNumber(@"OffsetX",0,-200,200),DFNumber(@"OffsetY",0,-300,300));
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
