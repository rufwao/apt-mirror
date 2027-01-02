#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <notify.h>
#import "../DiagnosticState.h"

static NSString *const PSFDomain = @"com.rufwao.photoshufflefix";
static NSString *const PSFGlobalLog = @"/var/mobile/Library/Logs/PhotoShuffleFix.log";
static NSString *const PSFRelativeLog = @"Library/Application Support/PhotoShuffleFix/PhotoShuffleFix.log";

static NSString *PSFYes(BOOL yes) { return yes ? @"yes" : @"no"; }
static NSDictionary *PSFSettings(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)PSFDomain);
    NSDictionary *file = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.photoshufflefix.plist"] ?: @{};
    id active = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Randomize"), (__bridge CFStringRef)PSFDomain)) ?: file[@"Randomize"] ?: @NO;
    id diag = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Diagnostics"), (__bridge CFStringRef)PSFDomain)) ?: file[@"Diagnostics"] ?: @YES;
    id gen=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Generation"),(__bridge CFStringRef)PSFDomain)) ?: file[@"Generation"] ?: @0;
    return @{@"Randomize":@([active boolValue]), @"Diagnostics":@([diag boolValue]), @"Generation":gen};
}

// Only list immediate container directories and test our own exact relative path.
// Do not traverse or read any other application's files.
static NSArray<NSString *> *PSFLogPaths(NSMutableString *report) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableOrderedSet *paths = [NSMutableOrderedSet orderedSetWithObject:PSFGlobalLog];
    NSArray *roots = @[@"/var/mobile/Containers/Data/PluginKitPlugin",
                       @"/var/mobile/Containers/Data/ExtensionKit",
                       @"/var/mobile/Containers/Data/Application",
                       @"/var/mobile/Containers/Shared/AppGroup"];
    for (NSString *root in roots) {
        NSError *error = nil;
        NSArray *dirs = [fm contentsOfDirectoryAtPath:root error:&error];
        NSUInteger matches = 0;
        for (NSString *dir in dirs) {
            NSString *p = [[root stringByAppendingPathComponent:dir] stringByAppendingPathComponent:PSFRelativeLog];
            if ([fm fileExistsAtPath:p]) { [paths addObject:p]; matches++; }
        }
        [report appendFormat:@"Container %@: %@; logs=%lu\n",root.lastPathComponent,
         dirs ? @"readable" : [NSString stringWithFormat:@"unavailable (code=%ld)",(long)error.code],
         (unsigned long)matches];
    }
    [paths addObject:[NSHomeDirectory() stringByAppendingPathComponent:PSFRelativeLog]];
    return paths.array;
}

static void PSFProviderCandidates(NSMutableString *report) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *roots = @[@"/System/Library/PrivateFrameworks/PhotosUIPrivate.framework/PlugIns",
      @"/System/Library/PrivateFrameworks/PhotosUIPrivate.framework/Extensions",
      @"/System/Library/ExtensionKit/Extensions", @"/System/Library/PrivateFrameworks/PosterBoard.framework/PlugIns",
      @"/System/Library/PrivateFrameworks/WallpaperKit.framework/PlugIns", @"/System/Library/PlugIns"];
    [report appendString:@"\nSystem wallpaper extension metadata (no personal paths):\n"];
    NSUInteger count=0;
    for (NSString *root in roots) {
        NSArray *dirs=[fm contentsOfDirectoryAtPath:root error:NULL];
        for (NSString *name in dirs) {
            NSString *lower=name.lowercaseString;
            if (![lower containsString:@"poster"] && ![lower containsString:@"wallpaper"]) continue;
            if (count>=80) break;
            NSString *p=[root stringByAppendingPathComponent:name];
            NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[p stringByAppendingPathComponent:@"Info.plist"]];
            if (!info) continue;
            NSString *exe=[info[@"CFBundleExecutable"] isKindOfClass:NSString.class]?info[@"CFBundleExecutable"]:@"?";
            NSString *bundle=[info[@"CFBundleIdentifier"] isKindOfClass:NSString.class]?info[@"CFBundleIdentifier"]:@"?";
            [report appendFormat:@"  %@: executable=%@ bundle=%@\n",name,exe,bundle]; count++;
        }
    }
    if(!count) [report appendString:@"  No matching bundle metadata was readable.\n"];
}
static NSString *PSFReadLog(NSString *path) {
    @try {
        NSFileHandle *h=[NSFileHandle fileHandleForReadingAtPath:path];
        if (!h) return nil;
        unsigned long long size=[h seekToEndOfFile];
        [h seekToFileOffset:size>65536?size-65536:0];
        NSData *d=[h readDataOfLength:65536];
        [h closeFile];
        return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    } @catch (__unused NSException *e) { return nil; }
}

