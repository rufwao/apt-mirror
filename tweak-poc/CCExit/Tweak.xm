#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <cstring>
#import "../Logic.h"

static char CCKey;
static __weak UIViewController *activeOverlay;
static BOOL tapEnabled=YES, swipeEnabled=YES, enabled=YES, diagnostics=YES, fastDismiss=NO;
static double dismissDuration=.16;
static NSInteger overlayPresentationState=0;
static NSString *const CCPrefsDomain=@"com.rufwao.ccexit";
static void CCLoadPrefs(void) {
 CFPreferencesAppSynchronize((__bridge CFStringRef)CCPrefsDomain);
 NSDictionary *file=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.ccexit.plist"] ?: @{};
 id (^value)(NSString *)=^id(NSString *key){
  id v=CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,(__bridge CFStringRef)CCPrefsDomain));
  return v ?: file[key];
 };
 id v;
 enabled=(v=value(@"Enabled"))?[v boolValue]:YES;
 tapEnabled=(v=value(@"TapEnabled"))?[v boolValue]:YES;
 swipeEnabled=(v=value(@"SwipeEnabled"))?[v boolValue]:YES;
 diagnostics=(v=value(@"Diagnostics"))?[v boolValue]:YES;
 fastDismiss=(v=value(@"NoAnimation"))?[v boolValue]:NO;
 id ms=value(@"FadeMilliseconds");
 id legacy=value(@"DismissDuration");
 dismissDuration=[ms isKindOfClass:NSNumber.class]?pf_cc_fade_seconds([ms doubleValue]):
 ([legacy isKindOfClass:NSNumber.class]?pf_cc_fade_seconds([legacy doubleValue]*1000):.16);
}
static void CCPrefsChanged(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef userInfo) {
 (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
 dispatch_async(dispatch_get_main_queue(),^{CCLoadPrefs();});
}

static void CCLog(NSString *msg) {
 if(!diagnostics||!msg) return;
 static dispatch_queue_t logQueue; static dispatch_once_t once;
 dispatch_once(&once,^{logQueue=dispatch_queue_create("com.rufwao.ccexit.log",DISPATCH_QUEUE_SERIAL);});
 NSDate *stamp=[NSDate date];
 dispatch_async(logQueue,^{
 // Local-only bounded diagnostic log: class names, recognizer decisions, no content or touch coordinates.
 NSString *dir=@"/var/mobile/Library/Logs", *path=[dir stringByAppendingPathComponent:@"CCExit.log"];
 NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
 if([attrs fileSize]>65536) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
 [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
 NSData *data=[[NSString stringWithFormat:@"%@ %@\n",stamp,msg] dataUsingEncoding:NSUTF8StringEncoding];
 if(![[NSFileManager defaultManager] fileExistsAtPath:path]) [data writeToFile:path atomically:YES];
 else {
  @try { NSFileHandle *f=[NSFileHandle fileHandleForWritingAtPath:path]; [f seekToEndOfFile]; [f writeData:data]; [f closeFile]; } @catch(NSException *e) { (void)e; }
 }
 NSLog(@"[CCExit] %@",msg);
 });
}
static BOOL CCBool(id obj, NSString *name, BOOL *known) {
 SEL s=NSSelectorFromString(name); NSMethodSignature *sig=[obj methodSignatureForSelector:s];
 if(!sig||sig.numberOfArguments!=2||!(sig.methodReturnType[0]=='B'||sig.methodReturnType[0]=='c')) {if(known)*known=NO; return NO;}
 if(known)*known=YES;
 return ((BOOL(*)(id,SEL))objc_msgSend)(obj,s);
}
static id CCObject(id object,NSString *name) {
 SEL s=NSSelectorFromString(name);
 NSMethodSignature *sig=[object methodSignatureForSelector:s];
 if(!sig||sig.numberOfArguments!=2||sig.methodReturnType[0]!='@') return nil;
 return ((id(*)(id,SEL))objc_msgSend)(object,s);
}
static id CCController(void) {
 Class cls=NSClassFromString(@"SBControlCenterController");
 return CCObject(cls,@"sharedInstance");
}
static BOOL CCVisible(id controller) {BOOL known=NO; BOOL visible=CCBool(controller,@"isVisible",&known); return controller&&(!known||visible); }
static BOOL CCCanDismiss(id controller) {
 for(NSString *name in @[@"dismissAnimated:completion:",@"dismissAnimated:"]) {
  NSMethodSignature *sig=[controller methodSignatureForSelector:NSSelectorFromString(name)];
  if(!sig||sig.methodReturnType[0]!='v') continue;
  NSUInteger n=[name hasSuffix:@"completion:"]?4:3;
  if(sig.numberOfArguments!=n) continue;
  const char *a=[sig getArgumentTypeAtIndex:2];
  if(a[0]!='B'&&a[0]!='c') continue;
  if(n==4&&[sig getArgumentTypeAtIndex:3][0]!='@') continue;
  return YES;
 }
 return NO;
}
static BOOL CCDismiss(void) {
 id c=CCController(); if(!c||!CCVisible(c)||!CCCanDismiss(c)) {CCLog(@"dismiss unavailable: controller missing, not visible or selector unsupported"); return NO;}
 SEL completion=NSSelectorFromString(@"dismissAnimated:completion:");
 NSMethodSignature *s=[c methodSignatureForSelector:completion];
 if(s&&s.numberOfArguments==4&&s.methodReturnType[0]=='v'&&
 ([s getArgumentTypeAtIndex:2][0]=='B'||[s getArgumentTypeAtIndex:2][0]=='c')&&[s getArgumentTypeAtIndex:3][0]=='@') {
  CCLog(@"calling full dismissAnimated:NO completion:"); ((void(*)(id,SEL,BOOL,id))objc_msgSend)(c,completion,NO,nil); return YES;
 }
 SEL simple=NSSelectorFromString(@"dismissAnimated:");
 s=[c methodSignatureForSelector:simple];
 if(s&&s.numberOfArguments==3&&s.methodReturnType[0]=='v'&&
 ([s getArgumentTypeAtIndex:2][0]=='B'||[s getArgumentTypeAtIndex:2][0]=='c')) {
  CCLog(@"calling full dismissAnimated:NO"); ((void(*)(id,SEL,BOOL))objc_msgSend)(c,simple,NO); return YES;
 }
 return NO;
}
// QuickCC2 2.0.1's published rootless binary identifies QC2ListViewController
// and uses UIKit presentation APIs. Only its exact controller is treated specially.
static UIViewController *CCFindQuickList(UIViewController *vc,UIWindow *host,NSUInteger depth,NSUInteger *budget) {
 if(!vc||depth>12||!*budget) return nil;
 --*budget;
 UIViewController *presented=vc.presentedViewController;
 UIViewController *found=CCFindQuickList(presented,host,depth+1,budget);
 if(found) return found;
 if([NSStringFromClass(vc.class) isEqualToString:@"QC2ListViewController"]&&
    vc.isViewLoaded&&vc.view.window==host&&!vc.isBeingDismissed) return vc;
 for(UIViewController *child in vc.childViewControllers.reverseObjectEnumerator) {
  found=CCFindQuickList(child,host,depth+1,budget); if(found) return found;
 }
 return nil;
}
static UIViewController *CCQuickList(UIWindow *host) {
 if(!host||!NSClassFromString(@"QC2ListViewController")) return nil;
 NSUInteger budget=100;
 UIViewController *found=CCFindQuickList(activeOverlay,host,0,&budget);
 if(!found) {budget=100; found=CCFindQuickList(host.rootViewController,host,0,&budget);}
 return found;
}
static BOOL CCInteractive(UIView *v,UIView *root) {
 for(UIView *p=v;p&&p!=root;p=p.superview) {
  if([p isKindOfClass:UIControl.class]||[p isKindOfClass:UIScrollView.class]||[p isKindOfClass:UITextView.class]) return YES;
  NSString *n=NSStringFromClass(p.class);
  if([n containsString:@"Slider"]||[n containsString:@"Button"]||[n containsString:@"ModuleContainer"]||[n containsString:@"CollectionView"]) return YES;
 }
 return NO;
}
// Controls and actionable cell descendants must never trigger an exit.
// A bare scrolling surface is allowed only for a verified bottom-edge swipe, or explicitly
// identified blank focus/media view. No broad acceptance of arbitrary descendants.
static BOOL CCHardControl(UIView *v,UIView *root) {
 for(UIView *p=v;p&&p!=root;p=p.superview) {
  NSString *n=NSStringFromClass(p.class);
  if([p isKindOfClass:UIControl.class]||[p isKindOfClass:UITableViewCell.class]||
     [p isKindOfClass:UICollectionViewCell.class]||[p isKindOfClass:UITextView.class]||
     [n containsString:@"Slider"]||[n containsString:@"Button"]||[n containsString:@"Cell"]||
     [n containsString:@"Switch"]||[n containsString:@"Toggle"]||[n containsString:@"Scrubber"]) return YES;
 }
 return NO;
}
// A table/scroll view owns touch interactions, even if the hit is its empty
// padding. Never turn row selection or pull-to-refresh into a CC exit.
static BOOL CCQuickScroll(UIView *hit,UIView *host) {
 for(UIView *p=hit;p&&p!=host;p=p.superview)
  if([p isKindOfClass:UIScrollView.class]) return YES;
 return NO;
}
static BOOL CCQuickBlank(UIView *hit,UIWindow *host,UIViewController *list,UITouch *touch) {
 if(!hit||!list||list.view.window!=host) return NO;
 UIView *panel=list.presentationController.presentedView ?: list.view;
 BOOL outside=!CGRectContainsPoint(panel.bounds,[touch locationInView:panel]);
 BOOL bare=hit==list.view||hit==panel||hit==host||
  [hit isMemberOfClass:UIView.class]||[hit isKindOfClass:UIVisualEffectView.class];
 return pf_cc_quick_blank(CCHardControl(hit,host),CCQuickScroll(hit,host),
   outside,bare,CCInteractive(hit,host));
}
static BOOL CCHomeSurfaceName(NSString *n) {
 return [@[@"HUCCSmartGridView",@"HUCCSmartGridContentView",@"HUCCSmartGridContainerView",
 @"HUGridView",@"HUGridCollectionView",@"HUQuickControlCollectionView",@"HUQuickControlContainerView",
 @"HUCCSmartGridCollectionView",@"HUCCSmartGridContentContainerView",@"HUCCSmartGridScrollView",
 @"HUGridLayoutView",@"HUHomeControlView"] containsObject:n];
}
static BOOL CCHomeBlank(UIView *hit,UIView *host,UIView *expanded,CGPoint point) {
 if(!hit||!host||CCHardControl(hit,host)) return NO;
 BOOL bare=[hit isMemberOfClass:UIView.class]||[hit isKindOfClass:UIVisualEffectView.class]||
  CCHomeSurfaceName(NSStringFromClass(hit.class));
 BOOL known=NO,large=NO;
 for(UIView *p=hit;p&&p!=host;p=p.superview) {
  NSString *n=NSStringFromClass(p.class);
  if(CCHomeSurfaceName(n)) {
   known=YES;
   CGRect r=[p convertRect:p.bounds toView:host];
   large|=r.size.width>=host.bounds.size.width*.65&&r.size.height>=host.bounds.size.height*.25;
  }
  if([p isKindOfClass:UICollectionView.class]) {
   UICollectionView *c=(UICollectionView*)p;
   if([c indexPathForItemAtPoint:[host convertPoint:point toView:c]]) return NO;
  }
 }
 // Only recognised Home backgrounds (or their bare wrapper children), not controls.
 return bare&&known&&(large||expanded!=nil);
}
static BOOL CCDirectBlank(UIView *v,UIView *root,UIView *expanded) {
 if(!v||CCHardControl(v,root)) return NO;
 NSString *n=NSStringFromClass(v.class);
 if([n isEqualToString:@"MRUControlCenterView"]||[n isEqualToString:@"FCUIActivityListContentView"]||
    [n isEqualToString:@"HUQuickControlCollectionView"]||[n isEqualToString:@"HUQuickControlContainerView"]) return expanded!=nil;
 if([n hasPrefix:@"HU"]&&([n containsString:@"Background"]||[n containsString:@"Backdrop"]||
     [n isEqualToString:@"HUCCSmartGridView"]||[n isEqualToString:@"HUCCSmartGridContentView"]||
     [n isEqualToString:@"HUGridView"]||[n isEqualToString:@"HUGridCollectionView"])) return expanded!=nil;
 // A direct touch on the bare scroll background is distinct from a touch on a module/cell.
 if([n isEqualToString:@"CCUIScrollView"]) return YES;
 // Do not treat the background of a compact toggle as a dismiss surface.
 for(UIView *p=v;p&&p!=root;p=p.superview) {
  if([NSStringFromClass(p.class) containsString:@"CCUIContentModule"]&&!expanded) return NO;
 }
 if([n hasPrefix:@"CCUI"]&&([n containsString:@"Background"]||[n containsString:@"Backdrop"])) return expanded!=nil||[n containsString:@"Backdrop"];
 return v==root||([v isMemberOfClass:UIView.class]&&!CCInteractive(v,root));
}
static UIView *CCExpanded(UIView *v, NSUInteger depth, NSUInteger *budget) {
 if(!v||depth>16||!*budget||v.hidden||v.alpha<.01) return nil;
 --*budget;
 NSString *name=NSStringFromClass(v.class);
 // Existing logs show focus/media can have a full-screen container. Detect these
 // and Home detail surfaces by class plus size, never by name alone in compact mode.
 if(v.window) {
  CGRect r=[v convertRect:v.bounds toView:v.window];
  CGSize screen=v.window.bounds.size;
  BOOL full=r.size.width>=screen.width*.65&&r.size.height>=screen.height*.35;
  BOOL special=[name isEqualToString:@"FCUIActivityListContentView"]||[name isEqualToString:@"MRUControlCenterView"]||
    ([name hasPrefix:@"HU"]&&([name containsString:@"Control"]||[name containsString:@"Accessory"]||[name containsString:@"SmartGrid"]));
  if(full&&special) return v;
 }
 if([name containsString:@"CCUIContentModule"]&&[name containsString:@"ContainerView"]) {
  BOOL known=NO; BOOL expanded=CCBool(v,@"isExpanded",&known);
  if(!known) expanded=CCBool(v,@"expanded",&known);
  if(!known) {
   Ivar iv=class_getInstanceVariable(v.class,"_expanded");
   const char *enc=iv?ivar_getTypeEncoding(iv):NULL;
   if(enc&&(enc[0]=='B'||enc[0]=='c')) {
    unsigned char value=0;
    memcpy(&value,(const char *)(__bridge const void *)v+ivar_getOffset(iv),1);
    expanded=value!=0;
   }
  }
  if(expanded) return v;
 }
 for(UIView *sub in v.subviews.reverseObjectEnumerator) {
  UIView *result=CCExpanded(sub,depth+1,budget); if(result) return result;
 }
 return nil;
}
@interface CCExitTarget:NSObject<UIGestureRecognizerDelegate>
@property(nonatomic,weak) UIView *root;
@property(nonatomic,weak) UIWindow *host;
@property(nonatomic,assign) BOOL tapEligible;
@property(nonatomic,assign) BOOL panEligible;
@property(nonatomic,assign) CGPoint start;
@property(nonatomic,assign) BOOL busy;
@property(nonatomic,assign) NSUInteger closeToken;
@property(nonatomic,assign) CGFloat originalAlpha;
@property(nonatomic,assign) BOOL visualActive;
@property(nonatomic,strong) UIView *frozenFrame;
@property(nonatomic,weak) UITouch *rawTouch;
@property(nonatomic,assign) CGPoint rawStart;
@property(nonatomic,assign) NSTimeInterval rawTime;
@property(nonatomic,assign) BOOL rawTap;
@property(nonatomic,assign) BOOL rawPan;
@property(nonatomic,weak) UIViewController *quickAtStart;
-(void)observeEvent:(UIEvent*)event;
-(void)restoreVisuals;
@property(nonatomic,strong) UITapGestureRecognizer *tap;
@property(nonatomic,strong) UIPanGestureRecognizer *pan;
@end
@implementation CCExitTarget
-(BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldReceiveTouch:(UITouch*)t {
 UIView *root=self.root; UIWindow *host=self.host;
 if(g==self.tap) self.tapEligible=NO; else self.panEligible=NO;
 if(!enabled||!root||!host||root.window!=host||host.hidden||self.busy||!CCVisible(CCController())) return NO;
 UIViewController *quick=CCQuickList(host);
 if(overlayPresentationState==0||(overlayPresentationState==3&&!quick)) return NO;
 if(quick) self.quickAtStart=quick; else if(!self.busy) self.quickAtStart=nil;
 CGPoint touchPoint=[t locationInView:host];
 UIView *hitView=t.view;
 // Before UIKit sendEvent, the touch's view may not yet be populated.
 if(!hitView||hitView==host) hitView=[host hitTest:touchPoint withEvent:nil] ?: hitView;
 BOOL hard=CCHardControl(hitView,host);
 NSString *hit=NSStringFromClass(hitView.class);
 if(g==self.pan) {
  // At the home-bar edge, the upward swipe should dismiss the CC at *any* depth.
  // Don't wait for expansion detection or reject merely because the panel fills the screen.
  self.start=[t locationInView:host];
  self.panEligible=swipeEnabled&&!hard&&self.start.y>=CGRectGetMaxY(host.bounds)-40&&(!quick||!CCQuickScroll(hitView,host)||self.start.y>=CGRectGetMaxY(host.bounds)-20);
  if(self.panEligible) {CCLog([NSString stringWithFormat:@"pan edge accepted state=%ld hit=%@",(long)overlayPresentationState,hit]);}
  return self.panEligible;
 }
 if(quick) {
  self.tapEligible=tapEnabled&&CCQuickBlank(hitView,host,quick,t);
  CCLog([NSString stringWithFormat:@"QuickCC2 tap %@ hit=%@ hard=%d scroll=%d",self.tapEligible?@"accepted":@"rejected",hit,hard,CCQuickScroll(hitView,host)]);
  return self.tapEligible;
 }
 NSUInteger budget=1400; UIView *expanded=CCExpanded(host,0,&budget);
 // Some detailed controllers are UIKit presentations (Home accessory details).
 UIViewController *presented=activeOverlay.presentedViewController;
 for(NSUInteger i=0;presented&&presented.presentedViewController&&i<8;i++) presented=presented.presentedViewController;
 if(presented&&presented.isViewLoaded&&presented.view.window==host&&
    ![presented isKindOfClass:UIAlertController.class]&&![presented isKindOfClass:UIActivityViewController.class]) {
  NSString *n=NSStringFromClass(presented.class);
  if([n hasPrefix:@"HU"]||[n hasPrefix:@"FCUI"]||[n hasPrefix:@"MRU"]||[n hasPrefix:@"CCUI"]) expanded=presented.view;
 }
 BOOL outside=expanded&&!CGRectContainsPoint(expanded.bounds,[t locationInView:expanded]);
 BOOL interactive=CCInteractive(hitView,host);
 BOOL homeBlank=CCHomeBlank(hitView,host,expanded,touchPoint);
 BOOL blank=CCDirectBlank(hitView,root,expanded)||homeBlank;
 if(blank&&[hitView isKindOfClass:UICollectionView.class]) {
  UICollectionView *collection=(UICollectionView*)hitView;
  // An actual accessory cell remains actionable even if the collection itself was hit.
  if([collection indexPathForItemAtPoint:[host convertPoint:touchPoint toView:collection]]) blank=NO;
 }
 // A known blank background can already dismiss compact CC natively. This fallback
 // also handles Home details when the original expanded-container class is absent.
 // Actual sliders/buttons/cells always win.
 self.tapEligible=tapEnabled&&!hard&&((outside&&!interactive)||blank);
 CCLog([NSString stringWithFormat:@"tap %@ state=%ld expanded=%@ presented=%@ hit=%@ outside=%d interactive=%d blank=%d hard=%d homeBlank=%d",self.tapEligible?@"accepted":@"rejected",(long)overlayPresentationState,expanded?NSStringFromClass(expanded.class):@"none",presented?NSStringFromClass(presented.class):@"none",hit,outside,interactive,blank,hard,homeBlank]);
 return self.tapEligible;
}
-(BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer*)g {
 if(g!=self.pan) return YES;
 CGPoint v=[self.pan velocityInView:self.host]; BOOL accept=self.panEligible&&v.y<0&&-v.y>1.4*fabs(v.x); 
 CCLog(accept?@"pan began":@"pan velocity rejected"); return accept;
}
-(BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other { return YES; }
-(void)restoreVisuals {
 ++self.closeToken;
 UIWindow *host=self.host;
 if(self.visualActive) {
  [self.frozenFrame removeFromSuperview]; self.frozenFrame=nil;
  CGFloat original=self.originalAlpha;
  [UIView performWithoutAnimation:^{host.alpha=original;}];
 }
 self.visualActive=NO; self.busy=NO; self.rawTap=NO; self.rawPan=NO; self.quickAtStart=nil;
}
// Explicitly remove the verified QuickCC2 modal before asking SpringBoard
// to dismiss CC; otherwise UIKit may consume the first dismiss at the modal.
-(void)dismissQuickThenCC:(NSUInteger)token {
 if(self.closeToken!=token||!self.busy) return;
 UIViewController *quick=CCQuickList(self.host);
 __weak CCExitTarget *weakSelf=self;
 void (^finish)(void)=^{
  CCExitTarget *strong=weakSelf;
  if(!strong||strong.closeToken!=token||!strong.busy) return;
  if(!CCVisible(CCController())) { [strong restoreVisuals]; return; }
  CCLog(@"QuickCC2 full CC dismissal");
  CCDismiss();
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
   CCExitTarget *again=weakSelf;
   if(again&&again.closeToken==token&&again.busy&&overlayPresentationState!=0&&overlayPresentationState!=3&&CCVisible(CCController())) {
    CCLog(@"QuickCC2 bounded retry"); CCDismiss();
   }
  });
 };
 // If native handling already removed the list, no extra modal dismissal.
 if(quick&&quick.presentingViewController&& !quick.isBeingDismissed) {
  CCLog(@"QuickCC2 dismiss verified list controller without animation");
  [quick dismissViewControllerAnimated:NO completion:finish];
 } else if(self.quickAtStart.isBeingDismissed) {
  // The native gesture may have started its own sheet dismissal. Give that
  // transition a bounded opportunity to finish, then request the full exit.
  UIViewController *transitioning=self.quickAtStart;
  id<UIViewControllerTransitionCoordinator> coordinator=transitioning.transitionCoordinator;
  BOOL registered=coordinator&&[coordinator animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context){finish();}];
  if(!registered) dispatch_async(dispatch_get_main_queue(),finish);
 } else { finish(); }
 // Keep recovery bounded even if UIKit never invokes its completion.
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.45*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  CCExitTarget *again=weakSelf;
  if(again&&again.closeToken==token&&again.busy) {[again restoreVisuals]; CCLog(@"QuickCC2 cleanup watchdog");}
 });
}
-(void)close {
 UIWindow *host=self.host;
 if(!enabled||self.busy||!self.root.window||self.root.window!=host||!CCVisible(CCController())||!CCCanDismiss(CCController())) return;
 BOOL quickPath=(CCQuickList(host)!=nil||self.quickAtStart!=nil);
 self.busy=YES; self.rawTap=NO; self.rawPan=NO;
 NSUInteger token=++self.closeToken;
 if(fastDismiss) {
  if(quickPath) [self dismissQuickThenCC:token];
  else if(!CCDismiss()) self.busy=NO;
  return;
 }
 self.originalAlpha=host.alpha;
 self.visualActive=YES;
 // Freeze only the visible CC surface in memory for one short fade, so any
 // native collapse behind it is not visually exposed. Never save the snapshot.
 @try {
  UIView *f=[host snapshotViewAfterScreenUpdates:NO];
  if(f&&f!=host) {f.frame=host.bounds; f.userInteractionEnabled=NO; f.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight; [host addSubview:f]; self.frozenFrame=f;}
 } @catch(NSException *e) { (void)e; }
 CCLog([NSString stringWithFormat:@"direct CC exit fade %.0fms snapshot=%d",dismissDuration*1000,self.frozenFrame!=nil]);
 __weak CCExitTarget *weakSelf=self;
 [UIView animateWithDuration:dismissDuration delay:0 options:UIViewAnimationOptionCurveEaseOut|UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
  host.alpha=.015;
 } completion:^(__unused BOOL finished){
  CCExitTarget *strong=weakSelf;
  if(!strong||strong.closeToken!=token||!strong.visualActive) return;
  if(quickPath) { [strong dismissQuickThenCC:token]; return; }
  if(overlayPresentationState!=0&&CCVisible(CCController())) {
   if(!CCDismiss()) {[strong restoreVisuals]; return;}
  } else {[strong restoreVisuals]; return;}
  // If the first call was consumed by a nested Home controller, the CC is
  // still visible and not in the closing state. Retry once while invisible.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.10*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
   CCExitTarget *again=weakSelf;
   if(again&&again.closeToken==token&&again.visualActive&&overlayPresentationState!=0&&
      overlayPresentationState!=3&&CCVisible(CCController())) {
    CCLog(@"nested dismissal remained visible; retrying full exit once"); CCDismiss();
   }
  });
  // If a private controller does not report state=0, restore the window anyway.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
   CCExitTarget *again=weakSelf;
   if(again&&again.closeToken==token&&again.visualActive) {CCLog(@"direct fade cleanup watchdog"); [again restoreVisuals];}
  });
 }];
}
-(void)observeEvent:(UIEvent*)event {
 // Observe the originating CC window before native recognizers act. Do not consume
 // the event or suppress controls; the gesture recognizers remain a fallback.
 if(!enabled||event.type!=UIEventTypeTouches||self.busy) return;
 UIWindow *host=self.host; UIView *root=self.root;
 if(!root||root.window!=host||!CCVisible(CCController())||overlayPresentationState==0||(overlayPresentationState==3&&!CCQuickList(host)&&!self.quickAtStart)) return;
 NSSet<UITouch*> *touches=event.allTouches;
 if(touches.count!=1) {self.rawTouch=nil; self.rawTap=NO; self.rawPan=NO; return;}
 UITouch *t=touches.anyObject;
 if(t.window&&t.window!=host) return;
 CGPoint point=[t locationInView:host];
 if(t.phase==UITouchPhaseBegan) {
  self.rawTouch=t; self.rawStart=point; self.rawTime=t.timestamp;
  self.rawTap=self.tap&&[self gestureRecognizer:self.tap shouldReceiveTouch:t];
  self.rawPan=self.pan&&[self gestureRecognizer:self.pan shouldReceiveTouch:t];
  return;
 }
 if(t!=self.rawTouch) return;
 CGFloat dx=point.x-self.rawStart.x,dy=point.y-self.rawStart.y;
 if(hypot(dx,dy)>10) self.rawTap=NO;
 if(self.rawPan&&pf_cc_early_edge(self.rawStart.y-CGRectGetMinY(host.bounds),host.bounds.size.height,dx,dy)&&
   (t.phase==UITouchPhaseMoved||t.phase==UITouchPhaseEnded)) {
  self.rawPan=NO; CCLog(@"early edge swipe observed before native gesture"); [self close]; return;
 }
 if(t.phase==UITouchPhaseEnded) {
  BOOL tap=self.rawTap&&pf_cc_tap_end(dx,dy,t.timestamp-self.rawTime);
  self.rawTouch=nil; self.rawTap=NO; self.rawPan=NO;
  if(tap) {CCLog(@"blank tap observed before native gesture"); [self close];}
 } else if(t.phase==UITouchPhaseCancelled) {
  self.rawTouch=nil; self.rawTap=NO; self.rawPan=NO;
 }
}
-(void)tapped:(UITapGestureRecognizer*)g { if(self.tapEligible&&g.state==UIGestureRecognizerStateRecognized) {CCLog(@"tap recognized"); [self close];} }
-(void)panned:(UIPanGestureRecognizer*)g {
 if(!self.panEligible||self.busy) return;
 if(g.state!=UIGestureRecognizerStateChanged&&g.state!=UIGestureRecognizerStateEnded) return;
 CGPoint d=[g translationInView:self.host];
 BOOL accept=pf_bottom_pan_fast(self.start.y-CGRectGetMinY(self.host.bounds),self.host.bounds.size.height,d.x,d.y);
 if(accept) {self.panEligible=NO; CCLog(@"pan threshold reached; dismiss before release"); [self close];}
 else if(g.state==UIGestureRecognizerStateEnded) CCLog(@"pan distance rejected");
}
@end
static void CCInstall(UIViewController *vc) {
 UIView *root=vc.viewIfLoaded; UIWindow *window=root.window;
 if(!root||!window||window.hidden) return;
 CCExitTarget *t=objc_getAssociatedObject(window,&CCKey);
 activeOverlay=vc;
 if(t) {t.root=root; return;}
 // Install on the CC window, so touches in the expanded overlay reach the recognizers.
 t=[CCExitTarget new]; t.root=root; t.host=window;
 {
  t.tap=[[UITapGestureRecognizer alloc] initWithTarget:t action:@selector(tapped:)];
  t.tap.delegate=t; t.tap.cancelsTouchesInView=NO; t.tap.delaysTouchesBegan=NO; t.tap.delaysTouchesEnded=NO; [window addGestureRecognizer:t.tap];
 }
 {
  t.pan=[[UIPanGestureRecognizer alloc] initWithTarget:t action:@selector(panned:)];
  t.pan.delegate=t; t.pan.maximumNumberOfTouches=1; t.pan.cancelsTouchesInView=NO;
  t.pan.delaysTouchesBegan=NO; t.pan.delaysTouchesEnded=NO; [window addGestureRecognizer:t.pan];
 }
 objc_setAssociatedObject(window,&CCKey,t,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 CCLog([NSString stringWithFormat:@"installed root=%@ window=%@ controller=%@ dismiss=%d",NSStringFromClass(root.class),NSStringFromClass(window.class),NSStringFromClass([CCController() class]),CCCanDismiss(CCController())]);
}
%group CCExit
%hook CCUIModularControlCenterOverlayViewController
-(void)viewDidAppear:(BOOL)animated {
 %orig; CCLoadPrefs(); CCLog(@"overlay viewDidAppear"); CCInstall((UIViewController*)self);
}
-(void)viewDidLayoutSubviews {
 %orig; CCInstall((UIViewController*)self);
}
-(void)setPresentationState:(NSInteger)state {
 overlayPresentationState=state;
 // A native collapse may occur behind the frozen frame; only a full state=0 ends the exit.
 %orig; CCLog([NSString stringWithFormat:@"presentation state=%ld",(long)state]);
 if(state==0||state==3) {UIWindow *w=((UIViewController*)self).viewIfLoaded.window; CCExitTarget *target=w?objc_getAssociatedObject(w,&CCKey):nil; target.tapEligible=NO; target.panEligible=NO; if(state==0){[target restoreVisuals]; CCLog(@"CC fully dismissed");}}
 __weak UIViewController *vc=(UIViewController*)self;
 dispatch_async(dispatch_get_main_queue(),^{ if(vc) CCInstall(vc); });
}
%end
%hook SBControlCenterWindow
-(void)sendEvent:(UIEvent*)event {
 CCExitTarget *target=objc_getAssociatedObject(self,&CCKey);
 [target observeEvent:event];
 %orig;
}
%end
%end
%ctor {
 CCLoadPrefs();
 if(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion!=16) return;
 CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,CCPrefsChanged,
 CFSTR("com.rufwao.ccexit/preferences.changed"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
 if(!NSClassFromString(@"CCUIModularControlCenterOverlayViewController"))
  dlopen("/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/ControlCenterUIKit",RTLD_LAZY|RTLD_LOCAL);
 if(NSClassFromString(@"CCUIModularControlCenterOverlayViewController")) {
  %init(CCExit); CCLog(@"CCExit 0.1.2 loaded, overlay class found");
 } else CCLog(@"CCExit 0.1.2 loaded, overlay class missing");
}
