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
static BOOL XMName(id o){return [o isKindOfClass:NSString.class]&&[o isEqualToString:@"WF-1000XM4"];}
static EAAccessory *XMAccessory(void){
    NSMutableArray *matches=[NSMutableArray array];
    for(EAAccessory *a in EAAccessoryManager.sharedAccessoryManager.connectedAccessories)
      if(a.connected&&XMName(a.name)&&([a.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link2"]||[a.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link"]))[matches addObject:a];
    return matches.count==1?matches.firstObject:nil;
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
@end
@implementation XMControlBroker
+(instancetype)shared{static XMControlBroker *b;static dispatch_once_t once;dispatch_once(&once,^{b=[self new];b.snapshot=[@{@"schema":@1,@"generation":@0,@"mode":@(XM_MODE_UNKNOWN),@"modeConfirmed":@NO,@"sessionCount":@0,@"sessionMilliseconds":@0,@"tx":@0,@"rx":@0,@"timeouts":@0} mutableCopy];});return b;}
-(void)publish{
    self.snapshot[@"timestamp"]=[NSDate date];self.snapshot[@"generation"]=@([self.snapshot[@"generation"] unsignedLongLongValue]+1);
    XMWriteSnapshot([self.snapshot copy]);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"XMControlStateUpdated" object:nil];
}
-(void)refreshConnection{
    BOOL connected=XMAccessory()!=nil;BOOL before=[self.snapshot[@"connected"] boolValue];
    self.snapshot[@"connected"]=@(connected);
    if(!connected){if([self.snapshot[@"mode"] integerValue]!=XM_CONNECTING)self.snapshot[@"mode"]=@(XM_DISCONNECTED);self.snapshot[@"modeConfirmed"]=@NO;if(self.session)[self close:2];}
    else if(!before||[self.snapshot[@"mode"] integerValue]==XM_DISCONNECTED){self.snapshot[@"mode"]=@(XM_MODE_UNKNOWN);self.snapshot[@"modeConfirmed"]=@NO;}
    [self publish];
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
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self refresh];});return;}
    NSDictionary *p=XMSettings();if(![p[@"Enabled"] boolValue]||![p[@"EnableProbe"] boolValue]){XMRecord(@"broker",@"probe-disabled",1);return;}
    if(self.session){XMRecord(@"broker",@"probe-already-open",1);return;}
    EAAccessory *a=XMAccessory();if(!a){[self refreshConnection];XMRecord(@"broker",@"target-not-connected",1);return;}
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
            if(cs||csThreshold){uint8_t a[]={cmd,cs?2:10};[self queryBytes:a length:2];}
            if(nc){uint8_t a[]={0x66,nc};[self queryBytes:a length:2];}
            self.reply=YES;
        }
    }
    xm_bat_result b={0};
    if(xm_parse_battery(f,self.protocolSet,&b)){
        NSDate *now=[NSDate date];
        if((b.mask&XM_LEFT)&&b.left.status==XM_BAT_VALUE){self.snapshot[@"left"]=@(b.left.level);self.snapshot[@"leftTime"]=now;}
        if((b.mask&XM_RIGHT)&&b.right.status==XM_BAT_VALUE){self.snapshot[@"right"]=@(b.right.level);self.snapshot[@"rightTime"]=now;}
        if((b.mask&XM_CASE)&&b.case_battery.status==XM_BAT_VALUE){self.snapshot[@"case"]=@(b.case_battery.level);self.snapshot[@"caseTime"]=now;}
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
        if(m!=XM_MODE_UNKNOWN){self.snapshot[@"mode"]=@(m);self.snapshot[@"modeConfirmed"]=@YES;[self publish];}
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
    if(self.session)return;
    [self refreshConnection];xm_action a=xm_short_press((xm_mode)[self.snapshot[@"mode"] integerValue],false,false);
    if(a==XM_ACT_CONNECT){
      id mgr=XMObjectCall(NSClassFromString(@"BluetoothManager"),NSSelectorFromString(@"sharedInstance"));
      NSMutableArray *matches=[NSMutableArray array];
      for(id d in XMArray(XMObjectCall(mgr,NSSelectorFromString(@"pairedDevices"))))if(XMName(XMObjectCall(d,NSSelectorFromString(@"name"))))[matches addObject:d];
      id target=matches.count==1?matches.firstObject:nil;SEL sel=NSSelectorFromString(@"connect");NSMethodSignature *sig=[target methodSignatureForSelector:sel];
      if(target&&sig.numberOfArguments==2){@try{NSInvocation *i=[NSInvocation invocationWithMethodSignature:sig];i.target=target;i.selector=sel;[i invoke];self.snapshot[@"mode"]=@(XM_CONNECTING);[self publish];XMRecord(@"broker",@"connect-requested",1);
       dispatch_after(dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC),dispatch_get_main_queue(),^{if([self.snapshot[@"mode"] integerValue]==XM_CONNECTING)self.snapshot[@"mode"]=@(XM_DISCONNECTED);[self refreshConnection];});}@catch(__unused NSException *ex){XMRecord(@"broker",@"connect-exception",1);}}
      else XMRecord(@"broker",@"connect-selector-or-target-missing",1);
    }else if(a==XM_ACT_READ)[self refresh];
    else if(a==XM_ACT_NC)[self select:@(XM_NC)];
    else if(a==XM_ACT_TRANSPARENCY)[self select:@(XM_TRANSPARENCY)];
}
-(void)select:(NSNumber *)n{
    if(self.session||!XMAccessory()||![XMSettings()[@"Enabled"] boolValue]||![XMSettings()[@"CCEnabled"] boolValue])return;
    // Initial device PoC does not guess a private setter/route or write unvalidated Sony mode packets.
    // Read-only capability and state checks must be completed before enabling this path.
    XMRecord(@"broker",@"mode-write-not-enabled",n.integerValue);
}
@end
static void XMProbeWidget(void){
    // Observe only: no synthetic devices or global battery mutations in initial build.
    dlopen("/System/Library/PrivateFrameworks/BatteryCenter.framework/BatteryCenter",RTLD_LAZY);
    uint32_t flags=1;
    Class c=NSClassFromString(@"BCBatteryDeviceController");if(c)flags|=2;
    if(class_getClassMethod(c,NSSelectorFromString(@"sharedInstance")))flags|=4;
    if(class_getInstanceMethod(c,NSSelectorFromString(@"connectedDevices")))flags|=8;
    if(XMReadSnapshot())flags|=16;
    XMSignal(XM_WIDGET_DIAG,flags);
}
__attribute__((constructor)) static void XMInitialize(void){
    NSString *p=NSProcessInfo.processInfo.processName;
    if([p isEqualToString:@"SpringBoard"]){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager",RTLD_LAZY);
            uint32_t flags=1;if(NSClassFromString(@"SonyController"))flags|=2;
            if(NSClassFromString(@"SessionController"))flags|=4;if(NSClassFromString(@"BluetoothManager"))flags|=8;
            if(NSClassFromString(@"AVOutputDevice"))flags|=16;
            XMSignal(XM_SB_DIAG,flags);XMRecord(@"broker",@"probe-flags",flags);
            XMControlBroker *b=XMControlBroker.shared;[b refreshConnection];
            [EAAccessoryManager.sharedAccessoryManager registerForLocalNotifications];
            [[NSNotificationCenter defaultCenter] addObserverForName:EAAccessoryDidConnectNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){[b refreshConnection];}];
            [[NSNotificationCenter defaultCenter] addObserverForName:EAAccessoryDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *n){[b refreshConnection];}];
            static int token;notify_register_dispatch(XM_REFRESH_REQUEST,&token,dispatch_get_main_queue(),^(__unused int t){[b refresh];});
        });
    }else if([p isEqualToString:@"BatteriesWidgetExtension"]||[p isEqualToString:@"BatteriesAvocadoWidgetExtension"]){
        dispatch_async(dispatch_get_main_queue(),^{XMProbeWidget();});
    }
}
