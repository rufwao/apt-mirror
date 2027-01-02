#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <ExternalAccessory/ExternalAccessory.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <dlfcn.h>
#import "XMShared.h"
#import "../core/xm_core.h"

static id XMObjectCall(id obj,SEL sel){
    if(!obj||![obj respondsToSelector:sel])return nil;
    NSMethodSignature *s=[obj methodSignatureForSelector:sel];
    if(!s||s.numberOfArguments!=2||s.methodReturnType[0]!='@')return nil;
    @try{return ((id(*)(id,SEL))objc_msgSend)(obj,sel);}@catch(__unused NSException *e){return nil;}
}
static NSArray *XMArray(id o){if([o isKindOfClass:NSArray.class])return o;if([o isKindOfClass:NSSet.class])return [o allObjects];return @[];}
static NSNumber *XMBoolCall(id obj,SEL sel){
    if(!obj||![obj respondsToSelector:sel])return nil;
    NSMethodSignature *s=[obj methodSignatureForSelector:sel];if(!s||s.numberOfArguments!=2||s.methodReturnLength!=1||!(s.methodReturnType[0]=='B'||s.methodReturnType[0]=='c'))return nil;
    @try{return @(((BOOL(*)(id,SEL))objc_msgSend)(obj,sel));}@catch(__unused NSException *e){return nil;}
}
// Match the actual model, not the potentially different MFi display name.
static NSString *XMString(id o){return [o isKindOfClass:NSString.class]?o:nil;}
static id XMSafeValue(id obj,NSString *key){
    id o=XMObjectCall(obj,NSSelectorFromString(key));if(o)return o;
    @try{return [obj valueForKey:key];}@catch(__unused NSException *e){return nil;}
}
static NSString *XMNormalize(id value){
    NSString *s=XMString(value);if(!s)return nil;
    NSArray *parts=[s.uppercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet];
    return [parts componentsJoinedByString:@""];
}
static BOOL XMName(id o){
    NSString *n=XMNormalize(o);
    return [n isEqualToString:@"WF1000XM4"]||[n isEqualToString:@"LEWF1000XM4"]||[n hasPrefix:@"WF1000XM4"]||[n hasPrefix:@"LEWF1000XM4"];
}
static NSString *XMMac(id o){
    NSString *s=XMNormalize(o);if(s.length!=12||[s rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEF"].invertedSet].location!=NSNotFound)return nil;return s;
}
static id XMBTManager(void){return XMObjectCall(NSClassFromString(@"BluetoothManager"),NSSelectorFromString(@"sharedInstance"));}
static BOOL XMBTTarget(id d){return XMName(XMSafeValue(d,@"name"))||XMName(XMSafeValue(d,@"productName"));}
static NSArray *XMBTDevices(BOOL connected){return XMArray(XMObjectCall(XMBTManager(),NSSelectorFromString(connected?@"connectedDevices":@"pairedDevices")));}
static id XMBTTargetDevice(BOOL connected){
    NSMutableArray *found=[NSMutableArray array];for(id d in XMBTDevices(connected))if(XMBTTarget(d))[found addObject:d];
    return found.count==1?found.firstObject:nil;
}
static NSArray *XMRouteDevices(void){
    Class c=NSClassFromString(@"AVOutputContext");NSMutableArray *contexts=[NSMutableArray array],*devices=[NSMutableArray array];
    for(NSString *key in @[@"sharedSystemAudioContext",@"sharedAudioPresentationOutputContext",@"defaultSharedOutputContext"]){
        id a=XMObjectCall(c,NSSelectorFromString(key));if(a&&![contexts containsObject:a])[contexts addObject:a];
    }
    for(id a in XMArray(XMObjectCall(c,NSSelectorFromString(@"allSharedAudioOutputContexts"))))if(![contexts containsObject:a])[contexts addObject:a];
    for(id context in contexts){
        for(id d in XMArray(XMObjectCall(context,NSSelectorFromString(@"outputDevices"))))if(![devices containsObject:d])[devices addObject:d];
        id primary=XMObjectCall(context,NSSelectorFromString(@"outputDevice"));if(primary&&![devices containsObject:primary])[devices addObject:primary];
    }return devices;
}
static BOOL XMSonyAccessory(EAAccessory *a){return [a.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link2"]||[a.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link"];}
static BOOL XMRouteMatchesMAC(id route,NSString *mac){
    NSString *identity=XMNormalize(XMSafeValue(route,@"ID"));return mac.length==12&&identity.length&&[identity containsString:mac];
}
static BOOL XMRouteTarget(id route,id target){
    id name=XMSafeValue(route,@"name");if(XMName(name))return YES;
    NSString *btName=XMString(XMSafeValue(target,@"name"));
    return btName.length&&[btName isEqualToString:name];
}
static __weak EAAccessory *XMObservedSonitusAccessory;
static EAAccessory *XMAccessory(void){
    id bt=XMBTTargetDevice(YES);NSString *btMac=XMMac(XMSafeValue(bt,@"address"));
    NSArray *routes=XMRouteDevices();NSMutableArray *matches=[NSMutableArray array];
    // connectedAccessories is already a connected-list; do not require its name to equal the audio route name.
    for(EAAccessory *a in EAAccessoryManager.sharedAccessoryManager.connectedAccessories){
        if(!XMSonyAccessory(a))continue;
        NSString *mac=XMMac(XMSafeValue(a,@"macAddress"));
        NSString *observedMac=XMMac(XMSafeValue(XMObservedSonitusAccessory,@"macAddress"));
        BOOL match=XMName(a.name)||XMName(a.modelNumber)||(btMac&&[btMac isEqualToString:mac])||a==XMObservedSonitusAccessory||(observedMac&&[observedMac isEqualToString:mac]);
        for(id d in routes)if(XMRouteTarget(d,bt)&&XMRouteMatchesMAC(d,mac)){match=YES;break;}
        if(match)[matches addObject:a];
    }
    return matches.count==1?matches.firstObject:nil;
}
static BOOL XMConnectedTarget(void){
    if(XMBTTargetDevice(YES)||XMAccessory())return YES;
    for(id d in XMRouteDevices())if(XMRouteTarget(d,nil))return YES;
    return NO;
}
// AVFCore headers and Sonitus use AVOutputDevice ID matched to the EA accessory MAC.
static id XMRoute(void){
    EAAccessory *a=XMAccessory();if(!a)return nil;
    NSString *mac=XMMac(XMSafeValue(a,@"macAddress"));id bt=XMBTTargetDevice(YES);
    if(!mac)return nil;
    for(id d in XMRouteDevices()){
        if(!XMRouteTarget(d,bt)||!XMRouteMatchesMAC(d,mac))continue;
        // Original Sonitus code uses the literal address string; ensure its own comparison will succeed as well.
        NSString *idRaw=XMString(XMSafeValue(d,@"ID")), *macRaw=XMString(XMSafeValue(a,@"macAddress"));
        if(!macRaw.length||![idRaw containsString:macRaw])continue;
        NSArray *available=XMArray(XMObjectCall(d,NSSelectorFromString(@"availableBluetoothListeningModes")));
        if([available containsObject:@"AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation"]&&[available containsObject:@"AVOutputDeviceBluetoothListeningModeAudioTransparency"])return d;
    }return nil;
}
static id XMSonitusPreferences(void){
    static id prefs;Class c=NSClassFromString(@"HBPreferences");
    if(!prefs&&c&&[c instancesRespondToSelector:NSSelectorFromString(@"initWithIdentifier:")]){
        @try{prefs=((id(*)(id,SEL,id))objc_msgSend)([c alloc],NSSelectorFromString(@"initWithIdentifier:"),@"com.semvis.sonituspreferences");}@catch(__unused NSException *e){}
    }return prefs;
}
static id XMPreference(id prefs,NSString *key){
    SEL sel=NSSelectorFromString(@"objectForKey:");if(![prefs respondsToSelector:sel])return nil;
    @try{return ((id(*)(id,SEL,id))objc_msgSend)(prefs,sel,key);}@catch(__unused NSException *e){return nil;}
}
static id XMDirectController(void){
    id c=XMObjectCall(NSClassFromString(@"SonyController"),NSSelectorFromString(@"sharedInstance"));
    SEL sel=NSSelectorFromString(@"setCurrentBluetoothListeningMode:forAccessory:v2:withPreferences:");
    NSMethodSignature *sig=[c methodSignatureForSelector:sel];
    if(!sig||sig.numberOfArguments!=6||sig.methodReturnType[0]!='v'||[sig getArgumentTypeAtIndex:2][0]!='@'||[sig getArgumentTypeAtIndex:3][0]!='@'||!([sig getArgumentTypeAtIndex:4][0]=='B'||[sig getArgumentTypeAtIndex:4][0]=='c')||[sig getArgumentTypeAtIndex:5][0]!='@')return nil;
    id prefs=XMSonitusPreferences();id name=XMPreference(prefs,@"HeadphonesName"),enabled=XMPreference(prefs,@"Enabled");
    NSString *btName=XMString(XMSafeValue(XMBTTargetDevice(YES),@"name"));
    if(!prefs||(!XMName(name)&&!(btName.length&&[btName isEqual:name]))||([enabled respondsToSelector:@selector(boolValue)]&&![enabled boolValue]))return nil;
    return c;
}
static BOOL XMModeReady(void){return XMAccessory()&&(XMRoute()||XMDirectController());}
static void XMConnectionDiagnostic(void){
    NSArray *bts=XMBTDevices(YES),*paired=XMBTDevices(NO),*routes=XMRouteDevices();
    NSArray *eas=EAAccessoryManager.sharedAccessoryManager.connectedAccessories;
    NSUInteger bt=0,p=0,rt=0,sony=0,name=0,mac=0,eaConnected=0,match=0;
    id target=XMBTTargetDevice(YES);NSString *bm=XMMac(XMSafeValue(target,@"address"));
    for(id d in bts)if(XMBTTarget(d))bt++;for(id d in paired)if(XMBTTarget(d))p++;
    for(id d in routes)if(XMRouteTarget(d,target))rt++;
    for(EAAccessory *a in eas){if(!XMSonyAccessory(a))continue;sony++;if(a.connected)eaConnected++;
        if(XMName(a.name)||XMName(a.modelNumber))name++;
        NSString *am=XMMac(XMSafeValue(a,@"macAddress"));if(am)mac++;
        if(bm&&[bm isEqualToString:am])match++;
        else for(id d in routes)if(XMRouteTarget(d,target)&&XMRouteMatchesMAC(d,am)){match++;break;}
    }
    XMRecord(@"detect",@"bt-connected",bts.count);XMRecord(@"detect",@"bt-target",bt);XMRecord(@"detect",@"bt-paired-target",p);
    XMRecord(@"detect",@"route-count",routes.count);XMRecord(@"detect",@"route-target",rt);
    XMRecord(@"detect",@"ea-count",eas.count);XMRecord(@"detect",@"ea-sony",sony);XMRecord(@"detect",@"ea-model-match",name);XMRecord(@"detect",@"ea-connected-property",eaConnected);XMRecord(@"detect",@"ea-mac-present",mac);XMRecord(@"detect",@"ea-identity-match",match);XMRecord(@"detect",@"ea-selected",XMAccessory()!=nil);XMRecord(@"detect",@"av-route-ready",XMRoute()!=nil);XMRecord(@"detect",@"direct-sonitus-ready",XMDirectController()!=nil);
}
static BOOL XMSonitusIdle(void){
    Class c=NSClassFromString(@"SessionController");if(!c)return NO;
    id session=XMObjectCall(c,NSSelectorFromString(@"sharedController"));
    NSNumber *isOpen=XMBoolCall(session,NSSelectorFromString(@"sessionIsOpen"));
    // Fail closed when the Sonitus session owner is not proven idle.
    return isOpen&&![isOpen boolValue];
}
@interface XMControlBroker : NSObject <NSStreamDelegate>
@property(nonatomic,strong) EASession *session;
@property(nonatomic,strong) EAAccessory *accessory;
@property(nonatomic,strong) NSMutableData *outbox;
@property(nonatomic,strong) NSMutableArray<NSData *> *queries;
@property(nonatomic,strong) NSData *current;
@property(nonatomic,strong) NSMutableDictionary *snapshot;
@property(nonatomic,strong) NSDate *started;
@property(nonatomic) xm_decoder decoder;
@property(nonatomic) uint8_t seq;
@property(nonatomic) BOOL ack,reply;
@property(nonatomic) unsigned protocolSet;
@property(nonatomic) NSUInteger ticket;
@property(nonatomic) NSUInteger writeGeneration;
@property(nonatomic) NSTimeInterval lastWrite;
@property(nonatomic) BOOL modeReadNeeded;
@property(nonatomic) BOOL batteryOnly;
@property(nonatomic) BOOL caseNeeded;
@property(nonatomic) NSInteger timerToken;
@property(nonatomic,strong) dispatch_source_t batteryTimer;
+(instancetype)shared;
-(void)refresh;
-(void)close:(NSInteger)reason;
-(void)advance;
-(void)flush;
-(void)consume:(const xm_frame *)f;
-(void)tap;
-(void)select:(NSNumber *)mode;
-(void)publish;
-(void)refreshConnection;
-(void)reconfigureTimer;
-(void)refreshBatteryOnly;
-(void)refreshModeAfterWrite:(NSUInteger)generation attempt:(NSUInteger)attempt;
@end
@implementation XMControlBroker
+(instancetype)shared{static XMControlBroker *b;static dispatch_once_t once;dispatch_once(&once,^{b=[self new];b.snapshot=[@{@"schema":@1,@"generation":@0,@"mode":@(XM_MODE_UNKNOWN),@"modeConfirmed":@NO,@"sessionCount":@0,@"sessionMilliseconds":@0,@"tx":@0,@"rx":@0,@"timeouts":@0} mutableCopy];});return b;}
-(void)publish{
    NSDictionary *flags=XMSettings();self.snapshot[@"widgetEnabled"]=flags[@"WidgetEnabled"];self.snapshot[@"probeEnabled"]=flags[@"EnableProbe"];self.snapshot[@"masterEnabled"]=flags[@"Enabled"];
    self.snapshot[@"timestamp"]=[NSDate date];self.snapshot[@"generation"]=@([self.snapshot[@"generation"] unsignedLongLongValue]+1);
    XMWriteSnapshot([self.snapshot copy]);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"XMControlStateUpdated" object:nil];
}
-(void)refreshConnection{
    BOOL connected=XMConnectedTarget();BOOL before=[self.snapshot[@"connected"] boolValue];
    self.snapshot[@"connected"]=@(connected);
    self.snapshot[@"accessoryReady"]=@(XMAccessory()!=nil);self.snapshot[@"routeReady"]=@(connected&&XMModeReady());
    if(!connected){XMObservedSonitusAccessory=nil;self.modeReadNeeded=YES;self.caseNeeded=YES;if([self.snapshot[@"mode"] integerValue]!=XM_CONNECTING)self.snapshot[@"mode"]=@(XM_DISCONNECTED);self.snapshot[@"modeConfirmed"]=@NO;if(self.session)[self close:2];}
    else if(!before||[self.snapshot[@"mode"] integerValue]==XM_DISCONNECTED||[self.snapshot[@"mode"] integerValue]==XM_CONNECTING){self.snapshot[@"mode"]=@(XM_MODE_UNKNOWN);self.snapshot[@"modeConfirmed"]=@NO;self.modeReadNeeded=YES;self.caseNeeded=YES;}
    [self publish];
    if(before!=connected){[self reconfigureTimer];if(connected&&[XMSettings()[@"EnableProbe"] boolValue])dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{[self refresh];});}
}
-(void)flush{
    NSOutputStream *stream=self.session.outputStream;
    while(stream.hasSpaceAvailable&&self.outbox.length){
        NSInteger n=[stream write:self.outbox.bytes maxLength:self.outbox.length];
        if(n<0){[self close:3];return;}if(n==0)return;
        [self.outbox replaceBytesInRange:NSMakeRange(0,(NSUInteger)n) withBytes:NULL length:0];
    }
}
-(void)enqueueType:(uint8_t)type seq:(uint8_t)seq payload:(NSData *)data{
    uint8_t bytes[XM_MAX_FRAME];
    size_t n=xm_encode(type,seq,data.bytes,data.length,bytes,sizeof bytes);if(!n){[self close:4];return;}
    [self.outbox appendBytes:bytes length:n];self.snapshot[@"tx"]=@([self.snapshot[@"tx"] integerValue]+1);[self flush];
}
-(void)queryBytes:(const uint8_t *)p length:(NSUInteger)n{[self.queries addObject:[NSData dataWithBytes:p length:n]];}
-(void)refresh{
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self refresh];});return;}if(self.session)return;
    self.batteryOnly=NO;self.caseNeeded=YES;
    [self startProbe];
}
-(void)refreshBatteryOnly{if(self.session)return;self.batteryOnly=YES;self.caseNeeded=NO;[self startProbe];}
-(void)startProbe{
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self startProbe];});return;}
    NSDictionary *p=XMSettings();if(![p[@"Enabled"] boolValue]||![p[@"EnableProbe"] boolValue]){XMRecord(@"broker",@"probe-disabled",1);return;}
    if(self.session){XMRecord(@"broker",@"probe-already-open",1);return;}
    XMConnectionDiagnostic();EAAccessory *a=XMAccessory();if(!a){[self refreshConnection];XMRecord(@"broker",@"sony-data-channel-unavailable",1);return;}
    if(!XMSonitusIdle()){XMRecord(@"broker",@"sonitus-session-not-proven-idle",1);return;}
    NSString *proto=[a.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link2"]?@"jp.co.sony.songpal.mdr.link2":@"jp.co.sony.songpal.mdr.link";
    self.protocolSet=[proto hasSuffix:@"2"]?2:1;
    EASession *session=[[EASession alloc] initWithAccessory:a forProtocol:proto];
    if(!session||!session.inputStream||!session.outputStream){XMRecord(@"broker",@"session-unavailable",1);return;}
    self.accessory=a;self.session=session;self.started=[NSDate date];self.seq=0;xm_decoder zero={0};self.decoder=zero;
    self.snapshot[@"protocolSet"]=@(self.protocolSet);self.snapshot[@"sessionCount"]=@([self.snapshot[@"sessionCount"] integerValue]+1);
    self.outbox=[NSMutableData data];self.queries=[NSMutableArray array];self.current=nil;
    self.snapshot[@"connected"]=@YES;XMRecord(@"broker",@"opened-protocol",self.protocolSet);
    uint8_t init[]={0,0},cap[]={6,0};[self queryBytes:init length:2];[self queryBytes:cap length:2];
    for(NSStream *s in @[session.inputStream,session.outputStream]){s.delegate=self;[s scheduleInRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];[s open];}
    NSUInteger t=++self.ticket;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,12*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self.session==session&&self.ticket>=t)[self close:5];});
    [self advance];
}
-(void)advance{
    if(!self.session)return;
    if(self.current&&!(self.ack&&self.reply))return;
    if(!self.queries.count){[self close:0];return;}
    self.current=self.queries.firstObject;[self.queries removeObjectAtIndex:0];self.ack=self.reply=NO;
    NSUInteger t=++self.ticket;[self enqueueType:XM_DATA1 seq:self.seq payload:self.current];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1800*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(self.session&&self.ticket==t){self.snapshot[@"timeouts"]=@([self.snapshot[@"timeouts"] integerValue]+1);XMRecord(@"broker",@"response-timeout",((const uint8_t *)self.current.bytes)[0]);[self close:6];}
    });
}
-(void)consume:(const xm_frame *)f{
    if(!self.session)return;
    self.snapshot[@"rx"]=@([self.snapshot[@"rx"] integerValue]+1);
    if(f->type==XM_ACK){if(f->seq==(self.seq^1)){self.ack=YES;if(self.reply){self.seq=f->seq;[self advance];}}return;}
    [self enqueueType:XM_ACK seq:(uint8_t)(f->seq^1) payload:[NSData data]];
    if(!self.session||!f->length)return;
    XMRecord(@"broker",@"response-command",f->data[0]);XMRecord(@"broker",@"response-length",f->length);
    // Only known numeric battery/mode fields; never log device model/firmware/identifiers or opaque frames.
    if(f->length>=2&&f->length<=12&&
       (f->data[0]==0x67||f->data[0]==0x69||f->data[0]==0x11||f->data[0]==0x13||f->data[0]==0x23||f->data[0]==0x25)){
        for(size_t i=1;i<f->length;i++)XMRecord(@"broker",[NSString stringWithFormat:@"reply-field-%u-%lu",f->data[0],(unsigned long)i],f->data[i]);
    }
    const uint8_t *q=self.current.bytes;if(!q||self.current.length!=2)return;
    if(q[0]==0&&f->data[0]==1&&f->length>=2){self.reply=YES;}
    if(q[0]==6&&f->data[0]==7&&f->length>=3){
        NSUInteger count=f->data[2],step=self.protocolSet==2?2:1;
        if(count<=(f->length-3)/step){
            BOOL lr=NO,cs=NO,lrThreshold=NO,csThreshold=NO;uint8_t nc=0;
            for(NSUInteger i=0;i<count;i++){
                uint8_t idv=f->data[3+i*step];XMRecord(@"broker",@"capability",idv);
                if(self.protocolSet==1){lr|=idv==0x15;cs|=idv==0x18;if(idv==0x62)nc=2;}
                else{lr|=idv==0x21;cs|=idv==0x22;lrThreshold|=idv==0x29;csThreshold|=idv==0x2a;if(idv==0x68)nc=0x15;else if(idv==0x6a)nc=0x16;else if(idv==0x6b)nc=0x17;}
            }
            uint8_t cmd=self.protocolSet==1?0x10:0x22;
            if(lr||lrThreshold){uint8_t a[]={cmd,lr?1:9};[self queryBytes:a length:2];}
            if((!self.batteryOnly||self.caseNeeded)&&(cs||csThreshold)){uint8_t a[]={cmd,cs?2:10};[self queryBytes:a length:2];}
            if(nc&&(!self.batteryOnly||self.modeReadNeeded)){uint8_t a[]={0x66,nc};[self queryBytes:a length:2];}
            self.reply=YES;
        }
    }
    xm_bat_result b={0};
    if(xm_parse_battery(f,self.protocolSet,&b)){
        NSDate *now=[NSDate date];
        if((b.mask&XM_LEFT)&&b.left.status==XM_BAT_VALUE){self.snapshot[@"left"]=@(b.left.level);self.snapshot[@"leftTime"]=now;}
        if((b.mask&XM_RIGHT)&&b.right.status==XM_BAT_VALUE){self.snapshot[@"right"]=@(b.right.level);self.snapshot[@"rightTime"]=now;}
        if((b.mask&XM_CASE)&&b.case_battery.status==XM_BAT_VALUE){self.caseNeeded=NO;self.snapshot[@"case"]=@(b.case_battery.level);self.snapshot[@"caseTime"]=now;}
        [self publish];
    }
    if((q[0]==0x10||q[0]==0x22)&&f->length>=2&&f->data[1]==q[1]&&f->data[0]==(q[0]==0x10?0x11:0x23))self.reply=YES;
    if(f->length>=4&&(f->data[0]==0x67||f->data[0]==0x69)){
        xm_mode m=XM_MODE_UNKNOWN;
        if(self.protocolSet==1&&f->data[1]==2&&f->length==8){
            if(f->data[2]==0)m=XM_OFF;else if(f->data[2]==1){
                if(f->data[3]==2){m=f->data[4]==2?XM_NC:f->data[4]==1?XM_WIND:f->data[4]==0?XM_TRANSPARENCY:XM_MODE_UNKNOWN;}
                else if(f->data[3]==0)m=f->data[4]==1?XM_NC:f->data[4]==0?XM_TRANSPARENCY:XM_MODE_UNKNOWN;
            }
        }else if(self.protocolSet==2&&(f->data[1]==0x15||f->data[1]==0x16||f->data[1]==0x17)&&(f->length==7||f->length==8)){
            if(f->data[3]==0)m=XM_OFF;else if(f->data[3]==1&&f->data[4]==1)m=XM_TRANSPARENCY;else if(f->data[3]==1&&f->data[4]==0)m=(f->data[1]==0x16&&f->length==8&&f->data[5]==1)?XM_WIND:XM_NC;
        }
        if(m!=XM_MODE_UNKNOWN){self.modeReadNeeded=NO;self.snapshot[@"mode"]=@(m);self.snapshot[@"modeConfirmed"]=@YES;[self publish];}
        if(q[0]==0x66&&f->data[0]==0x67&&f->data[1]==q[1])self.reply=YES;
    }
    if(self.ack&&self.reply){self.seq^=1;[self advance];}
}
-(void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e{
    if(!self.session)return;
    if(e==NSStreamEventHasSpaceAvailable)[self flush];
    else if(e==NSStreamEventHasBytesAvailable){uint8_t data[128];while(self.session&&((NSInputStream *)s).hasBytesAvailable){
        NSInteger n=[(NSInputStream *)s read:data maxLength:sizeof data];if(n<0){[self close:7];break;}if(n==0)break;
        for(NSInteger i=0;i<n&&self.session;i++){xm_frame frame;xm_decoder decoder=self.decoder;xm_decode_result v=xm_decode_byte(&decoder,data[i],&frame);self.decoder=decoder;if(v==XM_FRAME)[self consume:&frame];else if(v==XM_INVALID)XMRecord(@"broker",@"invalid-frame",1);}
    }}else if(e==NSStreamEventErrorOccurred||e==NSStreamEventEndEncountered)[self close:8];
}
-(void)close:(NSInteger)reason{
    if(!self.session)return;EASession *s=self.session;self.session=nil;++self.ticket;
    for(NSStream *stream in @[s.inputStream,s.outputStream]){stream.delegate=nil;[stream close];[stream removeFromRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];}
    long long ms=(long long)(-[self.started timeIntervalSinceNow]*1000.0);self.snapshot[@"sessionMilliseconds"]=@([self.snapshot[@"sessionMilliseconds"] longLongValue]+MAX(0,ms));
    self.snapshot[@"lastError"]=@(reason);self.current=nil;self.outbox=nil;self.queries=nil;self.accessory=nil;XMRecord(@"broker",@"session-close",reason);[self publish];
}
-(void)tap{
    if(![XMSettings()[@"CCEnabled"] boolValue]||![XMSettings()[@"Enabled"] boolValue])return;
    if(self.session){NSInteger m=[self.snapshot[@"mode"] integerValue];if(m==XM_NC||m==XM_WIND||m==XM_OFF||m==XM_TRANSPARENCY)[self close:9];else return;}
    [self refreshConnection];xm_action a=xm_short_press((xm_mode)[self.snapshot[@"mode"] integerValue],false,false);
    if(a==XM_ACT_CONNECT){
      id mgr=XMObjectCall(NSClassFromString(@"BluetoothManager"),NSSelectorFromString(@"sharedInstance"));
      id target=XMBTTargetDevice(NO);(void)mgr;SEL sel=NSSelectorFromString(@"connect");NSMethodSignature *sig=[target methodSignatureForSelector:sel];
      if(target&&sig.numberOfArguments==2){@try{NSInvocation *i=[NSInvocation invocationWithMethodSignature:sig];i.target=target;i.selector=sel;[i invoke];self.snapshot[@"mode"]=@(XM_CONNECTING);[self publish];XMRecord(@"broker",@"connect-requested",1);
       dispatch_after(dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC),dispatch_get_main_queue(),^{if([self.snapshot[@"mode"] integerValue]==XM_CONNECTING)self.snapshot[@"mode"]=@(XM_DISCONNECTED);[self refreshConnection];});}@catch(__unused NSException *ex){XMRecord(@"broker",@"connect-exception",1);}}
      else XMRecord(@"broker",@"connect-selector-or-target-missing",1);
    }else if(a==XM_ACT_READ)[self refresh];
    else if(a==XM_ACT_NC)[self select:@(XM_NC)];
    else if(a==XM_ACT_TRANSPARENCY)[self select:@(XM_TRANSPARENCY)];
}
-(void)select:(NSNumber *)n{
    if(!XMAccessory()||![XMSettings()[@"Enabled"] boolValue]||![XMSettings()[@"CCEnabled"] boolValue])return;
    if(self.session)[self close:9];
    if(![XMSettings()[@"EnableProbe"] boolValue])return;
    NSInteger m=n.integerValue;NSString *value=nil;
    if(m==XM_NC)value=@"AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation";
    else if(m==XM_TRANSPARENCY)value=@"AVOutputDeviceBluetoothListeningModeAudioTransparency";
    else if(m==XM_OFF)value=@"AVOutputDeviceBluetoothListeningModeNormal";
    if(!value){XMRecord(@"broker",@"wind-write-capability-unverified",m);return;}
    if(NSProcessInfo.processInfo.systemUptime-self.lastWrite<0.5)return;
    id route=XMRoute(),direct=XMDirectController();EAAccessory *accessory=XMAccessory();
    SEL sel=NSSelectorFromString(@"setCurrentBluetoothListeningMode:error:");
    NSMethodSignature *sig=[route methodSignatureForSelector:sel];
    BOOL routeSafe=route&&sig&&sig.numberOfArguments==4&&sig.methodReturnLength==1&&
      (sig.methodReturnType[0]=='B'||sig.methodReturnType[0]=='c')&&[sig getArgumentTypeAtIndex:2][0]=='@'&&[sig getArgumentTypeAtIndex:3][0]=='^'&&
      [XMArray(XMObjectCall(route,NSSelectorFromString(@"availableBluetoothListeningModes"))) containsObject:value];
    if(!accessory||(!routeSafe&&!direct)){XMRecord(@"broker",@"route-setter-unavailable",1);return;}
    if(!XMSonitusIdle()&&(self.lastWrite==0||NSProcessInfo.processInfo.systemUptime-self.lastWrite>12)){XMRecord(@"broker",@"sonitus-busy",1);return;}
    self.lastWrite=NSProcessInfo.processInfo.systemUptime;
    BOOL accepted=NO;
    @try{
        if(routeSafe){NSError *__autoreleasing error=nil;accepted=((BOOL(*)(id,SEL,id,NSError *__autoreleasing *))objc_msgSend)(route,sel,value,&error);XMRecord(@"broker",@"sonitus-av-route",1);}
        else{
            // The same SonyController entry point Sonitus itself uses, with existing preferences and verified XM4 accessory.
            BOOL v2=[accessory.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link2"];
            SEL cmd=NSSelectorFromString(@"setCurrentBluetoothListeningMode:forAccessory:v2:withPreferences:");
            ((void(*)(id,SEL,id,id,BOOL,id))objc_msgSend)(direct,cmd,value,accessory,v2,XMSonitusPreferences());accepted=YES;XMRecord(@"broker",@"sonitus-direct-route",1);
        }
    }@catch(__unused NSException *ex){}
    XMRecord(@"broker",@"sonitus-mode-request",m);XMRecord(@"broker",@"sonitus-mode-accepted",accepted);
    if(accepted){self.snapshot[@"mode"]=@(m);self.snapshot[@"modeConfirmed"]=@NO;self.modeReadNeeded=YES;[self publish];
      UISelectionFeedbackGenerator *g=[UISelectionFeedbackGenerator new];[g selectionChanged];[self refreshModeAfterWrite:++self.writeGeneration attempt:0];}
    else {self.modeReadNeeded=YES;self.snapshot[@"modeConfirmed"]=@NO;[self publish];[self refreshModeAfterWrite:++self.writeGeneration attempt:0];}
 }
-(void)refreshModeAfterWrite:(NSUInteger)generation attempt:(NSUInteger)attempt{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(attempt?3:11)*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(generation!=self.writeGeneration||!XMAccessory()||![XMSettings()[@"EnableProbe"] boolValue])return;
        if(!XMSonitusIdle()){if(attempt<2)[self refreshModeAfterWrite:generation attempt:attempt+1];else XMRecord(@"broker",@"mode-readback-busy",1);return;}
        self.batteryOnly=YES;self.caseNeeded=NO;self.modeReadNeeded=YES;[self startProbe];
    });
}
-(void)reconfigureTimer{
    if(self.batteryTimer){dispatch_source_cancel(self.batteryTimer);self.batteryTimer=nil;}
    NSDictionary *p=XMSettings();NSUInteger mins=[p[@"IntervalMinutes"] unsignedIntegerValue];
    if(![p[@"Enabled"] boolValue]||![p[@"EnableProbe"] boolValue]||!mins||!XMConnectedTarget())return;
    self.batteryTimer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());if(!self.batteryTimer)return;
    dispatch_source_set_timer(self.batteryTimer,dispatch_time(DISPATCH_TIME_NOW,mins*60*NSEC_PER_SEC),mins*60*NSEC_PER_SEC,10*NSEC_PER_SEC);
    __weak XMControlBroker *weakSelf=self;
    dispatch_source_set_event_handler(self.batteryTimer,^{XMControlBroker *b=weakSelf;if(!b||!XMConnectedTarget()){[b reconfigureTimer];return;}if(!b.session)[b refreshBatteryOnly];});dispatch_resume(self.batteryTimer);
}
@end
// Observe the accessory passed to the actual working Sonitus controller, without changing its settings.
static void (*XMOriginalSonyMode)(id,SEL,id,EAAccessory *,BOOL,id);
static void XMObserveSonyMode(id self,SEL sel,id mode,EAAccessory *ac,BOOL v2,id preferences){
    id name=XMPreference(preferences,@"HeadphonesName");NSString *btName=XMString(XMSafeValue(XMBTTargetDevice(YES),@"name"));
    BOOL match=XMSonyAccessory(ac)&&(XMName(name)||XMName(ac.name)||XMName(ac.modelNumber)||(btName.length&&[btName isEqual:name]));
    if(match){
       XMObservedSonitusAccessory=ac;XMRecord(@"detect",@"observed-native-sonitus-accessory",1);
       XMControlBroker *b=XMControlBroker.shared;if(NSThread.isMainThread&&b.session)[b close:10];
    }
    XMOriginalSonyMode(self,sel,mode,ac,v2,preferences);
    if(match)dispatch_async(dispatch_get_main_queue(),^{[XMControlBroker.shared refreshConnection];});
}
static void XMInstallSonitusObserver(void){
    Class c=NSClassFromString(@"SonyController");SEL sel=NSSelectorFromString(@"setCurrentBluetoothListeningMode:forAccessory:v2:withPreferences:");
    Method method=class_getInstanceMethod(c,sel);if(!method||XMOriginalSonyMode)return;
    NSMethodSignature *sig=[NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    if(!sig||sig.numberOfArguments!=6||sig.methodReturnType[0]!='v'||[sig getArgumentTypeAtIndex:2][0]!='@'||[sig getArgumentTypeAtIndex:3][0]!='@'||!([sig getArgumentTypeAtIndex:4][0]=='B'||[sig getArgumentTypeAtIndex:4][0]=='c')||[sig getArgumentTypeAtIndex:5][0]!='@')return;
    XMOriginalSonyMode=(void(*)(id,SEL,id,EAAccessory *,BOOL,id))method_setImplementation(method,(IMP)XMObserveSonyMode);
    XMRecord(@"detect",@"sonitus-observer-installed",1);
}
// Widget display only, using the iOS 16.0 BCBatteryDevice runtime surface;
// no change is made to the source list or its existing device objects.
@interface NSObject (XMBatterySurface)
+(id)batteryDeviceWithIdentifier:(id)i vendor:(NSInteger)v productIdentifier:(NSInteger)p parts:(NSUInteger)parts matchIdentifier:(id)m;
-(NSInteger)vendor;-(NSInteger)productIdentifier;-(NSUInteger)accessoryCategory;-(NSInteger)transportType;
-(void)setName:(NSString *)v;-(void)setPercentCharge:(NSInteger)v;-(void)setConnected:(BOOL)v;
-(void)setAccessoryCategory:(NSUInteger)v;-(void)setTransportType:(NSInteger)v;
-(void)setApproximatesPercentCharge:(BOOL)v;
@end
static id (*XMOriginalDevices)(id,SEL);
static id XMDisplayDevice(id base,NSString *suffix,NSNumber *charge,BOOL stale){
    if(![charge isKindOfClass:NSNumber.class]||charge.integerValue<0||charge.integerValue>100)return nil;
    Class c=NSClassFromString(@"BCBatteryDevice");
    SEL f=@selector(batteryDeviceWithIdentifier:vendor:productIdentifier:parts:matchIdentifier:);
    NSMethodSignature *sig=[c methodSignatureForSelector:f];
    if(!sig||sig.numberOfArguments!=7||sig.methodReturnType[0]!='@'||![base respondsToSelector:@selector(vendor)]||![base respondsToSelector:@selector(productIdentifier)])return nil;
    @try{
        NSString *key=[@"com.rufwao.xmcontrol.display." stringByAppendingString:suffix];
        id item=[c batteryDeviceWithIdentifier:key vendor:[base vendor] productIdentifier:[base productIdentifier] parts:0 matchIdentifier:key];
        if(!item||item==base||![item respondsToSelector:@selector(setName:)]||![item respondsToSelector:@selector(setPercentCharge:)]||![item respondsToSelector:@selector(setConnected:)])return nil;
        [item setName:[NSString stringWithFormat:@"XM4 %@%@",suffix,stale?@"*":@""]];[item setPercentCharge:charge.integerValue];[item setConnected:YES];
        if([item respondsToSelector:@selector(setAccessoryCategory:)]&&[base respondsToSelector:@selector(accessoryCategory)])[item setAccessoryCategory:[base accessoryCategory]];
        if([item respondsToSelector:@selector(setTransportType:)]&&[base respondsToSelector:@selector(transportType)])[item setTransportType:[base transportType]];
        if(stale&&[item respondsToSelector:@selector(setApproximatesPercentCharge:)])[item setApproximatesPercentCharge:YES];
        return item;
    }@catch(__unused NSException *e){return nil;}
}
static void XMWidgetSignal(uint32_t flags){
    XMSignal(XM_WIDGET_DIAG,flags);
    static uint32_t last=0;static NSTimeInterval at=0;NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    if(last==flags&&now-at<60)return;last=flags;at=now;
    // Fallback if the extension sandbox denies the Darwin state write.
    NSString *dir=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/XMControl"];
    NSFileManager *fm=NSFileManager.defaultManager;[fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [@{@"flags":@(flags),@"time":[NSDate date]} writeToFile:[dir stringByAppendingPathComponent:@"widget-probe.plist"] atomically:YES];
}
static id XMWidgetDevices(id self,SEL selector){
    id original=XMOriginalDevices(self,selector);
    NSDictionary *p=XMSettings();NSDictionary *s=XMReadSnapshot();uint32_t flags=1|2|8|32;
    if(s)flags|=16;
    if(![original isKindOfClass:NSArray.class]||![s[@"masterEnabled"] boolValue]||![s[@"widgetEnabled"] boolValue]||![s[@"probeEnabled"] boolValue]||![s[@"connected"] boolValue]){XMWidgetSignal(flags);return original;}(void)p;
    NSArray *old=original;id target=nil;NSUInteger count=0;
    for(id d in old){if(XMName(XMObjectCall(d,NSSelectorFromString(@"name")))){target=d;count++;}}
    if(count!=1){XMWidgetSignal(flags);return original;}flags|=64;
    NSMutableArray *items=[NSMutableArray array];NSArray *keys=@[@"left",@"right",@"case"];NSArray *labels=@[@"L",@"R",@"Case"];
    for(NSUInteger i=0;i<keys.count;i++){
        NSString *key=keys[i];NSDate *time=s[[key stringByAppendingString:@"Time"]];BOOL stale=![time isKindOfClass:NSDate.class]||-[time timeIntervalSinceNow]>1800;
        id d=XMDisplayDevice(target,labels[i],s[key],stale);
        if(!d&&i<2){XMWidgetSignal(flags);return original;}if(d)[items addObject:d];
    }
    if(items.count<2){XMWidgetSignal(flags);return original;}
    NSMutableArray *out=[old mutableCopy];NSUInteger index=[out indexOfObjectIdenticalTo:target];if(index==NSNotFound)return original;
    [out replaceObjectsInRange:NSMakeRange(index,1) withObjectsFromArray:items];flags|=128|((uint32_t)items.count<<16);XMWidgetSignal(flags);
    return [out copy];
}
static void XMProbeWidget(void){
    // Never hook BatteryCenter outside a tightly scoped Batteries extension process.
    dlopen("/System/Library/PrivateFrameworks/BatteryCenter.framework/BatteryCenter",RTLD_LAZY);
    uint32_t flags=1;
    Class c=NSClassFromString(@"BCBatteryDeviceController");if(c)flags|=2;
    if(class_getClassMethod(c,NSSelectorFromString(@"sharedInstance")))flags|=4;
    SEL sel=NSSelectorFromString(@"connectedDevices");
    Method method=class_getInstanceMethod(c,sel);
    if(method){flags|=8;char *r=method_copyReturnType(method);if(r&&r[0]=='@'&&method_getNumberOfArguments(method)==2&&!XMOriginalDevices){XMOriginalDevices=(id(*)(id,SEL))method_setImplementation(method,(IMP)XMWidgetDevices);}if(r)free(r);}
    if(XMReadSnapshot())flags|=16;
    XMWidgetSignal(flags);
}
__attribute__((constructor)) static void XMInitialize(void){
    NSString *p=NSProcessInfo.processInfo.processName;
    if([p isEqualToString:@"SpringBoard"]){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager",RTLD_LAZY);
            dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation",RTLD_LAZY);
            uint32_t flags=1;if(NSClassFromString(@"SonyController"))flags|=2;
            if(NSClassFromString(@"SessionController"))flags|=4;if(NSClassFromString(@"BluetoothManager"))flags|=8;
            if(NSClassFromString(@"AVOutputDevice"))flags|=16;
            XMSignal(XM_SB_DIAG,flags);XMRecord(@"broker",@"probe-flags",flags);
            XMInstallSonitusObserver();XMControlBroker *b=XMControlBroker.shared;[b refreshConnection];XMConnectionDiagnostic();
            [EAAccessoryManager.sharedAccessoryManager registerForLocalNotifications];
            [[NSNotificationCenter defaultCenter] addObserverForName:EAAccessoryDidConnectNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){[b refreshConnection];}];
            [[NSNotificationCenter defaultCenter] addObserverForName:EAAccessoryDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){[b refreshConnection];}];
            for(NSString *n in @[@"BluetoothDeviceConnectSuccessNotification",@"BluetoothDeviceDisconnectSuccessNotification"]) [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *event){[b refreshConnection];}];
            static int token,settingsToken;notify_register_dispatch(XM_REFRESH_REQUEST,&token,dispatch_get_main_queue(),^(__unused int t){[b refresh];});
            notify_register_dispatch(XM_PREF_CHANGED,&settingsToken,dispatch_get_main_queue(),^(__unused int t){[b reconfigureTimer];[b refreshConnection];});
        });
    }else if([p isEqualToString:@"BatteriesWidgetExtension"]||[p isEqualToString:@"BatteriesAvocadoWidgetExtension"]||[@[@"com.apple.Batteries.BatteriesWidgetExtension",@"com.apple.Batteries.BatteriesAvocadoWidgetExtension"] containsObject:NSBundle.mainBundle.bundleIdentifier?:@""]){
        dispatch_async(dispatch_get_main_queue(),^{XMProbeWidget();});
    }
}
