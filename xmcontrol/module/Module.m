#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "../native/XMShared.h"
#import "../native/XMLinkIPC.h"
#import "../core/xm_core.h"

// Use the actual Theos ControlCenterUIKit protocol declarations.
#import <ControlCenterUIKit/CCUIContentModule-Protocol.h>
static UIColor *colorFor(NSInteger m){
  if(m==XM_NC)return UIColor.systemBlueColor;
  if(m==XM_WIND)return UIColor.systemPurpleColor;
  if(m==XM_TRANSPARENCY)return UIColor.whiteColor;
  return UIColor.darkGrayColor;
}
static NSString *glyphFor(NSInteger m){
    switch(m){case XM_NC:return @"waveform.path";case XM_WIND:return @"wind";case XM_TRANSPARENCY:return @"ear";case XM_OFF:return @"speaker.slash";case XM_CONNECTING:return @"ellipsis";case XM_DISCONNECTED:return @"headphones";default:return @"questionmark";}
}
static NSString *batteryText(NSDictionary *s,NSString *k){
    id v=s[k];if(![v isKindOfClass:NSNumber.class])return @"--";
    NSDate *date=s[[k stringByAppendingString:@"Time"]];BOOL old=!XMLinkStateReady(s)||![date isKindOfClass:NSDate.class]||-[date timeIntervalSinceNow]>1800;
    return [NSString stringWithFormat:@"%@%%%@",v,old?@"*":@""];
}
@interface XMContentController : UIViewController <CCUIContentModuleContentViewController>
@property(nonatomic,strong) UIButton *collapsed;
@property(nonatomic,strong) UIStackView *panel;
@property(nonatomic,strong) UILabel *battery;
@property(nonatomic,strong) UILabel *note;
@property(nonatomic,strong) UIButton *refresh;
@property(nonatomic,strong) NSArray<UIButton *> *choices;
@property(nonatomic,strong) UISwitch *wind;
@property(nonatomic) BOOL expanded;
@property(nonatomic) int stateToken;
@property(nonatomic,copy) NSString *pendingID;
@end
@implementation XMContentController
-(CGFloat)preferredExpandedContentWidth{return MIN(UIScreen.mainScreen.bounds.size.width-40,350);}
-(CGFloat)preferredExpandedContentHeight{return [XMSettings()[@"ShowRefresh"] boolValue]?230:192;}
-(BOOL)providesOwnPlatter{return NO;}
-(void)viewDidLoad{
  [super viewDidLoad];self.view.clipsToBounds=YES;
  self.collapsed=[UIButton buttonWithType:UIButtonTypeSystem];self.collapsed.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;self.collapsed.frame=self.view.bounds;self.collapsed.accessibilityLabel=@"XMControl";[self.collapsed addTarget:self action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];[self.view addSubview:self.collapsed];
  self.panel=[[UIStackView alloc]init];self.panel.axis=UILayoutConstraintAxisVertical;self.panel.spacing=8;self.panel.alignment=UIStackViewAlignmentFill;self.panel.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:self.panel];
  [NSLayoutConstraint activateConstraints:@[[self.panel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:14],[self.panel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-14],[self.panel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]]];
  UILabel *title=[UILabel new];title.text=@"WF-1000XM4";title.font=[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];title.textAlignment=NSTextAlignmentCenter;title.textColor=UIColor.labelColor;[self.panel addArrangedSubview:title];
  self.battery=[UILabel new];self.battery.font=[UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];self.battery.textAlignment=NSTextAlignmentCenter;self.battery.textColor=UIColor.secondaryLabelColor;[self.panel addArrangedSubview:self.battery];
  UIStackView *options=[UIStackView new];options.axis=UILayoutConstraintAxisHorizontal;options.distribution=UIStackViewDistributionFillEqually;options.spacing=6;[self.panel addArrangedSubview:options];
  NSMutableArray *arr=[NSMutableArray array];NSArray *labels=@[@"外音取り込み",@"オフ",@"NC"];NSArray *modes=@[@(XM_TRANSPARENCY),@(XM_OFF),@(XM_NC)];
  for(NSUInteger i=0;i<labels.count;i++){
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];b.tag=[modes[i] integerValue];
    UIButtonConfiguration *c=UIButtonConfiguration.plainButtonConfiguration;c.title=labels[i];c.image=[UIImage systemImageNamed:glyphFor(b.tag)];c.imagePlacement=NSDirectionalRectEdgeTop;c.imagePadding=4;c.titleLineBreakMode=NSLineBreakByTruncatingTail;c.cornerStyle=UIButtonConfigurationCornerStyleMedium;
    b.configuration=c;[b.heightAnchor constraintEqualToConstant:62].active=YES;[b addTarget:self action:@selector(select:) forControlEvents:UIControlEventTouchUpInside];[arr addObject:b];[options addArrangedSubview:b];
  }self.choices=arr;
  UIView *line=[UIView new];line.backgroundColor=UIColor.separatorColor;[line.heightAnchor constraintEqualToConstant:1.0/UIScreen.mainScreen.scale].active=YES;[self.panel addArrangedSubview:line];
  UIStackView *windRow=[UIStackView new];windRow.axis=UILayoutConstraintAxisHorizontal;windRow.alignment=UIStackViewAlignmentCenter;UILabel *wl=[UILabel new];wl.text=@"自動風ノイズ低減";wl.font=[UIFont systemFontOfSize:14];[windRow addArrangedSubview:wl];
  self.wind=[UISwitch new];self.wind.onTintColor=UIColor.systemPurpleColor;[self.wind addTarget:self action:@selector(windChanged) forControlEvents:UIControlEventValueChanged];[windRow addArrangedSubview:self.wind];[self.panel addArrangedSubview:windRow];
  self.refresh=[UIButton buttonWithType:UIButtonTypeSystem];[self.refresh setTitle:@"↻  バッテリーを更新" forState:UIControlStateNormal];self.refresh.titleLabel.font=[UIFont systemFontOfSize:14];[self.refresh addTarget:self action:@selector(refreshNow) forControlEvents:UIControlEventTouchUpInside];[self.panel addArrangedSubview:self.refresh];
  self.note=[UILabel new];self.note.font=[UIFont systemFontOfSize:10];self.note.textAlignment=NSTextAlignmentCenter;self.note.textColor=UIColor.secondaryLabelColor;self.note.text=@"状態確認中";[self.panel addArrangedSubview:self.note];
  __weak XMContentController *weakSelf=self;int tok=0;if(notify_register_dispatch(XMLINK_STATE_CHANGED,&tok,dispatch_get_main_queue(),^(__unused int t){[weakSelf redraw];})==NOTIFY_STATUS_OK)self.stateToken=tok;[self redraw];
}
-(void)dealloc{if(self.stateToken)notify_cancel(self.stateToken);}
-(void)viewWillAppear:(BOOL)a{[super viewWillAppear:a];[self redraw];}
-(void)willTransitionToExpandedContentMode:(BOOL)x{self.expanded=x;[self redraw];}
-(void)viewDidLayoutSubviews{[super viewDidLayoutSubviews];self.collapsed.frame=self.view.bounds;}
-(void)redraw{
    if(!self.isViewLoaded)return;
    NSDictionary *s=XMLinkIPCRead(XMLinkStatePath)?:@{};NSDictionary *settings=XMSettings();
    if([s[@"ackID"] isEqual:self.pendingID]&&![s[@"busy"] boolValue])self.pendingID=nil;
    BOOL ready=XMLinkStateReady(s)&&![s[@"busy"] boolValue]&&[s[@"modeConfirmed"] boolValue]&&[settings[@"Enabled"] boolValue]&&[settings[@"CCEnabled"] boolValue]&&!self.pendingID;
    NSInteger m=XMLinkStateReady(s)&&[s[@"modeConfirmed"] boolValue]?[s[@"mode"] integerValue]:XM_DISCONNECTED;
    self.collapsed.hidden=self.expanded;self.panel.hidden=!self.expanded;
    self.view.backgroundColor=UIColor.clearColor;
    self.collapsed.backgroundColor=UIColor.clearColor;self.collapsed.layer.cornerRadius=0;
    // Native CCSupport platter owns the visible circle. Only color the glyph.
    UIColor *glyphColor=m==XM_NC?UIColor.systemBlueColor:m==XM_WIND?UIColor.systemPurpleColor:m==XM_DISCONNECTED?UIColor.lightGrayColor:UIColor.whiteColor;
    self.collapsed.tintColor=[glyphColor colorWithAlphaComponent:([s[@"modeConfirmed"] boolValue]||m==XM_DISCONNECTED||m==XM_CONNECTING)?1.0:0.85];
    UIImage *im=[UIImage systemImageNamed:glyphFor(m) withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightSemibold]];[self.collapsed setImage:im forState:UIControlStateNormal];
    self.collapsed.enabled=ready;
    self.battery.hidden=![settings[@"ShowBattery"] boolValue];self.battery.text=[NSString stringWithFormat:@"L %@   R %@   Case %@",batteryText(s,@"left"),batteryText(s,@"right"),batteryText(s,@"case")];
    self.refresh.hidden=![settings[@"ShowRefresh"] boolValue];self.refresh.enabled=ready;
    for(UIButton *b in self.choices){BOOL picked=(b.tag==m)||(b.tag==XM_NC&&m==XM_WIND);b.backgroundColor=picked?colorFor(m):UIColor.tertiarySystemFillColor;b.layer.cornerRadius=12;b.tintColor=picked&&m==XM_TRANSPARENCY?UIColor.blackColor:UIColor.labelColor;b.enabled=ready;}
    self.wind.enabled=NO;self.wind.on=m==XM_WIND; // Wind writes need runtime capability/layout confirmation.
    self.note.text=self.pendingID?@"応答待ち":ready?@"Link接続中・確認済み":@"XMControl Linkで接続してください";
}
-(void)send:(NSString *)op{
    if(self.pendingID)return;
    NSDictionary *s=XMLinkIPCRead(XMLinkStatePath);
    self.pendingID=XMLinkSendCommand(op,s);
    if(self.pendingID){NSString *rid=self.pendingID;__weak XMContentController *weakSelf=self;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,6*NSEC_PER_SEC),dispatch_get_main_queue(),^{XMContentController *v=weakSelf;if([v.pendingID isEqual:rid]){v.pendingID=nil;[v redraw];v.note.text=@"Linkから応答なし";}});}
    [self redraw];
}
-(void)tap{NSDictionary *s=XMLinkIPCRead(XMLinkStatePath);[self send:[s[@"mode"] integerValue]==XM_NC?@"transparency":@"nc"];}
-(void)select:(UIButton *)b{[self send:b.tag==XM_NC?@"nc":b.tag==XM_OFF?@"off":@"transparency"];}
-(void)windChanged{[self redraw];}
-(void)refreshNow{[self send:@"refresh"];}
@end
@interface XMControlModule : NSObject <CCUIContentModule>
@property(nonatomic,strong) XMContentController *controller;
@end
@implementation XMControlModule
-(instancetype)init{if((self=[super init]))_controller=[XMContentController new];return self;}
-(UIViewController<CCUIContentModuleContentViewController> *)contentViewController{return self.controller;}
-(UIViewController *)backgroundViewController{return nil;}
@end

