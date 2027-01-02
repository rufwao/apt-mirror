#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import "../../Logic.h"

static NSString *const CCDomain=@"com.rufwao.ccexit";
static NSDictionary *CCSettings(void) {
 CFPreferencesAppSynchronize((__bridge CFStringRef)CCDomain);
 NSDictionary *file=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.ccexit.plist"] ?: @{};
 NSMutableDictionary *settings=[NSMutableDictionary dictionary];
 for(NSString *key in @[@"Enabled",@"TapEnabled",@"SwipeEnabled",@"Diagnostics",@"NoAnimation",@"FadeMilliseconds",@"DismissDuration"]) {
  id v=CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,(__bridge CFStringRef)CCDomain)) ?: file[key];
  if([v isKindOfClass:NSNumber.class]) settings[key]=v;
 }
 for(NSString *key in @[@"Enabled",@"TapEnabled",@"SwipeEnabled",@"Diagnostics"]) if(!settings[key]) settings[key]=@YES;
 if(!settings[@"NoAnimation"]) settings[@"NoAnimation"]=@NO;
 if(!settings[@"FadeMilliseconds"]) settings[@"FadeMilliseconds"]=settings[@"DismissDuration"] ? @(pf_cc_fade_seconds([settings[@"DismissDuration"] doubleValue]*1000)*1000) : @160;
 return settings;
}
static NSString *CCExitReport(void) {
 NSMutableString *out=[NSMutableString stringWithFormat:@"CCExit 0.1.3\niOS %@\nReport: %@\n",UIDevice.currentDevice.systemVersion,[NSDate date]];
 NSDictionary *settings=CCSettings();
 [out appendFormat:@"Settings: Enabled=%@ Tap=%@ Swipe=%@ FadeMilliseconds=%@ NoAnimation=%@ Diagnostics=%@\n",settings[@"Enabled"],settings[@"TapEnabled"],settings[@"SwipeEnabled"],settings[@"FadeMilliseconds"],settings[@"NoAnimation"],settings[@"Diagnostics"]];
 NSString *path=@"/var/mobile/Library/Logs/CCExit.log";
 @try {
  NSFileHandle *h=[NSFileHandle fileHandleForReadingAtPath:path];
  if(h) {
   unsigned long long size=[h seekToEndOfFile];[h seekToFileOffset:size>65536?size-65536:0];
   NSData *data=[h readDataOfLength:65536]; [h closeFile];
   NSString *log=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
   if(log.length) [out appendFormat:@"\n--- Local CCExit log ---\n%@",log];
   else [out appendString:@"\nLog empty or unreadable.\n"];
  } else [out appendString:@"\nNo readable CCExit log. Check Diagnostics is enabled and reproduce.\n"];
 } @catch(__unused NSException *e){[out appendString:@"\nCould not read CCExit log.\n"];}
 return out;
}
@interface CCExitDiagnosticViewController : UIViewController
@property(nonatomic,strong) UITextView *logView;
@property(nonatomic,strong) UIBarButtonItem *shareButton;
@property(nonatomic,copy) NSString *report;
@end
@implementation CCExitDiagnosticViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"診断ログ";
    self.view.backgroundColor=UIColor.systemBackgroundColor;
    self.logView=[UITextView new];
    self.logView.translatesAutoresizingMaskIntoConstraints=NO;
    self.logView.editable=NO;
    self.logView.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.logView.textColor=UIColor.labelColor;
    self.logView.backgroundColor=UIColor.systemBackgroundColor;
    [self.view addSubview:self.logView];
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[self.logView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8],
       [self.logView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8],
       [self.logView.topAnchor constraintEqualToAnchor:safe.topAnchor],
       [self.logView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]]];
    self.shareButton=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(shareReport)];
    UIBarButtonItem *refresh=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshReport)];
    self.navigationItem.rightBarButtonItems=@[self.shareButton,refresh];
    [self refreshReport];
}
- (void)refreshReport {
    self.logView.text=@"診断情報を取得中…";
    self.shareButton.enabled=NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        NSString *report=CCExitReport();
        dispatch_async(dispatch_get_main_queue(), ^{
           self.report=report;
           self.logView.text=report;
           self.shareButton.enabled=YES;
        });
    });
}
- (void)shareReport {
    if(!self.report.length)return;
    NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSURL *file=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"CCExit-diagnostics.txt"]];
    NSFileManager *fm=NSFileManager.defaultManager;
    BOOL ready=[fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL] &&
       [self.report writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[ready?(id)file:self.report] applicationActivities:nil];
    if(sheet.popoverPresentationController)sheet.popoverPresentationController.barButtonItem=self.shareButton;
    sheet.completionWithItemsHandler=^(UIActivityType type,BOOL completed,NSArray *returned,NSError *err){
        (void)type;(void)completed;(void)returned;(void)err; [fm removeItemAtPath:dir error:NULL];
    };
    [self presentViewController:sheet animated:YES completion:nil];
}
@end


@interface CCExitRootListController : PSListController
@end
@implementation CCExitRootListController
- (NSMutableArray *)specifiers {
 if(!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Root" target:self bundle:[NSBundle bundleForClass:self.class]];
 return _specifiers;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
 NSString *key=[specifier propertyForKey:@"key"];
 return key ? (CCSettings()[key] ?: [specifier propertyForKey:@"default"]) : nil;
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
 NSString *key=[specifier propertyForKey:@"key"];
 if(![value isKindOfClass:NSNumber.class]||![@[@"Enabled",@"TapEnabled",@"SwipeEnabled",@"Diagnostics",@"NoAnimation",@"FadeMilliseconds"] containsObject:key]) return;
 id normalized=[key isEqualToString:@"FadeMilliseconds"]?@(pf_cc_fade_seconds([value doubleValue])*1000):@([value boolValue]);
 CFPreferencesSetAppValue((__bridge CFStringRef)key,(__bridge CFPropertyListRef)normalized,(__bridge CFStringRef)CCDomain);
 CFPreferencesAppSynchronize((__bridge CFStringRef)CCDomain);
 CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),CFSTR("com.rufwao.ccexit/preferences.changed"),NULL,NULL,YES);
}
- (void)showDiagnostics {
 [self.navigationController pushViewController:[CCExitDiagnosticViewController new] animated:YES];
}
@end
