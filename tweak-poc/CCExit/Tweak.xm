#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <cstring>
#import "../Logic.h"

static char CCKey;
static BOOL tapEnabled=YES, swipeEnabled=YES, enabled=YES, diagnostics=YES;
static void CCLog(NSString *msg) {
 if(!diagnostics||!msg) return;
 // Local-only bounded diagnostic log: class names, recognizer decisions, no content or touch coordinates.
 NSString *dir=@"/var/mobile/Library/Logs", *path=[dir stringByAppendingPathComponent:@"CCExit.log"];
 NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
 if([attrs fileSize]>65536) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
 [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
 NSData *data=[[NSString stringWithFormat:@"%@ %@\n",[NSDate date],msg] dataUsingEncoding:NSUTF8StringEncoding];
 if(![[NSFileManager defaultManager] fileExistsAtPath:path]) [data writeToFile:path atomically:YES];
 else {
  @try { NSFileHandle *f=[NSFileHandle fileHandleForWritingAtPath:path]; [f seekToEndOfFile]; [f writeData:data]; [f closeFile]; } @catch(NSException *e) { (void)e; }
 }
 NSLog(@"[CCExit] %@",msg);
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
static BOOL CCVisible(id controller) {BOOL known=NO; BOOL visible=CCBool(controller,@"isVisible",&known); return !known||visible;}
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
  CCLog(@"calling dismissAnimated:completion:"); ((void(*)(id,SEL,BOOL,id))objc_msgSend)(c,completion,YES,nil); return YES;
 }
 SEL simple=NSSelectorFromString(@"dismissAnimated:");
 s=[c methodSignatureForSelector:simple];
 if(s&&s.numberOfArguments==3&&s.methodReturnType[0]=='v'&&
 ([s getArgumentTypeAtIndex:2][0]=='B'||[s getArgumentTypeAtIndex:2][0]=='c')) {
  CCLog(@"calling dismissAnimated:"); ((void(*)(id,SEL,BOOL))objc_msgSend)(c,simple,YES); return YES;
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
static UIView *CCExpanded(UIView *v, NSUInteger depth, NSUInteger *budget) {
 if(!v||depth>16||!*budget||v.hidden||v.alpha<.01) return nil;
 --*budget;
 NSString *name=NSStringFromClass(v.class);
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
 NSUInteger budget=1200; UIView *expanded=CCExpanded(host,0,&budget);
 if(!expanded) {CCLog(@"gesture ignored: no expanded module detected"); return NO;}
 CGPoint point=[t locationInView:expanded];
 BOOL outside=!CGRectContainsPoint(expanded.bounds,point);
 BOOL interactive=CCInteractive(t.view,host);
 NSString *kind=g==self.tap?@"tap":@"pan";
 if(g==self.tap) self.tapEligible=pf_cc_background_gesture(tapEnabled,YES,outside,interactive);
 else {
  self.start=[t locationInView:host];
  self.panEligible=pf_cc_background_gesture(swipeEnabled,YES,outside,interactive)&&self.start.y>=CGRectGetMaxY(host.bounds)-40;
 }
 BOOL accept=g==self.tap?self.tapEligible:self.panEligible;
 CCLog([NSString stringWithFormat:@"%@ %@ expanded=%@ hit=%@ outside=%d interactive=%d",kind,accept?@"accepted":@"rejected",NSStringFromClass(expanded.class),NSStringFromClass(t.view.class),outside,interactive]);
 return accept;
}
-(BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer*)g {
 if(g!=self.pan) return YES;
 CGPoint v=[self.pan velocityInView:self.host]; BOOL accept=self.panEligible&&v.y<0&&-v.y>1.6*fabs(v.x); CCLog(accept?@"pan began":@"pan velocity rejected"); return accept;
}
-(BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other { return YES; }
-(void)close {
 if(self.busy||!self.root.window||self.root.window!=self.host) return;
 self.busy=YES;
 if(!CCDismiss()) { self.busy=NO; return; }
 __weak CCExitTarget *weakSelf=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.65*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ weakSelf.busy=NO; });
}
-(void)tapped:(UITapGestureRecognizer*)g { if(self.tapEligible&&g.state==UIGestureRecognizerStateRecognized) {CCLog(@"tap recognized"); [self close];} }
-(void)panned:(UIPanGestureRecognizer*)g {
 if(g.state!=UIGestureRecognizerStateEnded) return;
 CGPoint d=[g translationInView:self.host];
 BOOL accept=self.panEligible&&pf_bottom_pan(self.start.y-CGRectGetMinY(self.host.bounds),self.host.bounds.size.height,d.x,d.y);
 CCLog(accept?@"pan completed":@"pan distance rejected"); if(accept) [self close];
}
@end
static void CCInstall(UIViewController *vc) {
 UIView *root=vc.viewIfLoaded; UIWindow *window=root.window;
 if(!root||!window||window.hidden) return;
 CCExitTarget *t=objc_getAssociatedObject(window,&CCKey);
 if(t) {t.root=root; return;}
 // Install on the CC window, so touches in the expanded overlay reach the recognizers.
 t=[CCExitTarget new]; t.root=root; t.host=window;
 if(tapEnabled) {
  t.tap=[[UITapGestureRecognizer alloc] initWithTarget:t action:@selector(tapped:)];
  t.tap.delegate=t; t.tap.cancelsTouchesInView=NO; [window addGestureRecognizer:t.tap];
 }
 if(swipeEnabled) {
  t.pan=[[UIPanGestureRecognizer alloc] initWithTarget:t action:@selector(panned:)];
  t.pan.delegate=t; t.pan.maximumNumberOfTouches=1; t.pan.cancelsTouchesInView=NO;
  t.pan.delaysTouchesBegan=NO; [window addGestureRecognizer:t.pan];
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
 %orig; CCLog([NSString stringWithFormat:@"presentation state=%ld",(long)state]);
 __weak UIViewController *vc=(UIViewController*)self;
 dispatch_async(dispatch_get_main_queue(),^{ if(vc) CCInstall(vc); });
}
%end
%end
%ctor {
 NSDictionary *p=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.ccexit.plist"] ?: @{};
 enabled=p[@"Enabled"]?[p[@"Enabled"] boolValue]:YES;
 tapEnabled=p[@"TapEnabled"]?[p[@"TapEnabled"] boolValue]:YES;
 swipeEnabled=p[@"SwipeEnabled"]?[p[@"SwipeEnabled"] boolValue]:YES;
 diagnostics=p[@"Diagnostics"]?[p[@"Diagnostics"] boolValue]:YES;
 if(!enabled||NSProcessInfo.processInfo.operatingSystemVersion.majorVersion!=16) return;
 if(!NSClassFromString(@"CCUIModularControlCenterOverlayViewController"))
  dlopen("/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/ControlCenterUIKit",RTLD_LAZY|RTLD_LOCAL);
 if(NSClassFromString(@"CCUIModularControlCenterOverlayViewController")) {
  %init(CCExit); CCLog(@"PoC2 loaded, overlay class found");
 } else CCLog(@"PoC2 loaded, overlay class missing");
}
