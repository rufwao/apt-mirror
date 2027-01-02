#import <UIKit/UIKit.h>
#import <ExternalAccessory/ExternalAccessory.h>
#import <string.h>
#import "../core/xm_link.h"
static NSString *const XMProtocol=@"jp.co.sony.songpal.mdr.link2";
static NSString *XMLogPath(void){
    NSString *base=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    if(!base.length)return nil;
    NSString *dir=[base stringByAppendingPathComponent:@"XMControlLink"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"diagnostic.txt"];
}
static BOOL XMModel(id value){
    if(![value isKindOfClass:NSString.class])return NO;
    NSString *n=[[[value uppercaseString] componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@""];
    return [n isEqualToString:@"WF1000XM4"]||[n isEqualToString:@"LEWF1000XM4"];
}
static NSString *XMBatteryText(int value){return value<0?@"--":[NSString stringWithFormat:@"%d%%",value];}
static NSString *XMModeText(int value){
    switch(value){case XM_NC:return @"NC";case XM_TRANSPARENCY:return @"外音取り込み";case XM_OFF:return @"OFF";default:return @"未確認";}
}
@interface XMLinkView : UIViewController <NSStreamDelegate>{
    xm_link _link;
    xm_decoder _decoder;
}
@property(nonatomic,strong) UILabel *stateLabel;
@property(nonatomic,strong) UILabel *batteryLabel;
@property(nonatomic,strong) UITextView *logView;
@property(nonatomic,strong) UIButton *startButton;
@property(nonatomic,strong) UIButton *pickerButton;
@property(nonatomic,strong) UIButton *stopButton;
@property(nonatomic,strong) UIButton *shareButton;
@property(nonatomic,strong) NSMutableString *log;
@property(nonatomic,strong) EASession *session;
@property(nonatomic,strong) EAAccessory *accessory;
@property(nonatomic,strong) NSMutableData *outbox;
@property(nonatomic,strong) NSTimer *watchTimer;
@property(nonatomic) NSUInteger ticket;
@property(nonatomic) BOOL busy,finishing,inputOpen,outputOpen,registered,started;
@property(nonatomic) NSTimeInterval deadline;
@property(nonatomic) NSInteger lastEACount,lastTargetCount;
@end
@implementation XMLinkView
-(UIButton *)button:(NSString *)title action:(SEL)action{
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];UIButtonConfiguration *c=UIButtonConfiguration.filledButtonConfiguration;
    c.title=title;c.cornerStyle=UIButtonConfigurationCornerStyleMedium;c.buttonSize=UIButtonConfigurationSizeLarge;
    b.configuration=c;[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];return b;
}
-(void)viewDidLoad{
    [super viewDidLoad];self.view.backgroundColor=UIColor.systemBackgroundColor;self.title=@"XMControl Link";
    xm_link_init(&_link);
    NSString *path=XMLogPath();NSString *prev=path?[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]:nil;
    self.log=prev?[prev mutableCopy]:[NSMutableString stringWithFormat:@"XMControl Link beta6 / iOS %@\n",UIDevice.currentDevice.systemVersion];
    UIStackView *v=[UIStackView new];v.axis=UILayoutConstraintAxisVertical;v.spacing=10;v.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:v];UILayoutGuide *g=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],[v.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12],[v.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],[v.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16]]];
    UILabel *title=[UILabel new];title.text=@"WF-1000XM4 通信テスト";title.font=[UIFont systemFontOfSize:23 weight:UIFontWeightSemibold];[v addArrangedSubview:title];
    self.stateLabel=[UILabel new];self.stateLabel.numberOfLines=0;self.stateLabel.font=[UIFont systemFontOfSize:14];self.stateLabel.text=@"Sound Connectを終了し、Sonitusを操作せず15秒以上待ってから開始。";[v addArrangedSubview:self.stateLabel];
    self.batteryLabel=[UILabel new];self.batteryLabel.numberOfLines=0;self.batteryLabel.font=[UIFont monospacedDigitSystemFontOfSize:18 weight:UIFontWeightMedium];[v addArrangedSubview:self.batteryLabel];[self updateDisplay];
    self.startButton=[self button:@"通信テスト開始" action:@selector(start)];[v addArrangedSubview:self.startButton];
    self.pickerButton=[self button:@"Appleの接続画面を開く" action:@selector(picker)];[v addArrangedSubview:self.pickerButton];
    UIStackView *row=[UIStackView new];row.axis=UILayoutConstraintAxisHorizontal;row.distribution=UIStackViewDistributionFillEqually;row.spacing=8;
    self.stopButton=[self button:@"中止" action:@selector(cancel)];[row addArrangedSubview:self.stopButton];self.stopButton.enabled=NO;
    self.shareButton=[self button:@"診断を共有" action:@selector(share)];[row addArrangedSubview:self.shareButton];[v addArrangedSubview:row];
    self.logView=[UITextView new];self.logView.editable=NO;self.logView.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];self.logView.text=self.log;
    self.logView.backgroundColor=UIColor.secondarySystemBackgroundColor;self.logView.layer.cornerRadius=9;[v addArrangedSubview:self.logView];
    [self.logView setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [self.logView.heightAnchor constraintGreaterThanOrEqualToConstant:90].active=YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:) name:UIApplicationDidEnterBackgroundNotification object:nil];
}
-(void)dealloc{[[NSNotificationCenter defaultCenter] removeObserver:self];}
-(void)record:(NSString *)line{
    [self.log appendFormat:@"%@ %@\n",[NSDate date],line];
    if(self.log.length>24000)[self.log deleteCharactersInRange:NSMakeRange(0,self.log.length-20000)];
    NSString *path=XMLogPath();if(path)[self.log writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    self.logView.text=self.log;if(self.log.length)[self.logView scrollRangeToVisible:NSMakeRange(self.log.length-1,1)];
}
-(void)updateDisplay{
    self.batteryLabel.text=[NSString stringWithFormat:@"L %@   R %@   Case %@\nモード: %@",XMBatteryText(_link.left),XMBatteryText(_link.right),XMBatteryText(_link.case_battery),XMModeText(_link.mode)];
}
-(void)share{
    if(!self.log.length)return;
    UIActivityViewController *a=[[UIActivityViewController alloc]initWithActivityItems:@[[self.log copy]] applicationActivities:nil];
    if(a.popoverPresentationController)a.popoverPresentationController.sourceView=self.shareButton;
    [self presentViewController:a animated:YES completion:nil];
}
-(void)start{
    if(self.busy)return;
    self.busy=YES;self.finishing=self.started=self.inputOpen=self.outputOpen=NO;
    self.startButton.enabled=self.pickerButton.enabled=NO;self.stopButton.enabled=YES;
    self.lastEACount=self.lastTargetCount=-1;xm_link_init(&_link);memset(&_decoder,0,sizeof _decoder);[self updateDisplay];
    [self record:@"--- 手動通信テスト開始 (read-only; no mode writes) ---"];
    if(!self.registered){[EAAccessoryManager.sharedAccessoryManager registerForLocalNotifications];self.registered=YES;}
    self.deadline=NSProcessInfo.processInfo.systemUptime+10;
    self.stateLabel.text=@"Sonyの通信接続を待っています（最大10秒）";
    self.watchTimer=[NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(checkEA:) userInfo:nil repeats:YES];
    [self checkEA:self.watchTimer];
}
-(void)checkEA:(NSTimer *)timer{
    if(!self.busy||self.session)return;
    @try{
        NSArray *all=EAAccessoryManager.sharedAccessoryManager.connectedAccessories;
        NSMutableArray *matches=[NSMutableArray array];NSUInteger sony=0;
        for(EAAccessory *a in all){
            if(![a isKindOfClass:EAAccessory.class])continue;
            if([a.protocolStrings containsObject:XMProtocol]){sony++;if(XMModel(a.name)||XMModel(a.modelNumber))[matches addObject:a];}
        }
        if(self.lastEACount!=(NSInteger)all.count||self.lastTargetCount!=(NSInteger)matches.count){
            self.lastEACount=all.count;self.lastTargetCount=matches.count;
            [self record:[NSString stringWithFormat:@"connectedEA=%lu sonyLink2=%lu verifiedXM4=%lu",(unsigned long)all.count,(unsigned long)sony,(unsigned long)matches.count]];
        }
        if(matches.count==1){
            [timer invalidate];self.watchTimer=nil;
            self.accessory=matches.firstObject;[self record:@"verified target; attempting one EASession"];
            EASession *session=[[EASession alloc]initWithAccessory:self.accessory forProtocol:XMProtocol];
            if(!session||!session.inputStream||!session.outputStream){[self stopWith:@"EASession取得不可（ほかのアプリが通信中の可能性）"];return;}
            self.session=session;self.outbox=[NSMutableData data];
            for(NSStream *s in @[session.inputStream,session.outputStream]){s.delegate=self;[s scheduleInRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];[s open];}
            self.stateLabel.text=@"通信ストリーム開始";
            NSUInteger token=++self.ticket;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self.busy&&self.session&&!self.started&&self.ticket==token)[self stopWith:@"通信ストリーム準備タイムアウト"];});
        }else if(NSProcessInfo.processInfo.systemUptime>=self.deadline){
            [self stopWith:matches.count>1?@"複数の同名Sony機器。安全のため接続しません":@"Sonyのデータ接続が見つかりません。Appleの接続画面を試せます"];
        }
    }@catch(__unused NSException *e){[self stopWith:@"EA取得例外"];}
}
-(void)picker{
    if(self.busy)return;
    [self record:@"user opened Apple's accessory picker"];
    NSPredicate *p=[NSPredicate predicateWithFormat:@"SELF CONTAINS[c] %@",@"WF-1000XM4"];
    @try{
        [EAAccessoryManager.sharedAccessoryManager showBluetoothAccessoryPickerWithNameFilter:p completion:^(NSError *error){
            dispatch_async(dispatch_get_main_queue(),^{
                [self record:[NSString stringWithFormat:@"picker completion errorCode=%ld",(long)error.code]];
                if(!error&&!self.busy)[self start];else self.stateLabel.text=@"接続画面終了。必要なら通信テストを再開。";
            });
        }];
    }@catch(__unused NSException *e){[self record:@"picker exception"];self.stateLabel.text=@"接続画面を使用できません";}
}
-(void)background:(NSNotification *)note{(void)note;if(self.busy)[self stopWith:@"アプリがバックグラウンドに移動したため終了"];}
-(void)cancel{[self stopWith:@"ユーザー中止"];}
-(void)enqueue:(NSData *)data{
    if(!self.session||!data.length)return;
    if(self.outbox.length+data.length>4096){[self stopWith:@"送信キュー上限"];return;}
    [self.outbox appendData:data];[self flush];
}
-(void)flush{
    NSOutputStream *stream=self.session.outputStream;
    while(stream&&stream.hasSpaceAvailable&&self.outbox.length){
        NSInteger n=[stream write:self.outbox.bytes maxLength:self.outbox.length];
        if(n<0){[self stopWith:@"ストリーム書込エラー"];return;}
        if(n==0)break;
        [self.outbox replaceBytesInRange:NSMakeRange(0,(NSUInteger)n) withBytes:NULL length:0];
    }
}
-(void)sendCurrent{
    if(!self.session||self.finishing)return;
    uint8_t buf[XM_MAX_FRAME];size_t n=xm_link_query(&_link,buf,sizeof buf);
    if(!n){[self stopWith:@"無効な読取要求"];return;}
    [self record:[NSString stringWithFormat:@"queryIndex=%u seq=%u retry=%u",_link.index,_link.seq,_link.retries]];
    [self enqueue:[NSData dataWithBytes:buf length:n]];
    NSUInteger t=++self.ticket;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1800*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(!self.session||self.finishing||self.ticket!=t)return;
        [self record:[NSString stringWithFormat:@"timeout index=%u ack=%d reply=%d",_link.index,_link.ack,_link.reply]];
        unsigned e=xm_link_timeout(&_link);[self event:e];
    });
}
-(void)event:(unsigned)e{
    if(!self.session)return;
    if(e&XM_LINK_UPDATE)[self updateDisplay];
    if(e&XM_LINK_DONE){
        self.finishing=YES;++self.ticket;
        [self flush];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{if(self.finishing)[self stopWith:_link.failed?@"読取通信が成立しませんでした":@"読取テスト終了"];});
    }else if(e&XM_LINK_SEND)[self sendCurrent];
}
-(void)consume:(const xm_frame *)f{
    if(!self.session||self.finishing)return;
    if(f->length>=2&&f->length<=12&&f->type==XM_DATA1&&(f->data[0]==0x01||f->data[0]==0x23||f->data[0]==0x67)){
        NSMutableString *s=[NSMutableString stringWithString:@"response:"];
        for(size_t i=0;i<f->length;i++)[s appendFormat:@" %02x",f->data[i]];
        [self record:s];
    }
    unsigned e=xm_link_frame(&_link,f);
    if(e&XM_LINK_ACK){
        uint8_t ack[XM_MAX_FRAME];size_t n=xm_encode(XM_ACK,_link.ack_seq,NULL,0,ack,sizeof ack);
        if(n)[self enqueue:[NSData dataWithBytes:ack length:n]];
    }
    [self event:e];
}
-(void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e{
    if(!self.session)return;
    if(e==NSStreamEventOpenCompleted){
        if(s==self.session.inputStream)self.inputOpen=YES;
        if(s==self.session.outputStream)self.outputOpen=YES;
    }else if(e==NSStreamEventHasSpaceAvailable){self.outputOpen=YES;[self flush];}
    else if(e==NSStreamEventHasBytesAvailable){
        self.inputOpen=YES;if(self.session&&!self.started&&self.outputOpen){self.started=YES;[self record:@"both streams ready"];[self sendCurrent];}
        uint8_t bytes[128];
        while(self.session&&((NSInputStream *)s).hasBytesAvailable){
            NSInteger n=[(NSInputStream *)s read:bytes maxLength:sizeof bytes];
            if(n<0){[self stopWith:@"ストリーム読取エラー"];break;}if(n==0)break;
            for(NSInteger i=0;i<n&&self.session;i++){
                xm_frame f;xm_decode_result r=xm_decode_byte(&_decoder,bytes[i],&f);
                if(r==XM_FRAME)[self consume:&f];else if(r==XM_INVALID)[self record:@"invalid frame"];
            }
        }
    }else if(e==NSStreamEventErrorOccurred||e==NSStreamEventEndEncountered){[self stopWith:@"相手が通信を終了しました"];return;}
    if(self.session&&!self.started&&self.inputOpen&&self.outputOpen){self.started=YES;[self record:@"both streams ready"];[self sendCurrent];}
}
-(void)stopWith:(NSString *)reason{
    if(!self.busy&&!self.session)return;
    ++self.ticket;[self.watchTimer invalidate];self.watchTimer=nil;
    EASession *session=self.session;self.session=nil;
    if(session){NSStream *input=session.inputStream,*output=session.outputStream;
        for(NSStream *s in @[input?:[NSNull null],output?:[NSNull null]]){if(![s isKindOfClass:NSStream.class])continue;s.delegate=nil;[s close];[s removeFromRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];}}
    if(self.registered){[EAAccessoryManager.sharedAccessoryManager unregisterForLocalNotifications];self.registered=NO;}
    self.accessory=nil;self.outbox=nil;self.busy=self.finishing=NO;self.startButton.enabled=self.pickerButton.enabled=YES;self.stopButton.enabled=NO;
    self.stateLabel.text=reason;[self updateDisplay];
    [self record:[NSString stringWithFormat:@"result: %@ L=%d R=%d case=%d mode=%d rawWind=%d ambient=%d timeouts=%u unknownLayouts=%u",reason,_link.left,_link.right,_link.case_battery,_link.mode,_link.wind,_link.ambient,_link.timeouts,_link.unknown_layouts]];
}
@end
@interface XMLinkAppDelegate:UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation XMLinkAppDelegate
-(BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o{
    (void)a;(void)o;self.window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController=[[UINavigationController alloc]initWithRootViewController:[XMLinkView new]];
    [self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(XMLinkAppDelegate.class));}}
