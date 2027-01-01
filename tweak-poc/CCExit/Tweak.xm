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
static double animationSpeed=10.0;
static __weak UIWindow *animationWindow;
static CFTimeInterval animationDeadline=0, edgeDeadline=0;
static NSUInteger animationCount=0;
static NSInteger overlayPresentationState=0;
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
// Accelerate only animations added to the Control Center window and its layer tree
// during a bounded dismissal window. Never apply a global SpringBoard drag coefficient.
static void CCArmAnimation(UIWindow *w) {
 if(!w||fastDismiss||animationSpeed<=1) return;
 if(animationWindow!=w||CACurrentMediaTime()>animationDeadline) animationCount=0;
 animationWindow=w; animationDeadline=CACurrentMediaTime()+1.0;
}
static BOOL CCLayerInside(CALayer *layer,CALayer *root) {
 for(NSUInteger i=0;layer&&i<64;i++,layer=layer.superlayer) if(layer==root) return YES;
 return NO;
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
  CCLog(fastDismiss?@"calling dismissAnimated:NO completion:":@"calling dismissAnimated:YES completion:"); ((void(*)(id,SEL,BOOL,id))objc_msgSend)(c,completion,!fastDismiss,nil); return YES;
 }
 SEL simple=NSSelectorFromString(@"dismissAnimated:");
 s=[c methodSignatureForSelector:simple];
 if(s&&s.numberOfArguments==3&&s.methodReturnType[0]=='v'&&
 ([s getArgumentTypeAtIndex:2][0]=='B'||[s getArgumentTypeAtIndex:2][0]=='c')) {
  CCLog(fastDismiss?@"calling dismissAnimated:NO":@"calling dismissAnimated:YES"); ((void(*)(id,SEL,BOOL))objc_msgSend)(c,simple,!fastDismiss); return YES;
 }
 return NO;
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
static BOOL CCDirectBlank(UIView *v,UIView *root,UIView *expanded) {
 if(!v||CCHardControl(v,root)) return NO;
 NSString *n=NSStringFromClass(v.class);
 if([n isEqualToString:@"MRUControlCenterView"]||[n isEqualToString:@"FCUIActivityListContentView"]||
    [n isEqualToString:@"HUQuickControlCollectionView"]||[n isEqualToString:@"HUQuickControlContainerView"]) return expanded!=nil;
 if([n hasPrefix:@"HU"]&&([n containsString:@"Background"]||[n containsString:@"Backdrop"]||
     [n isEqualToString:@"HUCCSmartGridView"])) return expanded!=nil;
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
@property(nonatomic,strong) UITapGestureRecognizer *tap;
@property(nonatomic,strong) UIPanGestureRecognizer *pan;
@end
@implementation CCExitTarget
-(BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldReceiveTouch:(UITouch*)t {
 UIView *root=self.root; UIWindow *host=self.host;
 if(g==self.tap) self.tapEligible=NO; else self.panEligible=NO;
 if(!root||!host||root.window!=host||host.hidden||self.busy||!CCVisible(CCController())) return NO;
 if(overlayPresentationState==0||overlayPresentationState==3) return NO;
 BOOL hard=CCHardControl(t.view,host);
 NSString *hit=NSStringFromClass(t.view.class);
 if(g==self.pan) {
  // At the home-bar edge, the upward swipe should dismiss the CC at *any* depth.
  // Don't wait for expansion detection or reject merely because the panel fills the screen.
  self.start=[t locationInView:host];
  self.panEligible=swipeEnabled&&!hard&&self.start.y>=CGRectGetMaxY(host.bounds)-40;
  if(self.panEligible) {edgeDeadline=CACurrentMediaTime()+1.2; CCLog([NSString stringWithFormat:@"pan edge accepted state=%ld hit=%@",(long)overlayPresentationState,hit]);}
  return self.panEligible;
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
 BOOL interactive=CCInteractive(t.view,host);
 BOOL blank=CCDirectBlank(t.view,root,expanded);
 if(blank&&[t.view isKindOfClass:UICollectionView.class]) {
  UICollectionView *collection=(UICollectionView*)t.view;
  // An actual accessory cell remains actionable even if the collection itself was hit.
  if([collection indexPathForItemAtPoint:[t locationInView:collection]]) blank=NO;
 }
 // A known blank background can already dismiss compact CC natively. This fallback
 // also handles Home details when the original expanded-container class is absent.
 // Actual sliders/buttons/cells always win.
 self.tapEligible=tapEnabled&&!hard&&((outside&&!interactive)||blank);
 CCLog([NSString stringWithFormat:@"tap %@ state=%ld expanded=%@ presented=%@ hit=%@ outside=%d interactive=%d blank=%d hard=%d",self.tapEligible?@"accepted":@"rejected",(long)overlayPresentationState,expanded?NSStringFromClass(expanded.class):@"none",presented?NSStringFromClass(presented.class):@"none",hit,outside,interactive,blank,hard]);
 return self.tapEligible;
}
-(BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer*)g {
 if(g!=self.pan) return YES;
 CGPoint v=[self.pan velocityInView:self.host]; BOOL accept=self.panEligible&&v.y<0&&-v.y>1.4*fabs(v.x); if(accept) {edgeDeadline=CACurrentMediaTime()+1.2; CCArmAnimation(self.host);}
 CCLog(accept?@"pan began":@"pan velocity rejected"); return accept;
}
-(BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other { return YES; }
-(void)close {
 if(self.busy||!self.root.window||self.root.window!=self.host) return;
 self.busy=YES;
 CCArmAnimation(self.host);
 if(!CCDismiss()) { self.busy=NO; return; }
 __weak CCExitTarget *weakSelf=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.20*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ weakSelf.busy=NO; });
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
 if(tapEnabled) {
  t.tap=[[UITapGestureRecognizer alloc] initWithTarget:t action:@selector(tapped:)];
  t.tap.delegate=t; t.tap.cancelsTouchesInView=NO; t.tap.delaysTouchesBegan=NO; t.tap.delaysTouchesEnded=NO; [window addGestureRecognizer:t.tap];
 }
 if(swipeEnabled) {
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
 %orig; CCLog(@"overlay viewDidAppear"); CCInstall((UIViewController*)self);
}
-(void)viewDidLayoutSubviews {
 %orig; CCInstall((UIViewController*)self);
}
-(void)setPresentationState:(NSInteger)state {
 overlayPresentationState=state;
 // Home's native swipe can initiate dismissal before our recognizer reaches the threshold.
 // Arm at the native state transition too so the same speed applies to that path.
 if(state==3&&CACurrentMediaTime()<edgeDeadline) CCArmAnimation(((UIViewController*)self).viewIfLoaded.window);
 %orig; CCLog([NSString stringWithFormat:@"presentation state=%ld",(long)state]);
 if(state==0||state==3) {UIWindow *w=((UIViewController*)self).viewIfLoaded.window; CCExitTarget *target=w?objc_getAssociatedObject(w,&CCKey):nil; target.tapEligible=NO; target.panEligible=NO; if(state==0){target.busy=NO; CCLog([NSString stringWithFormat:@"dismissal finished: %lu accelerated CA animations",(unsigned long)animationCount]); animationWindow=nil; animationDeadline=0; edgeDeadline=0;}}
 __weak UIViewController *vc=(UIViewController*)self;
 dispatch_async(dispatch_get_main_queue(),^{ if(vc) CCInstall(vc); });
}
%end
%hook CALayer
-(void)addAnimation:(CAAnimation*)animation forKey:(NSString*)key {
 UIWindow *w=animationWindow;
 if(!NSThread.isMainThread||!w||CACurrentMediaTime()>animationDeadline||!animation||
    !CCLayerInside((CALayer*)self,w.layer)||animation.duration<=0||animation.speed<=0||animation.repeatCount>0||animation.repeatDuration>0) {
  %orig; return;
 }
 // Scaling its own time keeps the native easing/spring trajectory intact.
 // Do not make very short animations less than about 70ms.
 double factor=pf_animation_factor(animation.duration,animation.speed,animationSpeed);
 if(factor<=1.001) { %orig; return; }
 CAAnimation *copy=[animation copy]; copy.speed=animation.speed*factor;
 if(animationCount++<10) CCLog([NSString stringWithFormat:@"native CA duration=%.3fs factor=%.2fx",animation.duration,factor]);
 %orig(copy,key);
}
%end
%end
%ctor {
 NSDictionary *p=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.ccexit.plist"] ?: @{};
 enabled=p[@"Enabled"]?[p[@"Enabled"] boolValue]:YES;
 tapEnabled=p[@"TapEnabled"]?[p[@"TapEnabled"] boolValue]:YES;
 swipeEnabled=p[@"SwipeEnabled"]?[p[@"SwipeEnabled"] boolValue]:YES;
 diagnostics=p[@"Diagnostics"]?[p[@"Diagnostics"] boolValue]:YES;
 fastDismiss=p[@"NoAnimation"]?[p[@"NoAnimation"] boolValue]:NO;
 if([p[@"AnimationSpeed"] isKindOfClass:NSNumber.class]) {
  double n=[p[@"AnimationSpeed"] doubleValue]; if(isfinite(n)) animationSpeed=fmin(20,fmax(1,n));
 }
 if(!enabled||NSProcessInfo.processInfo.operatingSystemVersion.majorVersion!=16) return;
 if(!NSClassFromString(@"CCUIModularControlCenterOverlayViewController"))
  dlopen("/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/ControlCenterUIKit",RTLD_LAZY|RTLD_LOCAL);
 if(NSClassFromString(@"CCUIModularControlCenterOverlayViewController")) {
  %init(CCExit); CCLog(@"PoC4 loaded, overlay class found");
 } else CCLog(@"PoC4 loaded, overlay class missing");
}