static NSString *PSFReport(void) {
    NSMutableString *out=[NSMutableString stringWithFormat:@"PhotoShuffleFix 0.1.0 beta2\niOS %@\nReport: %@\n",UIDevice.currentDevice.systemVersion,[NSDate date]];
    NSDictionary *settings=PSFSettings();
    [out appendFormat:@"Settings: Randomize=%@ Diagnostics=%@ Generation=%@\n",PSFYes([settings[@"Randomize"] boolValue]),PSFYes([settings[@"Diagnostics"] boolValue]),settings[@"Generation"]];
    int token=0; uint64_t state=0;
    uint32_t reg=notify_register_check(PSF_DIAG_NAME,&token);
    uint32_t read=reg==NOTIFY_STATUS_OK?notify_get_state(token,&state):reg;
    if(reg==NOTIFY_STATUS_OK) notify_cancel(token);
    if(read==NOTIFY_STATUS_OK && state && psf_diag_seconds(state)) {
        uint32_t f=psf_diag_flags(state);
        [out appendFormat:@"Provider last signal: %@\nLoaded=%@ Hooked=%@ Active=%@ Diagnostics=%@ Event=%@ Eligible=%@ LogWriteOK=%@ LogWriteFailed=%@\n",
         [NSDate dateWithTimeIntervalSince1970:psf_diag_seconds(state)],PSFYes(f&PSF_D_LOADED),PSFYes(f&PSF_D_HOOKED),
         PSFYes(f&PSF_D_ACTIVE),PSFYes(f&PSF_D_ENABLED),PSFYes(f&PSF_D_EVENT),PSFYes(f&PSF_D_ELIGIBLE),
         PSFYes(f&PSF_D_LOG_OK),PSFYes(f&PSF_D_LOG_FAILED)];
    } else {
        [out appendFormat:@"Provider signal: not observed (status=%u). This alone does not prove injection failure.\n",read];
    }
    [out appendString:@"\nLog access:\n"];
    NSArray *paths=PSFLogPaths(out);
    NSMutableArray *found=[NSMutableArray array];
    NSMutableSet *contents=[NSMutableSet set];
    for(NSString *path in paths){
        NSString *log=PSFReadLog(path);
        if(!log.length || [contents containsObject:log]) continue;
        [contents addObject:log]; [found addObject:log];
        // Avoid exposing a container UUID in exported reports.
        [out appendFormat:@"  Read %@ (%lu characters)\n",[path isEqualToString:PSFGlobalLog]?@"global log":@"provider/container log",(unsigned long)log.length];
        if(found.count>=4)break;
    }
    if(!found.count)[out appendString:@"  No readable PhotoShuffleFix.log. Loading and log-path access are unconfirmed.\n"];
    PSFProviderCandidates(out);
    for(NSUInteger i=0;i<found.count;i++) [out appendFormat:@"\n--- Diagnostic log %lu ---\n%@\n",(unsigned long)i+1,found[i]];
    return out;
}

@interface PSFDiagnosticViewController : UIViewController
@property(nonatomic,strong) UITextView *logView;
@property(nonatomic,strong) UIBarButtonItem *shareButton;
@property(nonatomic,copy) NSString *report;
@end
@implementation PSFDiagnosticViewController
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
        NSString *report=PSFReport();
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
    NSURL *file=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"PhotoShuffleFix-diagnostics.txt"]];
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

@interface PSFRootListController : PSListController
@end
@implementation PSFRootListController
- (NSMutableArray *)specifiers {
    if(!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Root" target:self bundle:[NSBundle bundleForClass:self.class]];
    return _specifiers;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key=[specifier propertyForKey:@"key"];
    return PSFSettings()[key] ?: [specifier propertyForKey:@"default"];
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key=[specifier propertyForKey:@"key"];
    if(![@[@"Randomize",@"Diagnostics"] containsObject:key])return;
    NSMutableDictionary *prefs=[PSFSettings() mutableCopy];
    prefs[key]=@([value boolValue]);
    uint64_t generation=(uint64_t)([NSDate date].timeIntervalSince1970*1000.0);
    generation=MAX(generation,[prefs[@"Generation"] unsignedLongLongValue]+1);
    prefs[@"Generation"]=@(generation);
    for(NSString *k in prefs) CFPreferencesSetAppValue((__bridge CFStringRef)k,(__bridge CFPropertyListRef)prefs[k],(__bridge CFStringRef)PSFDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)PSFDomain);
    // Keep this token alive while Settings lives. Notify state is a second channel
    // if the provider cannot read the mobile CFPreferences domain.
    static int prefToken=-1;
    if(prefToken<0){int t=-1;if(notify_register_check(PSF_PREF_NAME,&t)==NOTIFY_STATUS_OK)prefToken=t;}
    if(prefToken>=0){
        uint32_t flags=PSF_P_VALID|([prefs[@"Randomize"] boolValue]?PSF_P_ACTIVE:0)|([prefs[@"Diagnostics"] boolValue]?PSF_P_DIAG:0);
        notify_set_state(prefToken,psf_pref_pack(generation,flags)); notify_post(PSF_PREF_NAME);
    }
    // Discovered only by our exact log path. No changes to Apple's files.
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once,^{q=dispatch_queue_create("com.rufwao.photoshufflefix.settings",DISPATCH_QUEUE_SERIAL);});
    NSDictionary *snapshot=[prefs copy];
    dispatch_async(q,^{
        NSFileManager *fm=NSFileManager.defaultManager;
        for(NSString *path in PSFLogPaths([NSMutableString string])){
            if([path isEqualToString:PSFGlobalLog] || ![fm fileExistsAtPath:path])continue;
            NSString *target=[[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"settings.plist"];
            NSDictionary *existing=[NSDictionary dictionaryWithContentsOfFile:target];
            if([existing[@"Generation"] unsignedLongLongValue] <= [snapshot[@"Generation"] unsignedLongLongValue])
                [snapshot writeToFile:target atomically:YES];
        }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),CFSTR("com.rufwao.photoshufflefix/preferences.changed"),NULL,NULL,YES);
    });
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),CFSTR("com.rufwao.photoshufflefix/preferences.changed"),NULL,NULL,YES);
}
- (void)showDiagnostics {
    PSFDiagnosticViewController *vc=[PSFDiagnosticViewController new];
    [self.navigationController pushViewController:vc animated:YES];
}
@end
