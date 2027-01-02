#import "XMShared.h"
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <sys/stat.h>
static NSString *const XM_DOMAIN=@"com.rufwao.xmcontrol";
static NSString *const XM_FILE=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.snapshot.plist";
static NSString *const XM_LOG=@"/var/mobile/Library/Logs/XMControl.log";
static dispatch_queue_t XMLogQueue(void){static dispatch_queue_t q;static dispatch_once_t once;dispatch_once(&once,^{q=dispatch_queue_create("com.rufwao.xmcontrol.log",DISPATCH_QUEUE_SERIAL);});return q;}
static NSDictionary *XMDefaults(void){return @{@"Enabled":@YES,@"CCEnabled":@YES,@"WidgetEnabled":@YES,@"ShowBattery":@YES,@"ShowRefresh":@NO,@"IntervalMinutes":@10,@"Diagnostics":@YES,@"EnableProbe":@NO};}
NSDictionary *XMSettings(void){
    CFPreferencesAppSynchronize((__bridge CFStringRef)XM_DOMAIN);
    NSMutableDictionary *d=[XMDefaults() mutableCopy];
    for(NSString *key in d.allKeys){
        id v=CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,(__bridge CFStringRef)XM_DOMAIN));
        if([v isKindOfClass:NSNumber.class]) d[key]=v;
    }
    if(![@[@0,@1,@3,@5,@10,@15,@30] containsObject:d[@"IntervalMinutes"]])d[@"IntervalMinutes"]=@10;
    return d;
}
void XMSetSetting(NSString *key,id value){
    if(!XMDefaults()[key]||![value isKindOfClass:NSNumber.class])return;
    if([key isEqualToString:@"IntervalMinutes"]&&![@[@0,@1,@3,@5,@10,@15,@30] containsObject:value])return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,(__bridge CFPropertyListRef)value,(__bridge CFStringRef)XM_DOMAIN);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XM_DOMAIN);
    notify_post(XM_PREF_CHANGED);
}
NSDictionary *XMReadSnapshot(void){
    NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:XM_FILE];
    return [d isKindOfClass:NSDictionary.class]&&[d[@"schema"] isEqual:@1]?d:nil;
}
BOOL XMWriteSnapshot(NSDictionary *s){
    if(![s[@"schema"] isEqual:@1]) return NO;
    BOOL ok=[s writeToFile:XM_FILE atomically:YES];
    if(ok){chmod(XM_FILE.fileSystemRepresentation,0600);notify_post(XM_SNAPSHOT_CHANGED);}
    return ok;
}
void XMRecord(NSString *component,NSString *event,NSInteger code){
    // All callsites supply constant technical event codes only. No arbitrary object descriptions, names, addresses or raw bytes.
    if(![XMSettings()[@"Diagnostics"] boolValue])return;
    if(component.length>32||event.length>90||!component.length||!event.length)return;
    if([event rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:"] invertedSet]].location!=NSNotFound)return;
    NSString *line=[NSString stringWithFormat:@"%@ %@ %@=%ld\n",[NSDate date],component,event,(long)code];
    dispatch_async(XMLogQueue(),^{
        NSFileManager *fm=NSFileManager.defaultManager;
        [fm createDirectoryAtPath:XM_LOG.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        NSData *old=[NSData dataWithContentsOfFile:XM_LOG];
        if(old.length>48000)old=[old subdataWithRange:NSMakeRange(old.length-32000,32000)];
        NSMutableData *d=old?[old mutableCopy]:[NSMutableData data];[d appendData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        if([d writeToFile:XM_LOG atomically:YES])chmod(XM_LOG.fileSystemRepresentation,0600);
    });
}
void XMSignal(const char *name,uint32_t flags){
    // Keep published tokens alive for process lifetime; no cross-process private data.
    static NSMutableDictionary<NSString *,NSNumber *> *tokens;static dispatch_once_t once;
    dispatch_once(&once,^{tokens=[NSMutableDictionary dictionary];});
    @synchronized(tokens){NSString *key=[NSString stringWithUTF8String:name];int t=[tokens[key] intValue];if(!tokens[key]){
        if(notify_register_check(name,&t)!=NOTIFY_STATUS_OK)return;tokens[key]=@(t);
    }uint64_t s=((uint64_t)[NSDate date].timeIntervalSince1970<<32)|flags;notify_set_state(t,s);notify_post(name);}
}
static NSString *XMReadSignal(const char *name){
    int token=0;uint64_t state=0;uint32_t st=notify_register_check(name,&token);
    if(st==NOTIFY_STATUS_OK){st=notify_get_state(token,&state);notify_cancel(token);}
    return state&&st==NOTIFY_STATUS_OK?[NSString stringWithFormat:@"time=%@ flags=0x%08x",[NSDate dateWithTimeIntervalSince1970:state>>32],(unsigned)(state&0xffffffffu)]:[NSString stringWithFormat:@"not observed (status %u)",st];
}
NSString *XMReport(void){
    NSMutableString *r=[NSMutableString stringWithFormat:@"XMControl %@\nReport: %@\n",XM_VERSION,[NSDate date]];
    [r appendFormat:@"Settings: %@\n",XMSettings()];
    [r appendString:@"Registration files:\n"];
    for(NSString *path in @[@"/var/jb/Library/PreferenceLoader/Preferences/XMControl.plist",@"/var/jb/Library/PreferenceBundles/XMControlPrefs.bundle/Info.plist",@"/var/jb/Library/ControlCenter/CCSupport_Providers/XMControlModule.bundle/Info.plist"]){
        NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:path];
        [r appendFormat:@"%@: %@; principal=%@; controller=%@\n",path.lastPathComponent,info?@"readable":@"unavailable",info[@"NSPrincipalClass"]?:@"--",info[@"entry"][@"isController"]?:@"--"];
    }
    [r appendFormat:@"SpringBoard probe: %@\nWidget probe: %@\n",XMReadSignal(XM_SB_DIAG),XMReadSignal(XM_WIDGET_DIAG)];
    NSFileManager *fm=NSFileManager.defaultManager;
    [r appendString:@"System Batteries extensions:\n"];
    for(NSString *root in @[@"/Applications/Batteries.app/PlugIns",@"/System/Library/PrivateFrameworks/BatteryCenter.framework/PlugIns"]){
        for(NSString *entry in [fm contentsOfDirectoryAtPath:root error:nil]){
            if(![entry hasSuffix:@".appex"]||![entry.lowercaseString containsString:@"batter"])continue;
            NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:[[root stringByAppendingPathComponent:entry] stringByAppendingPathComponent:@"Info.plist"]];
            [r appendFormat:@"%@ executable=%@ bundle=%@\n",entry,d[@"CFBundleExecutable"]?:@"?",d[@"CFBundleIdentifier"]?:@"?"];
        }
    }
    [r appendString:@"Widget local probe markers:\n"];NSUInteger found=0;
    for(NSString *root in @[@"/var/mobile/Containers/Data/PluginKitPlugin",@"/var/mobile/Containers/Data/ExtensionKit"]){
        for(NSString *d in [fm contentsOfDirectoryAtPath:root error:nil]){
            NSString *path=[[root stringByAppendingPathComponent:d] stringByAppendingPathComponent:@"Library/Application Support/XMControl/widget-probe.plist"];
            NSDictionary *mark=[NSDictionary dictionaryWithContentsOfFile:path];if([mark[@"flags"] isKindOfClass:NSNumber.class]&&[mark[@"time"] isKindOfClass:NSDate.class]){
               [r appendFormat:@"flags=0x%08x time=%@\n",[mark[@"flags"] unsignedIntValue],mark[@"time"]];if(++found>=4)break;
            }
        }if(found>=4)break;
    }if(!found)[r appendString:@"No readable marker.\n"];
    NSDictionary *pending=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.beta5.pending.plist"];
    if([pending[@"phase"] isKindOfClass:NSString.class]&&[pending[@"time"] isKindOfClass:NSDate.class]) [r appendFormat:@"Recovery checkpoint: %@ at %@ (private operations blocked)\n",pending[@"phase"],pending[@"time"]];
    else [r appendString:@"Recovery checkpoint: clear\n"];
    NSDictionary *servicePending=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.beta7.service.pending.plist"];
    if([servicePending[@"phase"] isKindOfClass:NSString.class])[r appendFormat:@"Service checkpoint: %@ (blocked until explicit recovery)\n",servicePending[@"phase"]];else [r appendString:@"Service checkpoint: clear\n"];
    NSDictionary *s=XMReadSnapshot();
    // Fixed-key allowlist: never include device identity, path or raw protocol contents.
    if(s){for(NSString *k in @[@"schema",@"generation",@"timestamp",@"connected",@"accessoryReady",@"mode",@"modeConfirmed",@"routeReady",@"protocolSet",@"left",@"right",@"case",@"leftTime",@"rightTime",@"caseTime",@"sessionCount",@"sessionMilliseconds",@"tx",@"rx",@"timeouts",@"lastError",@"widgetEntries",@"widgetGeneration",@"checkpointPending",@"diagnosticComplete",@"targetConfirmed",@"versionKnown",@"sessionControllerPresent",@"retainedAccessory",@"sonyProtocol",@"sessionOpen",@"pendingWriteBytes",@"eaCount",@"eaSonyCount",@"eaModelMatches",@"retainedCurrentMatches",@"configuredXM4",@"modeRequested",@"nativeRouteNameMatches",@"nativeRouteMACMatches",@"nativeRouteModesAdvertised",@"nativeCachedMode",@"modeRecheckEACount",@"modeRecheckIdentity",@"modeRecheckIdle",@"nativeSetterReturned"]){
        id v=s[k];if([v isKindOfClass:NSNumber.class]||[v isKindOfClass:NSDate.class])[r appendFormat:@"%@=%@\n",k,v];
    }for(NSString *k in @[@"sonitusVersion",@"diagnosticResult"]){id v=s[k];if([v isKindOfClass:NSString.class]&&[v length]<90)[r appendFormat:@"%@=%@\n",k,v];}}else [r appendString:@"Battery snapshot: unavailable; not proof of process injection failure.\n"];
    [r appendString:@"--- Local sanitized diagnostic events ---\n"];
    __block NSString *log=nil;dispatch_sync(XMLogQueue(),^{NSFileHandle *h=[NSFileHandle fileHandleForReadingAtPath:XM_LOG];
        if(h){@try{unsigned long long n=[h seekToEndOfFile];[h seekToFileOffset:n>65536?n-65536:0];NSData *d=[h readDataOfLength:65536];log=[[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding];[h closeFile];}@catch(__unused NSException *e){}}});
    [r appendString:log.length?log:@"No readable log. Use probe flags and snapshot status above.\n"];
    return r;
}