/* CCSupport provider, same single module identifier as beta1.
   This bypasses the undocumented direct-bundle metadata discovery path.
   Provider registration is used by CCNoiseControl and documented in CCSupport. */
@interface XMControlProvider : NSObject
@property(nonatomic,strong) XMControlModule *module;
-(UIImage *)renderedIcon:(UIImage *)symbol;
@end
@implementation XMControlProvider
-(NSUInteger)numberOfProvidedModules{return 1;}
-(NSString *)identifierForModuleAtIndex:(NSUInteger)i{return i==0?@"com.rufwao.xmcontrol.module":nil;}
-(id)moduleInstanceForModuleIdentifier:(NSString *)ident{
    if(![ident isEqualToString:@"com.rufwao.xmcontrol.module"])return nil;
    if(!_module)_module=[XMControlModule new];
    return _module;
}
-(NSString *)displayNameForModuleIdentifier:(NSString *)ident{return [ident isEqualToString:@"com.rufwao.xmcontrol.module"]?@"XMControl":nil;}
-(UIImage *)settingsIconForModuleIdentifier:(NSString *)ident{
    if(![ident isEqualToString:@"com.rufwao.xmcontrol.module"])return nil;
    UIImage *symbol=[UIImage systemImageNamed:@"headphones" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightSemibold]];
    return [self renderedIcon:symbol];
}
-(UIImage *)renderedIcon:(UIImage *)symbol{
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(30,30)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx){
        [UIColor.clearColor setFill];UIRectFill(CGRectMake(0,0,30,30));
        UIImage *glyph=[symbol imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [glyph drawInRect:CGRectMake(4,4,22,22)];
    }];
}
-(NSSet *)supportedDeviceFamiliesForModuleWithIdentifier:(NSString *)ident{return [NSSet setWithObjects:@1,@2,nil];}
@end
