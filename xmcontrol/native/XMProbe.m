#import <Foundation/Foundation.h>
#import <ExternalAccessory/ExternalAccessory.h>
#import <objc/message.h>
#import <notify.h>
#import <sys/stat.h>
#import <string.h>
#import "XMShared.h"
#import "../core/xm_core.h"
#import "../core/xm_diag.h"

// Recovery build: no private API calls, framework loading, hooks, Bluetooth
// listeners, widget injection, session opens or periodic jobs at startup.
// All private calls below are restricted to deliberate Settings actions.
static NSString *const XMCheckpointPath=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.beta4.pending.plist";
static NSString *XMString(id x){return [x isKindOfClass:NSString.class]?x:nil;}
static BOOL XMName(id x){
    NSString *s=XMString(x);if(!s.length)return NO;
    NSString *n=[[s.uppercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@""];
    return [n isEqualToString:@"WF1000XM4"]||[n isEqualToString:@"LEWF1000XM4"];
}
static id XMGet(id o,NSString *name){
    @try{SEL s=NSSelectorFromString(name);if(![o respondsToSelector:s])return nil;
        NSMethodSignature *m=[o methodSignatureForSelector:s];
        if(!m||m.numberOfArguments!=2||m.methodReturnType[0]!='@')return nil;
        return ((id(*)(id,SEL))objc_msgSend)(o,s);
    }@catch(__unused NSException *e){return nil;}
}
static NSNumber *XMBool(id o,NSString *name){
    @try{SEL s=NSSelectorFromString(name);if(![o respondsToSelector:s])return nil;
        NSMethodSignature *m=[o methodSignatureForSelector:s];
        if(!m||m.numberOfArguments!=2||m.methodReturnLength!=1||!(m.methodReturnType[0]=='B'||m.methodReturnType[0]=='c'))return nil;
        return @(((BOOL(*)(id,SEL))objc_msgSend)(o,s));
    }@catch(__unused NSException *e){return nil;}
}
static NSNumber *XMSize(id o,NSString *name){
    @try{SEL s=NSSelectorFromString(name);if(![o respondsToSelector:s])return nil;
        NSMethodSignature *m=[o methodSignatureForSelector:s];
        if(!m||m.numberOfArguments!=2||m.methodReturnLength!=sizeof(long)||!strchr("lq",m.methodReturnType[0]))return nil;
        return @(((long(*)(id,SEL))objc_msgSend)(o,s));
    }@catch(__unused NSException *e){return nil;}
}
static NSString *XMInstalledSonitusVersion(void){
    for(NSString *path in @[@"/var/jb/var/lib/dpkg/status",@"/var/lib/dpkg/status"]){
        NSString *str=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];if(!str)continue;
        for(NSString *row in [str componentsSeparatedByString:@"\n\n"]){
            NSString *package=nil,*ver=nil,*status=nil;
            for(NSString *line in [row componentsSeparatedByString:@"\n"]){
                if([line hasPrefix:@"Package: "])package=[line substringFromIndex:9];
                if([line hasPrefix:@"Version: "])ver=[line substringFromIndex:9];
                if([line hasPrefix:@"Status: "])status=[line substringFromIndex:8];
            }
            if([package isEqualToString:@"com.semvis.sonitus"]&&[status isEqualToString:@"install ok installed"])return ver;
        }
    }return nil;
}
static BOOL XMVersionKnown(NSString *version){return [version isEqualToString:@"1.0.7"]||[version isEqualToString:@"1.1.0"];}
static BOOL XMCheckpointExists(void){return [NSFileManager.defaultManager fileExistsAtPath:XMCheckpointPath];}
static BOOL XMCheckpoint(NSString *phase){
    // Atomic persistent breadcrumb before EACH risky operation; if it cannot be
    // written, do not execute that operation. Survives SpringBoard restarting.
    BOOL ok=[@{@"version":XM_VERSION,@"phase":phase,@"time":[NSDate date]} writeToFile:XMCheckpointPath atomically:YES];
    if(ok)chmod(XMCheckpointPath.fileSystemRepresentation,0600);
    return ok;
}
static BOOL XMCheckedObjectArg(id obj,SEL sel,NSUInteger count){
    @try{NSMethodSignature *m=[obj methodSignatureForSelector:sel];return m&&m.numberOfArguments==count&&m.methodReturnType[0]=='@'&&[m getArgumentTypeAtIndex:2][0]=='@';}
    @catch(__unused NSException *e){return NO;}
}
static id XMCreateSonitusPrefs(void){
    Class c=NSClassFromString(@"HBPreferences");SEL init=NSSelectorFromString(@"initWithIdentifier:");
    if(!c||![c instancesRespondToSelector:init])return nil;
    @try{
        id p=[c alloc];if(!XMCheckedObjectArg(p,init,3))return nil;
        p=((id(*)(id,SEL,id))objc_msgSend)(p,init,@"com.semvis.sonituspreferences");
        SEL reg=NSSelectorFromString(@"registerDefaults:");
        NSMethodSignature *m=[p methodSignatureForSelector:reg];
        if(!m||m.numberOfArguments!=3||m.methodReturnType[0]!='v'||[m getArgumentTypeAtIndex:2][0]!='@')return nil;
        // Defaults from the pinned 1.0.7 and 1.1.0 sources. This affects only
        // the new in-memory preference object, not persisted Sonitus settings.
        ((void(*)(id,SEL,id))objc_msgSend)(p,reg,@{@"Enabled":@YES,@"HeadphonesName":@"WH-1000XM3",@"SonyWindReductionSupport":@YES,@"SonyNCValue":@0,@"SonyfocusOnVoiceNC":@NO,@"SonyFocusOnVoiceNC":@NO,@"SonyASMValue":@20,@"SonyFocusOnVoiceASM":@NO,@"WF1000XM5":@NO});
        return p;
    }@catch(__unused NSException *e){return nil;}
}
static id XMPreference(id p,NSString *key){
    SEL s=NSSelectorFromString(@"objectForKey:");
    if(!XMCheckedObjectArg(p,s,3))return nil;
    @try{return ((id(*)(id,SEL,id))objc_msgSend)(p,s,key);}@catch(__unused NSException *e){return nil;}
}
static BOOL XMSonyProtocol(NSString *s){return [s isEqualToString:@"jp.co.sony.songpal.mdr.link"]||[s isEqualToString:@"jp.co.sony.songpal.mdr.link2"];}
static BOOL XMModeSignature(id c,SEL s){
    @try{NSMethodSignature *m=[c methodSignatureForSelector:s];
        return m&&m.numberOfArguments==6&&m.methodReturnType[0]=='v'&&[m getArgumentTypeAtIndex:2][0]=='@'&&[m getArgumentTypeAtIndex:3][0]=='@'&&strchr("Bc",[m getArgumentTypeAtIndex:4][0])&&[m getArgumentTypeAtIndex:5][0]=='@';
    }@catch(__unused NSException *e){return NO;}
}
@interface XMControlBroker : NSObject
@property(nonatomic,strong) NSMutableDictionary *snapshot;
@property(nonatomic,strong) EAAccessory *verifiedAccessory;
@property(nonatomic,copy) NSString *verifiedProtocol;
@property(nonatomic,copy) NSString *verifiedVersion;
@property(nonatomic) NSTimeInterval verifiedAt;
@property(nonatomic) BOOL busy;
@property(nonatomic) BOOL modeRequested;
+(instancetype)shared;
-(void)refresh;
-(void)refreshConnection;
-(void)tap;
-(void)select:(NSNumber *)n;
-(void)testTransparency;
@end
@implementation XMControlBroker
+(instancetype)shared{static XMControlBroker *b;static dispatch_once_t once;dispatch_once(&once,^{b=[self new];b.snapshot=[@{@"schema":@1,@"generation":@0,@"mode":@(XM_MODE_UNKNOWN),@"modeConfirmed":@NO,@"connected":@NO,@"routeReady":@NO,@"diagnosticComplete":@NO,@"modeRequested":@NO} mutableCopy];});return b;}
-(void)publish{
    self.snapshot[@"generation"]=@([self.snapshot[@"generation"] unsignedLongLongValue]+1);
    self.snapshot[@"timestamp"]=[NSDate date];
    self.snapshot[@"checkpointPending"]=@(XMCheckpointExists());
    XMWriteSnapshot([self.snapshot copy]);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"XMControlStateUpdated" object:nil];
}
-(void)refreshConnection{ /* CC opening must never launch a hardware probe. */ }
-(void)tap{ /* Diagnostic edition: no automatic hardware requests from CC. */ }
-(void)select:(NSNumber *)n{(void)n; /* Explicit dedicated Settings test only. */ }
-(BOOL)begin:(NSString *)phase{
    if(self.busy||XMCheckpointExists()||![XMSettings()[@"Enabled"] boolValue]||![XMSettings()[@"EnableProbe"] boolValue])return NO;
    if(!XMCheckpoint(phase))return NO;
    self.busy=YES;return YES;
}
-(BOOL)stage:(NSString *)phase{
    if(XMCheckpoint(phase))return YES;
    self.busy=NO;self.snapshot[@"diagnosticComplete"]=@NO;[self publish];return NO;
}
-(void)finish:(NSString *)result{
    self.snapshot[@"diagnosticResult"]=result;self.busy=NO;
    // A checkpoint is cleared only after safe return and a persisted result.
    self.snapshot[@"checkpointPending"]=@NO;
    if(XMWriteSnapshot([self.snapshot copy]))[NSFileManager.defaultManager removeItemAtPath:XMCheckpointPath error:nil];
    [self publish];
}
-(void)refresh{
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self refresh];});return;}
    if(![self begin:@"version"]){XMRecord(@"guard",@"diagnostic-blocked",1);[self publish];return;}
    self.verifiedAccessory=nil;self.verifiedProtocol=nil;self.verifiedVersion=nil;self.verifiedAt=0;
    self.snapshot[@"diagnosticComplete"]=@NO;self.snapshot[@"targetConfirmed"]=@NO;self.snapshot[@"connected"]=@NO;
    self.snapshot[@"accessoryReady"]=@NO;self.snapshot[@"routeReady"]=@NO;self.snapshot[@"modeConfirmed"]=@NO;
    self.snapshot[@"mode"]=@(XM_MODE_UNKNOWN);
    @try{
        NSString *version=XMInstalledSonitusVersion();self.snapshot[@"sonitusVersion"]=version?:@"unknown";
        self.snapshot[@"versionKnown"]=@(XMVersionKnown(version));
        if(![self stage:@"session-controller"])return;
        id sc=XMGet(NSClassFromString(@"SessionController"),@"sharedController");self.snapshot[@"sessionControllerPresent"]=@(sc!=nil);
        if(!sc){[self finish:@"session-controller-unavailable"];return;}
        if(![self stage:@"retained-accessory"])return;
        id obj=XMGet(sc,@"accessory");EAAccessory *retained=[obj isKindOfClass:EAAccessory.class]?obj:nil;
        NSString *protocol=XMString(XMGet(sc,@"protocolString"));
        self.snapshot[@"retainedAccessory"]=@(retained!=nil);self.snapshot[@"sonyProtocol"]=@([protocol hasSuffix:@"link2"]&&XMSonyProtocol(protocol)?2:XMSonyProtocol(protocol)?1:0);
        if(![self stage:@"session-state"])return;
        NSNumber *open=XMBool(sc,@"sessionIsOpen"),*length=XMSize(sc,@"writeDataLength");
        if(open)self.snapshot[@"sessionOpen"]=open;if(length)self.snapshot[@"pendingWriteBytes"]=length;
        if(![self stage:@"current-ea-list"])return;
        NSArray *all=EAAccessoryManager.sharedAccessoryManager.connectedAccessories;
        if(![all isKindOfClass:NSArray.class])all=@[];
        NSUInteger sony=0,models=0,matched=0;EAAccessory *current=nil;
        for(EAAccessory *a in all){
            if(![a isKindOfClass:EAAccessory.class])continue;
            NSArray *ps=a.protocolStrings;
            if([ps containsObject:@"jp.co.sony.songpal.mdr.link"]||[ps containsObject:@"jp.co.sony.songpal.mdr.link2"])sony++;
            if(XMName(a.name)||XMName(a.modelNumber))models++;
            if(retained&&XMSonyProtocol(protocol)&&[ps containsObject:protocol]&&(a==retained||(a.connectionID!=0&&a.connectionID==retained.connectionID))){matched++;current=a;}
        }
        self.snapshot[@"eaCount"]=@(all.count);self.snapshot[@"eaSonyCount"]=@(sony);self.snapshot[@"eaModelMatches"]=@(models);self.snapshot[@"retainedCurrentMatches"]=@(matched);
        self.snapshot[@"accessoryReady"]=@(matched==1);self.snapshot[@"connected"]=@(matched==1);
        if(![self stage:@"sonitus-preferences"])return;
        id prefs=XMCreateSonitusPrefs(),name=XMPreference(prefs,@"HeadphonesName"),enabled=XMPreference(prefs,@"Enabled");
        BOOL prefTarget=XMName(name)&&[enabled isKindOfClass:NSNumber.class]&&[enabled boolValue];
        self.snapshot[@"configuredXM4"]=@(prefTarget);
        BOOL confirmed=matched==1&&prefTarget;
        self.snapshot[@"targetConfirmed"]=@(confirmed);self.snapshot[@"diagnosticComplete"]=@YES;
        if(confirmed){self.verifiedAccessory=current;self.verifiedProtocol=protocol;self.verifiedVersion=version;self.verifiedAt=NSProcessInfo.processInfo.systemUptime;}
        [self finish:confirmed?@"target-confirmed":@"target-unconfirmed"];
    }@catch(__unused NSException *e){self.snapshot[@"diagnosticComplete"]=@NO;[self finish:@"objective-c-exception"];}
}
-(void)testTransparency{
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self testTransparency];});return;}
    double elapsed=NSProcessInfo.processInfo.systemUptime-self.verifiedAt;
    if(!xm_diag_precheck(XMVersionKnown(self.verifiedVersion),self.verifiedAccessory!=nil,self.modeRequested,self.busy||XMCheckpointExists(),elapsed)){XMRecord(@"guard",@"mode-test-precheck-blocked",1);return;}
    if(![self begin:@"mode-revalidate"])return;
    @try{
        id sc=XMGet(NSClassFromString(@"SessionController"),@"sharedController");
        id retained=XMGet(sc,@"accessory");NSString *protocol=XMString(XMGet(sc,@"protocolString"));
        NSNumber *open=XMBool(sc,@"sessionIsOpen"),*length=XMSize(sc,@"writeDataLength");
        EAAccessory *a=nil;NSUInteger matches=0;
        for(EAAccessory *v in EAAccessoryManager.sharedAccessoryManager.connectedAccessories)
            if((v==self.verifiedAccessory||(v.connectionID&&v.connectionID==self.verifiedAccessory.connectionID))&&[v.protocolStrings containsObject:self.verifiedProtocol]){a=v;matches++;}
        BOOL identity=matches==1&&[retained isKindOfClass:EAAccessory.class]&&(retained==a||([retained connectionID]&&[retained connectionID]==a.connectionID))&&[protocol isEqualToString:self.verifiedProtocol];
        BOOL idle=open&&![open boolValue]&&length&&[length longValue]==0;
        if(!xm_diag_runtime_gate(identity,idle,XMVersionKnown(XMInstalledSonitusVersion()))){[self finish:@"mode-test-identity-or-idle-blocked"];return;}
        if(![self stage:@"mode-preferences"])return;
        id prefs=XMCreateSonitusPrefs();id enabled=XMPreference(prefs,@"Enabled");
        if(!XMName(XMPreference(prefs,@"HeadphonesName"))||![enabled isKindOfClass:NSNumber.class]||![enabled boolValue]){[self finish:@"mode-test-preferences-blocked"];return;}
        if(![self stage:@"mode-controller"])return;
        id c=XMGet(NSClassFromString(@"SonyController"),@"sharedInstance");SEL s=NSSelectorFromString(@"setCurrentBluetoothListeningMode:forAccessory:v2:withPreferences:");
        if(!XMModeSignature(c,s)){[self finish:@"mode-test-signature-blocked"];return;}
        if(![self stage:@"mode-request-await-backend-timer"])return;
        self.modeRequested=YES;self.snapshot[@"modeRequested"]=@YES;
        BOOL v2=[protocol hasSuffix:@"link2"];
        ((void(*)(id,SEL,id,EAAccessory *,BOOL,id))objc_msgSend)(c,s,@"AVOutputDeviceBluetoothListeningModeAudioTransparency",a,v2,prefs);
        self.snapshot[@"diagnosticResult"]=@"mode-requested-not-confirmed";[self publish];
        // Keep the breadcrumb through Sonitus's asynchronous close timer.
        // Do not claim physical success: the tester must hear the transition.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_SEC),dispatch_get_main_queue(),^{[self finish:@"mode-request-returned-not-confirmed"];});
    }@catch(__unused NSException *e){[self finish:@"mode-test-objective-c-exception"];}
}
@end
__attribute__((constructor)) static void XMInitialize(void){
    if(![NSProcessInfo.processInfo.processName isEqualToString:@"SpringBoard"])return;
    // No hardware APIs are invoked here or by preference changes.
    dispatch_async(dispatch_get_main_queue(),^{
        XMControlBroker *b=XMControlBroker.shared;
        b.snapshot[@"diagnosticResult"]=XMCheckpointExists()?@"interrupted-checkpoint-locked":@"awaiting-manual-diagnosis";
        [b publish];XMSignal(XM_SB_DIAG,1);XMRecord(@"broker",@"recovery-boot-no-private-apis",1);
        static int refreshToken,modeToken;
        notify_register_dispatch(XM_REFRESH_REQUEST,&refreshToken,dispatch_get_main_queue(),^(__unused int t){[b refresh];});
        notify_register_dispatch(XM_MODE_TEST_REQUEST,&modeToken,dispatch_get_main_queue(),^(__unused int t){[b testTransparency];});
    });
}
