#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <ExternalAccessory/ExternalAccessory.h>
#import <objc/message.h>
#import <notify.h>
#import <sys/stat.h>
#import <string.h>
#import "XMShared.h"
#import "XMLinkIPC.h"
#import "../core/xm_core.h"
#import "../core/xm_diag.h"

// Recovery build: no private API calls, framework loading, hooks, Bluetooth
// listeners, widget injection, session opens or periodic jobs at startup.
// All private calls below are restricted to deliberate Settings actions.
static NSString *const XMCheckpointPath=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.beta5.pending.plist";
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
// Read the already-persisted configuration only. Cephei's initializer returns
// a per-identifier singleton; constructing it again and casting an init-family
// objc_msgSend is unsafe and can affect the original object's lifetime/defaults.
static NSDictionary *XMReadSonitusConfig(void){
    NSString *domain=@"com.semvis.sonituspreferences";
    NSMutableDictionary *out=[NSMutableDictionary dictionary];
    NSDictionary *disk=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.semvis.sonituspreferences.plist"];
    for(NSString *key in @[@"HeadphonesName",@"Enabled"]){
        id v=CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)key,(__bridge CFStringRef)domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost));
        if(!v)v=disk[key];
        if(v)out[key]=v;
    }
    return out;
}
static BOOL XMSonyProtocol(NSString *s){return [s isEqualToString:@"jp.co.sony.songpal.mdr.link"]||[s isEqualToString:@"jp.co.sony.songpal.mdr.link2"];}
static BOOL XMNativeModeSignature(id c,SEL s){
    @try{NSMethodSignature *m=[c methodSignatureForSelector:s];
        if(!m||m.numberOfArguments!=4||m.methodReturnLength!=1||!(m.methodReturnType[0]=='B'||m.methodReturnType[0]=='c')||[m getArgumentTypeAtIndex:2][0]!='@')return NO;
        const char *arg=[m getArgumentTypeAtIndex:3];while(*arg&&strchr("rnNoORV",*arg))arg++;
        return arg[0]=='^'&&arg[1]=='@';
    }@catch(__unused NSException *e){return NO;}
}
static NSString *const XMModeNC=@"AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation";
static NSString *const XMModeTransparency=@"AVOutputDeviceBluetoothListeningModeAudioTransparency";
static NSString *const XMModeOff=@"AVOutputDeviceBluetoothListeningModeNormal";
static NSInteger XMNativeModeValue(id value){
    if([value isEqual:XMModeNC])return XM_NC;
    if([value isEqual:XMModeTransparency])return XM_TRANSPARENCY;
    if([value isEqual:XMModeOff])return XM_OFF;
    return XM_MODE_UNKNOWN;
}
static BOOL XMNativeModesAdvertised(id route){
    id v=XMGet(route,@"availableBluetoothListeningModes");
    return [v isKindOfClass:NSArray.class]&&[v containsObject:XMModeNC]&&[v containsObject:XMModeTransparency]&&[v containsObject:XMModeOff];
}
static NSArray *XMContextRoutes(NSString *key){
    id context=XMGet(NSClassFromString(@"AVOutputContext"),key);
    if(!context)return @[];
    NSMutableArray *out=[NSMutableArray array];
    id devices=XMGet(context,@"outputDevices");
    if([devices isKindOfClass:NSArray.class])for(id d in devices)if([out indexOfObjectIdenticalTo:d]==NSNotFound)[out addObject:d];
    id primary=XMGet(context,@"outputDevice");
    if(primary&&[out indexOfObjectIdenticalTo:primary]==NSNotFound)[out addObject:primary];
    return out;
}
static NSString *XMMac(EAAccessory *a){
    NSString *s=XMString(XMGet(a,@"macAddress"));
    // Exact original Sonitus literal comparison. Never try KVC/memory or
    // approximate matches when this private getter is unavailable.
    return s.length>=12&&s.length<=20?s:nil;
}
static NSUInteger XMRouteOwnerCount(id route,NSArray *all){
    NSString *identity=XMString(XMGet(route,@"ID"));if(!identity.length)return NSUIntegerMax;
    NSUInteger matches=0;
    for(EAAccessory *each in all){
        if(![each isKindOfClass:EAAccessory.class])return NSUIntegerMax;
        NSString *mac=XMMac(each);if(!mac.length)return NSUIntegerMax; // unknown owner: fail closed
        if([identity containsString:mac])matches++;
    }return matches;
}
static BOOL XMRouteMatches(id route,NSString *configured,EAAccessory *a){
    if(!a||!configured.length||![XMString(XMGet(route,@"name")) isEqualToString:configured])return NO;
    NSString *mac=XMMac(a),*identity=XMString(XMGet(route,@"ID"));
    return mac.length&&identity.length&&[identity containsString:mac];
}
@interface XMControlBroker : NSObject
@property(nonatomic,strong) NSMutableDictionary *snapshot;
@property(nonatomic,strong) EAAccessory *verifiedAccessory;
@property(nonatomic,copy) NSString *verifiedProtocol;
@property(nonatomic,copy) NSString *verifiedVersion;
@property(nonatomic,copy) NSString *verifiedRouteID;
@property(nonatomic,copy) NSString *verifiedContextKey;
@property(nonatomic,copy) NSString *verifiedConfiguredName;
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
+(instancetype)shared{static XMControlBroker *b;static dispatch_once_t once;dispatch_once(&once,^{b=[self new];NSDictionary *prior=XMCheckpointExists()?XMReadSnapshot():nil;
        b.snapshot=prior?[prior mutableCopy]:[@{@"schema":@1,@"generation":@0,@"mode":@(XM_MODE_UNKNOWN),@"modeConfirmed":@NO,@"connected":@NO,@"routeReady":@NO,@"diagnosticComplete":@NO,@"modeRequested":@NO} mutableCopy];});return b;}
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
    // Save completed results BEFORE moving to the next checkpoint. On restart
    // preserve this partial snapshot instead of overwriting it with defaults.
    self.snapshot[@"checkpointPending"]=@YES;self.snapshot[@"timestamp"]=[NSDate date];
    if(XMWriteSnapshot([self.snapshot copy])&&XMCheckpoint(phase))return YES;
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
    self.verifiedRouteID=nil;self.verifiedContextKey=nil;self.verifiedConfiguredName=nil;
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
        if(![self stage:@"sonitus-config-read-only"])return;
        NSDictionary *config=XMReadSonitusConfig();
        NSString *name=XMString(config[@"HeadphonesName"]);id enabled=config[@"Enabled"];
        BOOL prefTarget=XMName(name)&&(!enabled||([enabled isKindOfClass:NSNumber.class]&&[enabled boolValue]));
        self.snapshot[@"configuredXM4"]=@(prefTarget);
        // Route names and IDs are private, so store counts/booleans only.
        // Even without current EA proof, record read-only route presence, but
        // never call a setter (Sonitus may otherwise fall through to Soundcore).
        NSArray *contexts=@[@"sharedSystemAudioContext",@"sharedAudioPresentationOutputContext",@"defaultSharedOutputContext"];
        id route=nil;NSString *chosenContext=nil;NSMutableSet *seenIDs=[NSMutableSet set];
        NSUInteger named=0,macMatched=0,advertised=0;
        for(NSUInteger i=0;i<contexts.count;i++){
            NSString *key=contexts[i];
            if(![self stage:[NSString stringWithFormat:@"native-route-read-%lu",(unsigned long)i]])return;
            for(id d in XMContextRoutes(key)){
                NSString *rn=XMString(XMGet(d,@"name")),*identity=XMString(XMGet(d,@"ID"));
                if(!XMName(rn)||!identity.length||[seenIDs containsObject:identity])continue;
                [seenIDs addObject:identity];named++;
                BOOL hasModes=XMNativeModesAdvertised(d);if(hasModes)advertised++;
                if(matched==1&&prefTarget&&XMRouteMatches(d,name,current)&&XMRouteOwnerCount(d,all)==1){macMatched++;
                    if(hasModes){route=d;chosenContext=key;}}
            }
            self.snapshot[@"nativeRouteNameMatches"]=@(named);self.snapshot[@"nativeRouteMACMatches"]=@(macMatched);self.snapshot[@"nativeRouteModesAdvertised"]=@(advertised);
        }
        BOOL confirmed=matched==1&&prefTarget&&macMatched==1&&route!=nil;
        self.snapshot[@"targetConfirmed"]=@(confirmed);self.snapshot[@"routeReady"]=@(confirmed);self.snapshot[@"diagnosticComplete"]=@YES;
        if(route){
            if(![self stage:@"native-mode-read"])return;
            self.snapshot[@"nativeCachedMode"]=@(XMNativeModeValue(XMGet(route,@"currentBluetoothListeningMode")));
        }
        if(confirmed){self.verifiedAccessory=current;self.verifiedProtocol=protocol;self.verifiedVersion=version;
            self.verifiedContextKey=chosenContext;self.verifiedRouteID=XMString(XMGet(route,@"ID"));self.verifiedConfiguredName=name;self.verifiedAt=NSProcessInfo.processInfo.systemUptime;}
        [self finish:confirmed?@"native-target-confirmed":@"native-target-unconfirmed"];
    }@catch(__unused NSException *e){self.snapshot[@"diagnosticComplete"]=@NO;[self finish:@"objective-c-exception"];}
}
-(void)testTransparency{
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self testTransparency];});return;}
    double elapsed=NSProcessInfo.processInfo.systemUptime-self.verifiedAt;
    if(!xm_diag_precheck(XMVersionKnown(self.verifiedVersion),self.verifiedAccessory!=nil,self.modeRequested,self.busy||XMCheckpointExists(),elapsed)){NSInteger reason=(!XMVersionKnown(self.verifiedVersion)?1:0)|(!self.verifiedAccessory?2:0)|(self.modeRequested?4:0)|(self.busy||XMCheckpointExists()?8:0)|(elapsed<15?16:0)|(elapsed>300?32:0);XMRecord(@"guard",@"mode-test-precheck-blocked",reason);return;}
    if(![self begin:@"mode-revalidate"])return;
    @try{
        id sc=XMGet(NSClassFromString(@"SessionController"),@"sharedController");
        id retained=XMGet(sc,@"accessory");NSString *protocol=XMString(XMGet(sc,@"protocolString"));
        NSNumber *open=XMBool(sc,@"sessionIsOpen"),*length=XMSize(sc,@"writeDataLength");
        EAAccessory *a=nil;NSUInteger matches=0;
        NSArray *all=EAAccessoryManager.sharedAccessoryManager.connectedAccessories;
        if(![all isKindOfClass:NSArray.class])all=@[];
        self.snapshot[@"modeRecheckEACount"]=@(all.count);
        for(EAAccessory *v in all)
            if((v==self.verifiedAccessory||(v.connectionID&&v.connectionID==self.verifiedAccessory.connectionID))&&[v.protocolStrings containsObject:self.verifiedProtocol]){a=v;matches++;}
        BOOL identity=matches==1&&[retained isKindOfClass:EAAccessory.class]&&(retained==a||([retained connectionID]&&[retained connectionID]==a.connectionID))&&[protocol isEqualToString:self.verifiedProtocol];
        BOOL idle=open&&![open boolValue]&&length&&[length longValue]==0;
        self.snapshot[@"modeRecheckIdentity"]=@(identity);self.snapshot[@"modeRecheckIdle"]=@(idle);
        if(!xm_diag_runtime_gate(identity,idle,XMVersionKnown(XMInstalledSonitusVersion()))){[self finish:@"mode-test-identity-or-idle-blocked"];return;}
        if(![self stage:@"mode-config-read-only"])return;
        NSDictionary *config=XMReadSonitusConfig();NSString *name=XMString(config[@"HeadphonesName"]);id enabled=config[@"Enabled"];
        if(!XMName(name)||![name isEqualToString:self.verifiedConfiguredName]||(enabled&&(![enabled isKindOfClass:NSNumber.class]||![enabled boolValue]))){[self finish:@"mode-test-config-blocked"];return;}
        if(![self stage:@"mode-native-route-revalidate"])return;
        id route=nil;NSUInteger found=0;
        for(id d in XMContextRoutes(self.verifiedContextKey)){
            if([XMString(XMGet(d,@"ID")) isEqualToString:self.verifiedRouteID]&&XMRouteMatches(d,name,a)&&XMRouteOwnerCount(d,all)==1&&XMNativeModesAdvertised(d)){route=d;found++;}
        }
        SEL s=NSSelectorFromString(@"setCurrentBluetoothListeningMode:error:");
        if(found!=1||!XMNativeModeSignature(route,s)){[self finish:@"mode-test-native-route-blocked"];return;}
        // Use the same AVOutputDevice hook that the native volume menu uses.
        // Sonitus itself reads its original preferences and owns its transport.
        if(![self stage:@"mode-native-setter-await-backend-timer"])return;
        self.modeRequested=YES;self.snapshot[@"modeRequested"]=@YES;
        NSError *__autoreleasing error=nil;
        BOOL returned=((BOOL(*)(id,SEL,id,NSError *__autoreleasing *))objc_msgSend)(route,s,XMModeTransparency,&error);
        self.snapshot[@"nativeSetterReturned"]=@(returned);
        self.snapshot[@"diagnosticResult"]=returned?@"mode-requested-not-confirmed":@"native-setter-rejected";[self publish];
        // Keep the breadcrumb through Sonitus's asynchronous close timer.
        // Do not claim physical success: the tester must hear the transition.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_SEC),dispatch_get_main_queue(),^{[self finish:returned?@"mode-request-returned-not-confirmed":@"native-setter-rejected"];});
    }@catch(__unused NSException *e){[self finish:@"mode-test-objective-c-exception"];}
}
@end
// Device's own sanitized iOS 16 trace verified before=audio 0x19(+ACL),
// supported=0x99, after=Wireless iAP 0x80 added. A direct OUTGOING request
// may still fail because the official BLE wake normally causes incoming iAP.
// Explicit-only single attempt, no pairing change, reconnect-all or guessed mask.
static NSString *const XMServicePending=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.beta7.service.pending.plist";
static BOOL XMServiceCheckpoint(NSString *phase){
    BOOL ok=[@{@"phase":phase,@"time":[NSDate date]} writeToFile:XMServicePending atomically:YES];return ok&&chmod(XMServicePending.fileSystemRepresentation,0600)==0;
}
static NSNumber *XMUnsigned(id o,NSString *name){
    @try{SEL sel=NSSelectorFromString(name);NSMethodSignature *m=[o methodSignatureForSelector:sel];
        if(!m||m.numberOfArguments!=2)return nil;
        if(m.methodReturnLength==sizeof(NSUInteger)&&(m.methodReturnType[0]=='Q'||m.methodReturnType[0]=='L'))return @(((NSUInteger(*)(id,SEL))objc_msgSend)(o,sel));
        if(m.methodReturnLength==sizeof(unsigned int)&&m.methodReturnType[0]=='I')return @(((unsigned int(*)(id,SEL))objc_msgSend)(o,sel));
        return nil;
    }@catch(__unused NSException *e){return nil;}
}
static NSNumber *XMServiceSupported(id d){
    @try{SEL sel=NSSelectorFromString(@"isServiceSupported:");NSMethodSignature *m=[d methodSignatureForSelector:sel];
        if(!m||m.numberOfArguments!=3||m.methodReturnLength!=1||!(m.methodReturnType[0]=='B'||m.methodReturnType[0]=='c')||[m getArgumentTypeAtIndex:2][0]!='I')return nil;
        return @(((BOOL(*)(id,SEL,unsigned int))objc_msgSend)(d,sel,0x80));
    }@catch(__unused NSException *e){return nil;}
}
static NSString *XMNormalizedMAC(id value){if(![value isKindOfClass:NSString.class])return nil;NSString *s=[[[value uppercaseString] stringByReplacingOccurrencesOfString:@":" withString:@""] stringByReplacingOccurrencesOfString:@"-" withString:@""];if(s.length!=12||[s rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEF"] invertedSet]].location!=NSNotFound||[s isEqual:@"000000000000"]||[s isEqual:@"020000000000"])return nil;return s;}
static BOOL XMServiceWakeDone=NO;
static void XMServiceRequest(void){
    static NSString *previousID;
    NSDictionary *q=XMLinkIPCRead(XMLinkServiceRequestPath);NSString *rid=q[@"id"],*op=q[@"op"];
    if(!XMLinkID(rid)||[rid isEqual:previousID]||!XMLinkRecent(q[@"time"],6)||![@[@"sample",@"wake"] containsObject:op])return;
    previousID=rid;
    NSMutableDictionary *out=[@{@"schema":@1,@"id":rid,@"time":[NSDate date],@"proofReady":@NO} mutableCopy];
    if(XMCheckpointExists()||XMControlBroker.shared.busy||[NSFileManager.defaultManager fileExistsAtPath:XMServicePending]){out[@"wakeResult"]=@"checkpoint-blocked";XMLinkIPCWrite(XMLinkServiceResultPath,out,XMLINK_SERVICE_RES);return;}
    if(![XMSettings()[@"Enabled"] boolValue]||![XMSettings()[@"EnableProbe"] boolValue]){out[@"wakeResult"]=@"manual-probe-disabled";XMLinkIPCWrite(XMLinkServiceResultPath,out,XMLINK_SERVICE_RES);return;}
    if(!XMServiceCheckpoint(@"service-read")){out[@"wakeResult"]=@"could-not-save-checkpoint";XMLinkIPCWrite(XMLinkServiceResultPath,out,XMLINK_SERVICE_RES);return;}
    @try{
        id manager=XMGet(NSClassFromString(@"BluetoothManager"),@"sharedInstance");
        id devices=XMGet(manager,@"connectedDevices");
        NSMutableArray *matches=[NSMutableArray array];
        if([devices isKindOfClass:NSArray.class]||[devices isKindOfClass:NSSet.class])
            for(id d in devices)if(XMName(XMGet(d,@"name"))&&[XMUnsigned(d,@"vendorId") unsignedIntValue]==0x054c&&[XMUnsigned(d,@"productId") unsignedIntValue]==0x0de1)[matches addObject:d];
        id target=matches.count==1?matches.firstObject:nil;
        NSNumber *support=XMServiceSupported(target),*mask=XMUnsigned(target,@"connectedServices");
        NSNumber *paired=XMBool(target,@"paired"),*connected=XMBool(target,@"connected");
        NSArray *all=EAAccessoryManager.sharedAccessoryManager.connectedAccessories;
        NSUInteger sony=0,matched=0;EAAccessory *match=nil;NSString *btMAC=XMNormalizedMAC(XMGet(target,@"address"));
        for(EAAccessory *e in all)if([e.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link2"]){sony++;if((XMName(e.name)||XMName(e.modelNumber))&&btMAC&&[btMAC isEqual:XMNormalizedMAC(XMMac(e))]){matched++;match=e;}}
        BOOL ownerOff=[XMReadSonitusConfig()[@"Enabled"] isEqual:@NO];out[@"sonitusOff"]=@(ownerOff);
        BOOL exact=target&&[paired boolValue]&&[connected boolValue]&&btMAC&&sony==1&&matched==1&&match.connectionID&&ownerOff;
        if(exact)out[@"proofConnectionID"]=@(match.connectionID);
        out[@"eaCount"]=@(all.count);out[@"sonyEA"]=@(sony);out[@"identityMatch"]=@(target!=nil);out[@"exactEA"]=@(exact);
        if(support)out[@"supported"]=support;if(mask)out[@"mask"]=[NSString stringWithFormat:@"0x%llx",[mask unsignedLongLongValue]];
        // The actual device log proved this service ID, support mask and
        // before/after bit transition. Runtime must reconfirm target & support.
        BOOL ready=target&&btMAC&&ownerOff&&[paired boolValue]&&[connected boolValue]&&[support boolValue]&&mask&&([mask unsignedLongLongValue]&0x10)&&!([mask unsignedLongLongValue]&0x80)&&sony==0&&!XMServiceWakeDone;
        out[@"proofReady"]=@(ready);
        if([op isEqual:@"wake"]){
            SEL s=NSSelectorFromString(@"connectWithServices:");NSMethodSignature *m=[target methodSignatureForSelector:s];
            if(!ready||!m||m.numberOfArguments!=3||m.methodReturnType[0]!='v'||[m getArgumentTypeAtIndex:2][0]!='I'){out[@"wakeResult"]=@"runtime-gate-blocked";}
            else if(!XMServiceCheckpoint(@"explicit-wireless-iap-request")){out[@"wakeResult"]=@"could-not-save-checkpoint";}
            else{
                XMServiceWakeDone=YES;out[@"proofReady"]=@NO;
                ((void(*)(id,SEL,unsigned int))objc_msgSend)(target,s,0x80);
                out[@"wakeResult"]=@"requested";
                // Leave durable marker through the asynchronous connect window,
                // with no automatic retry when control data does not appear.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{[NSFileManager.defaultManager removeItemAtPath:XMServicePending error:nil];});
                XMLinkIPCWrite(XMLinkServiceResultPath,out,XMLINK_SERVICE_RES);return;
            }
        }
    }@catch(__unused NSException *e){out[@"wakeResult"]=@"objc-exception";}
    if(XMLinkIPCWrite(XMLinkServiceResultPath,out,XMLINK_SERVICE_RES))[NSFileManager.defaultManager removeItemAtPath:XMServicePending error:nil];
}
__attribute__((constructor)) static void XMInitialize(void){
    if(![NSProcessInfo.processInfo.processName isEqualToString:@"SpringBoard"])return;
    // No hardware APIs are invoked here or by preference changes.
    dispatch_async(dispatch_get_main_queue(),^{
        XMControlBroker *b=XMControlBroker.shared;
        b.snapshot[@"diagnosticResult"]=XMCheckpointExists()?@"interrupted-checkpoint-locked":@"awaiting-manual-diagnosis";
        [b publish];XMSignal(XM_SB_DIAG,1);XMRecord(@"broker",@"recovery-boot-no-private-apis",1);
        static int refreshToken,serviceToken;
        (void)refreshToken; // Legacy private diagnostics disabled while Link owns transport.
        // Legacy diagnostic mode setter is not registered: companion exclusively owns commands.
        notify_register_dispatch(XMLINK_SERVICE_REQ,&serviceToken,dispatch_get_main_queue(),^(__unused int t){XMServiceRequest();});
    });
}
