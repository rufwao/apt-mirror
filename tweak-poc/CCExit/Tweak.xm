#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../Logic.h"

static char CCKey;
static BOOL tapEnabled=YES, swipeEnabled=YES, enabled=YES;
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
static BOOL CCVisible(id controller) {
 SEL s=@selector(isVisible); NSMethodSignature *sig=[controller methodSignatureForSelector:s];
 if(!sig||sig.numberOfArguments!=2||!(sig.methodReturnType[0]=='B'||sig.methodReturnType[0]=='c')) return NO;
 return ((BOOL(*)(id,SEL))objc_msgSend)(controller,s);
}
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
 id c=CCController(); if(!CCVisible(c)||!CCCanDismiss(c)) return NO;
 SEL completion=NSSelectorFromString(@"dismissAnimated:completion:");
 NSMethodSignature *s=[c methodSignatureForSelector:completion];
 if(s&&s.numberOfArguments==4&&s.methodReturnType[0]=='v'&&
 ([s getArgumentTypeAtIndex:2][0]=='B'||[s getArgumentTypeAtIndex:2][0]=='c')&&[s getArgumentTypeAtIndex:3][0]=='@') {
  ((void(*)(id,SEL,BOOL,id))objc_msgSend)(c,completion,YES,nil); return YES;
 }
 SEL simple=NSSelectorFromString(@"dismissAnimated:");
 s=[c methodSignatureForSelector:simple];
 if(s&&s.numberOfArguments==3&&s.methodReturnType[0]=='v'&&
 ([s getArgumentTypeAtIndex:2][0]=='B'||[s getArgumentTypeAtIndex:2][0]=='c')) {
  ((void(*)(id,SEL,BOOL))objc_msgSend)(c,simple,YES); return YES;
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
static BOOL CCBackground(UIView *v,UIView *root) {
 if(!v||CCInteractive(v,root)) return NO;
 if(v==root) return YES;
 NSString *name=NSStringFromClass(v.class);
 return ([name hasPrefix:@"CCUI"]&&([name containsString:@"Background"]||[name containsString:@"Backdrop"]));
}
@interface CCExitTarget:NSObject<UIGestureRecognizerDelegate>
@property(nonatomic,weak) UIView *root;
@property(nonatomic,assign) CGPoint start;
@property(nonatomic,assign) BOOL busy;
@property(nonatomic,strong) UITapGestureRecognizer *tap;
@property(nonatomic,strong) UIPanGestureRecognizer *pan;
@end
@implementation CCExitTarget
-(BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldReceiveTouch:(UITouch*)t {
 UIView *root=self.root; if(!root||!root.window||self.busy||!CCVisible(CCController())) return NO;
 if(g==self.tap) return tapEnabled&&CCBackground(t.view,root);
 self.start=[t locationInView:root];
 return swipeEnabled&&!CCInteractive(t.view,root)&&self.start.y>=CGRectGetMaxY(root.bounds)-40;
}
-(BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer*)g {
 if(g!=self.pan) return YES;
 CGPoint v=[self.pan velocityInView:self.root]; return v.y<0&&-v.y>1.6*fabs(v.x);
}
-(BOOL)gestureRecognizer:(UIGestureRecognizer*)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other { return YES; }
-(void)close {
 if(self.busy||!self.root.window) return;
 self.busy=YES;
 if(!CCDismiss()) { self.busy=NO; return; }
 __weak CCExitTarget *weakSelf=self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.65*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ weakSelf.busy=NO; });
}
-(void)tapped:(UITapGestureRecognizer*)g { if(g.state==UIGestureRecognizerStateRecognized) [self close]; }
-(void)panned:(UIPanGestureRecognizer*)g {
 if(g.state!=UIGestureRecognizerStateEnded) return;
 CGPoint d=[g translationInView:self.root];
 if(pf_bottom_pan(self.start.y-CGRectGetMinY(self.root.bounds),self.root.bounds.size.height,d.x,d.y)) [self close];
}
@end
static void CCInstall(UIViewController *vc) {
 UIView *root=vc.view; if(!root||objc_getAssociatedObject(root,&CCKey)) return;
 if(!CCCanDismiss(CCController())) return;
 CCExitTarget *t=[CCExitTarget new]; t.root=root;
 if(tapEnabled) {
  t.tap=[[UITapGestureRecognizer alloc] initWithTarget:t action:@selector(tapped:)];
  t.tap.delegate=t; t.tap.cancelsTouchesInView=NO; [root addGestureRecognizer:t.tap];
 }
 if(swipeEnabled) {
  t.pan=[[UIPanGestureRecognizer alloc] initWithTarget:t action:@selector(panned:)];
  t.pan.delegate=t; t.pan.maximumNumberOfTouches=1; t.pan.cancelsTouchesInView=NO;
  t.pan.delaysTouchesBegan=NO; [root addGestureRecognizer:t.pan];
 }
 objc_setAssociatedObject(root,&CCKey,t,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
%group CCExit
%hook CCUIModularControlCenterOverlayViewController
-(void)viewDidAppear:(BOOL)animated {
 %orig; CCInstall((UIViewController*)self);
}
%end
%end
%ctor {
 NSDictionary *p=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.ccexit.plist"] ?: @{};
 enabled=p[@"Enabled"]?[p[@"Enabled"] boolValue]:YES;
 tapEnabled=p[@"TapEnabled"]?[p[@"TapEnabled"] boolValue]:YES;
 swipeEnabled=p[@"SwipeEnabled"]?[p[@"SwipeEnabled"] boolValue]:YES;
 if(!enabled||NSProcessInfo.processInfo.operatingSystemVersion.majorVersion!=16) return;
 if(!NSClassFromString(@"CCUIModularControlCenterOverlayViewController"))
  dlopen("/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/ControlCenterUIKit",RTLD_LAZY|RTLD_LOCAL);
 if(NSClassFromString(@"CCUIModularControlCenterOverlayViewController")) {
  %init(CCExit);
 }
}
