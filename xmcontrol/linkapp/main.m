#import <UIKit/UIKit.h>
#import <ExternalAccessory/ExternalAccessory.h>
#import <string.h>
#import "../core/xm_link.h"
#import "../native/XMLinkIPC.h"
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
@property(nonatomic,strong) UIButton *wakeButton;
@property(nonatomic,strong) NSArray<UIButton *> *modeButtons;
@property(nonatomic,copy) NSString *sessionToken,*lastCommandID,*commandStatus,*serviceID;
@property(nonatomic,strong) NSDate *leaseUntil,*leftTime,*rightTime,*caseTime,*modeTime;
@property(nonatomic) NSUInteger proofConnectionID,proofCandidateID;
@property(nonatomic) unsigned leftSerial,rightSerial,caseSerial,modeSerial;
@property(nonatomic) int commandNotifyToken,serviceNotifyToken;
@property(nonatomic) BOOL ipcEnabled,serviceReady,wakePending,wakeSettling,initialComplete,ownerAcknowledged;
@property(nonatomic,strong) NSMutableString *log;
@property(nonatomic,strong) EASession *session;
@property(nonatomic,strong) EAAccessory *accessory;
@property(nonatomic,strong) NSMutableData *outbox;
@property(nonatomic,strong) NSTimer *watchTimer;
@property(nonatomic) NSUInteger ticket,queryBytesRemaining;
@property(nonatomic) BOOL busy,finishing,inputOpen,outputOpen,registered,started,draining,awaitingQueryWrite;
@property(nonatomic) NSTimeInterval deadline,leaseUptime;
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
    self.log=[NSMutableString stringWithFormat:@"XMControl Link beta8 / iOS %@\n",UIDevice.currentDevice.systemVersion];if(prev.length)[self.log appendString:prev];
    UIStackView *v=[UIStackView new];v.axis=UILayoutConstraintAxisVertical;v.spacing=10;v.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:v];UILayoutGuide *g=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],[v.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12],[v.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],[v.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16]]];
    UILabel *title=[UILabel new];title.text=@"WF-1000XM4 通信テスト";title.font=[UIFont systemFontOfSize:23 weight:UIFontWeightSemibold];[v addArrangedSubview:title];
    self.stateLabel=[UILabel new];self.stateLabel.numberOfLines=0;self.stateLabel.font=[UIFont systemFontOfSize:14];self.stateLabel.text=@"Sonitusを一時OFF・Sound Connect終了後に開始。接続できたら5分間だけ維持します。";[v addArrangedSubview:self.stateLabel];
    self.batteryLabel=[UILabel new];self.batteryLabel.numberOfLines=0;self.batteryLabel.font=[UIFont monospacedDigitSystemFontOfSize:18 weight:UIFontWeightMedium];[v addArrangedSubview:self.batteryLabel];[self updateDisplay];
    self.startButton=[self button:@"接続・残量取得" action:@selector(start)];[v addArrangedSubview:self.startButton];
    UIStackView *modes=[UIStackView new];modes.axis=UILayoutConstraintAxisHorizontal;modes.distribution=UIStackViewDistributionFillEqually;modes.spacing=6;NSMutableArray *buttons=[NSMutableArray array];
    for(NSNumber *m in @[@(XM_NC),@(XM_TRANSPARENCY),@(XM_OFF)]){UIButton *b=[self button:XMModeText(m.intValue) action:@selector(modePressed:)];b.tag=m.integerValue;b.enabled=NO;[modes addArrangedSubview:b];[buttons addObject:b];}
    self.modeButtons=buttons;[v addArrangedSubview:modes];
    self.wakeButton=[self button:@"データ接続（条件付き）" action:@selector(wake)];self.wakeButton.enabled=NO;[v addArrangedSubview:self.wakeButton];
    self.pickerButton=[self button:@"Appleの接続画面を開く" action:@selector(picker)];[v addArrangedSubview:self.pickerButton];
    UIStackView *row=[UIStackView new];row.axis=UILayoutConstraintAxisHorizontal;row.distribution=UIStackViewDistributionFillEqually;row.spacing=8;
    self.stopButton=[self button:@"中止" action:@selector(cancel)];[row addArrangedSubview:self.stopButton];self.stopButton.enabled=NO;
    self.shareButton=[self button:@"診断を共有" action:@selector(share)];[row addArrangedSubview:self.shareButton];[v addArrangedSubview:row];
    self.logView=[UITextView new];self.logView.editable=NO;self.logView.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];self.logView.text=self.log;
    self.logView.backgroundColor=UIColor.secondarySystemBackgroundColor;self.logView.layer.cornerRadius=9;[v addArrangedSubview:self.logView];
    [self.logView setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [self.logView.heightAnchor constraintGreaterThanOrEqualToConstant:90].active=YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(foreground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(eaDisconnected:) name:EAAccessoryDidDisconnectNotification object:nil];
    __weak XMLinkView *weakSelf=self;int token=0;
    if(notify_register_dispatch(XMLINK_COMMAND,&token,dispatch_get_main_queue(),^(__unused int t){[weakSelf receiveCommand];})==NOTIFY_STATUS_OK)self.commandNotifyToken=token;
    if(notify_register_dispatch(XMLINK_SERVICE_RES,&token,dispatch_get_main_queue(),^(__unused int t){[weakSelf receiveService];})==NOTIFY_STATUS_OK)self.serviceNotifyToken=token;
    self.sessionToken=NSUUID.UUID.UUIDString;self.leaseUntil=[NSDate date];self.commandStatus=@"idle";
    self.ipcEnabled=XMLinkIPCWrite(XMLinkStatePath,@{@"schema":@1,@"ready":@NO,@"token":self.sessionToken,@"leaseUntil":self.leaseUntil,@"time":[NSDate date]},XMLINK_STATE_CHANGED);
    [self record:self.ipcEnabled?@"shared state IPC writable":@"shared state unavailable (no sandbox changes)"];
}
-(void)dealloc{[[NSNotificationCenter defaultCenter] removeObserver:self];if(self.commandNotifyToken)notify_cancel(self.commandNotifyToken);if(self.serviceNotifyToken)notify_cancel(self.serviceNotifyToken);}
-(void)record:(NSString *)line{
    [self.log appendFormat:@"%@ %@\n",[NSDate date],line];
    if(self.log.length>24000)[self.log deleteCharactersInRange:NSMakeRange(0,self.log.length-20000)];
    NSString *path=XMLogPath();if(path)[self.log writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    self.logView.text=self.log;if(self.log.length)[self.logView scrollRangeToVisible:NSMakeRange(self.log.length-1,1)];
}
-(void)updateDisplay{
    self.batteryLabel.text=[NSString stringWithFormat:@"L %@   R %@   Case %@\nモード: %@",XMBatteryText(_link.left),XMBatteryText(_link.right),XMBatteryText(_link.case_battery),XMModeText(_link.mode)];
    BOOL ready=self.initialComplete&&self.session!=nil&&!self.busy&&!_link.failed&&_link.done&&[self.leaseUntil timeIntervalSinceNow]>0;
    for(UIButton *b in self.modeButtons)b.enabled=ready;
    self.startButton.enabled=!self.busy&&!self.wakePending&&!self.wakeSettling;self.pickerButton.enabled=!self.busy&&!self.session&&!self.wakePending&&!self.wakeSettling;self.wakeButton.enabled=self.serviceReady&&!self.busy&&!self.session&&!self.wakePending&&!self.wakeSettling;
}
-(void)publishState{
    if(!self.ipcEnabled)return;
    NSDate *now=[NSDate date];
    if(_link.left_serial!=self.leftSerial){self.leftSerial=_link.left_serial;self.leftTime=now;}
    if(_link.right_serial!=self.rightSerial){self.rightSerial=_link.right_serial;self.rightTime=now;}
    if(_link.case_serial!=self.caseSerial){self.caseSerial=_link.case_serial;self.caseTime=now;}
    if(_link.mode_serial!=self.modeSerial){self.modeSerial=_link.mode_serial;self.modeTime=now;}
    BOOL active=self.initialComplete&&self.session&&self.started&&!_link.failed&&[self.leaseUntil timeIntervalSinceNow]>0&&NSProcessInfo.processInfo.systemUptime<self.leaseUptime;
    NSMutableDictionary *s=[@{@"schema":@1,@"ready":@(active),@"busy":@(self.busy),@"token":self.sessionToken?:@"",@"leaseUntil":self.leaseUntil?:now,@"time":now,@"mode":@(_link.mode),@"modeConfirmed":@(active&&_link.mode>=0),@"commandStatus":self.commandStatus?:@"idle"} mutableCopy];
    if(self.lastCommandID)s[@"ackID"]=self.lastCommandID;
    if(_link.left>=0&&self.leftTime){s[@"left"]=@(_link.left);s[@"leftTime"]=self.leftTime;}
    if(_link.right>=0&&self.rightTime){s[@"right"]=@(_link.right);s[@"rightTime"]=self.rightTime;}
    if(_link.case_battery>=0&&self.caseTime){s[@"case"]=@(_link.case_battery);s[@"caseTime"]=self.caseTime;}
    if(self.modeTime)s[@"modeTime"]=self.modeTime;
    NSDictionary *cfg=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.plist"];s[@"widgetEnabled"]=@([cfg[@"WidgetEnabled"] isEqual:@YES]&&[cfg[@"Enabled"] isEqual:@YES]);
    if(!XMLinkIPCWrite(XMLinkStatePath,s,XMLINK_STATE_CHANGED)){self.ipcEnabled=NO;[self record:@"IPC state write blocked"];}
}
-(void)receiveCommand{
    NSDictionary *c=XMLinkIPCRead(XMLinkCommandPath);NSString *rid=c[@"id"],*op=c[@"op"];
    if(!XMLinkID(rid)||[rid isEqual:self.lastCommandID]||![c[@"token"] isEqual:self.sessionToken]||!XMLinkRecent(c[@"time"],6)||![@[@"refresh",@"nc",@"transparency",@"off"] containsObject:op])return;
    self.lastCommandID=rid;
    if(![self leaseValid]||self.busy||_link.failed||!_link.done||[self.leaseUntil timeIntervalSinceNow]<=0){self.commandStatus=@"rejected";[self publishState];return;}
    self.commandStatus=@"accepted";[self record:[NSString stringWithFormat:@"CC request %@",op]];
    if([op isEqual:@"refresh"]){[self start];return;}
    [self requestMode:[op isEqual:@"nc"]?XM_NC:[op isEqual:@"off"]?XM_OFF:XM_TRANSPARENCY];
}
-(void)modePressed:(UIButton *)b{self.commandStatus=@"manual";[self requestMode:(xm_mode)b.tag];}
-(void)requestMode:(xm_mode)m{
    if(!self.session||self.busy||!_link.done||_link.failed||[self.leaseUntil timeIntervalSinceNow]<=0){self.commandStatus=@"rejected";[self publishState];return;}
    BOOL found=NO;for(EAAccessory *a in EAAccessoryManager.sharedAccessoryManager.connectedAccessories){if((a==self.accessory||(a.connectionID&&a.connectionID==self.accessory.connectionID))&&[a.protocolStrings containsObject:XMProtocol])found=YES;}
    if(!found||self.proofConnectionID!=self.accessory.connectionID){[self stopWith:@"通信対象が切断されました"];return;}
    if(!xm_link_begin_mode(&_link,m)){self.commandStatus=@"rejected";[self publishState];return;}
    self.busy=YES;self.stateLabel.text=@"現モードを読取→切替→読戻し中";[self updateDisplay];[self publishState];[self sendCurrent];
}
-(void)serviceRequest:(NSString *)op{
    if(!self.ipcEnabled||(self.wakePending&&![op isEqual:@"wake"]))return;
    self.serviceID=NSUUID.UUID.UUIDString;
    NSDictionary *s=@{@"schema":@1,@"id":self.serviceID,@"op":op,@"time":[NSDate date]};
    if(!XMLinkIPCWrite(XMLinkServiceRequestPath,s,XMLINK_SERVICE_REQ))[self record:@"service request IPC unavailable"];
}
-(void)receiveService{
    NSDictionary *s=XMLinkIPCRead(XMLinkServiceResultPath);
    if(![s[@"id"] isEqual:self.serviceID]||!XMLinkRecent(s[@"time"],8))return;
    self.serviceReady=[s[@"proofReady"] isEqual:@YES];self.proofConnectionID=[s[@"exactEA"] isEqual:@YES]?[s[@"proofConnectionID"] unsignedIntegerValue]:0;BOOL pending=self.wakePending;self.wakePending=NO;[self updateDisplay];
    [self record:[NSString stringWithFormat:@"service evidence supported=%@ mask=%@ ea=%@ matched=%@ proof=%@ wake=%@ exactEA=%@ sonitusOff=%@",s[@"supported"]?:@"?",s[@"mask"]?:@"?",s[@"eaCount"]?:@"?",s[@"identityMatch"]?:@"?",s[@"proofReady"]?:@"?",s[@"wakeResult"]?:@"--",s[@"exactEA"]?:@"?",s[@"sonitusOff"]?:@"?"]];
    if(pending){if([s[@"wakeResult"] isEqual:@"requested"]){self.stateLabel.text=@"接続要求済み。安全確認が終わるまで待機中";self.wakeSettling=YES;[self updateDisplay];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5500*NSEC_PER_MSEC),dispatch_get_main_queue(),^{self.wakeSettling=NO;[self updateDisplay];if(!self.busy&&!self.session&&UIApplication.sharedApplication.applicationState==UIApplicationStateActive)[self start];});}else self.stateLabel.text=@"接続要求は安全条件で停止しました";}
}
-(void)wake{
    if(self.busy||self.session||self.wakePending||self.wakeSettling||!self.serviceReady)return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"データ接続テスト" message:@"既に実機で相関を確認できたSony用サービスのみ、一度接続を要求します。ペアリング解除・再接続の強制は行いません。" preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"接続テスト" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){self.wakePending=YES;[self updateDisplay];[self serviceRequest:@"wake"];NSString *request=self.serviceID;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self.wakePending&&[self.serviceID isEqual:request]){self.wakePending=NO;self.serviceReady=NO;self.stateLabel.text=@"接続要求への応答なし。再試行しません";[self updateDisplay];}});}]];
    [self presentViewController:a animated:YES completion:nil];
}
-(void)eaDisconnected:(NSNotification *)n{(void)n;if(!self.session)return;BOOL found=NO;for(EAAccessory *a in EAAccessoryManager.sharedAccessoryManager.connectedAccessories)if(a==self.accessory||(a.connectionID&&a.connectionID==self.accessory.connectionID))found=YES;if(!found)[self stopWith:@"イヤホンの通信接続が切れました"];}
-(void)share{
    if(!self.log.length)return;
    UIActivityViewController *a=[[UIActivityViewController alloc]initWithActivityItems:@[[self.log copy]] applicationActivities:nil];
    if(a.popoverPresentationController)a.popoverPresentationController.sourceView=self.shareButton;
    [self presentViewController:a animated:YES completion:nil];
}
-(BOOL)leaseValid{if(!self.session)return NO;if(NSProcessInfo.processInfo.systemUptime>=self.leaseUptime||[self.leaseUntil timeIntervalSinceNow]<=0){[self stopWith:@"通信期限切れ"];return NO;}return YES;}
-(void)foreground:(NSNotification *)n{(void)n;if(self.session)[self leaseValid];}
-(void)start{
    if(self.busy||self.wakePending||self.wakeSettling)return;
    if(!self.session&&!self.ownerAcknowledged){UIAlertController *a=[UIAlertController alertControllerWithTitle:@"通信の競合防止" message:@"Sonitusを一時OFFにし、Sound Connectを完全に終了しましたか？ 他の機器での制御も停止してください。" preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"確認して開始" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){self.ownerAcknowledged=YES;[self start];}]];[self presentViewController:a animated:YES completion:nil];return;}
    if(self.session&&![self leaseValid])return;
    if(self.session){BOOL found=NO;for(EAAccessory *v in EAAccessoryManager.sharedAccessoryManager.connectedAccessories)if(v.connectionID&&v.connectionID==self.proofConnectionID&&[v.protocolStrings containsObject:XMProtocol])found=YES;if(!found){[self stopWith:@"通信対象の再確認失敗"];return;}if(!xm_link_begin_read(&_link)){self.commandStatus=@"rejected";[self publishState];return;}self.busy=YES;self.stateLabel.text=@"残量・モード更新中";[self updateDisplay];[self publishState];[self sendCurrent];return;}
    self.busy=YES;self.initialComplete=NO;self.finishing=self.started=self.inputOpen=self.outputOpen=self.draining=self.awaitingQueryWrite=NO;self.queryBytesRemaining=0;
    self.proofConnectionID=self.proofCandidateID=0;self.sessionToken=NSUUID.UUID.UUIDString;self.leaseUntil=[NSDate date];self.leftTime=self.rightTime=self.caseTime=self.modeTime=nil;self.leftSerial=self.rightSerial=self.caseSerial=self.modeSerial=0;self.commandStatus=@"idle";
    self.startButton.enabled=self.pickerButton.enabled=NO;self.stopButton.enabled=YES;
    self.lastEACount=self.lastTargetCount=-1;xm_link_init(&_link);xm_link_start_iap(&_link);memset(&_decoder,0,sizeof _decoder);[self updateDisplay];
    [self record:@"--- 手動通信テスト開始 (initial read-only) ---"];
    [self publishState];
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
        if(matches.count==1&&sony==1){
            EAAccessory *candidate=matches.firstObject;
            if(!candidate.connectionID||!self.ipcEnabled){[self stopWith:@"対象IDまたはIPCを確認できません"];return;}
            if(self.proofConnectionID!=candidate.connectionID){if(self.proofCandidateID!=candidate.connectionID){self.proofCandidateID=candidate.connectionID;[self serviceRequest:@"sample"];self.stateLabel.text=@"接続対象とSonitus停止を照合中";}if(NSProcessInfo.processInfo.systemUptime>=self.deadline)[self stopWith:@"対象の照合またはSonitus停止を確認できません"];return;}
            [timer invalidate];self.watchTimer=nil;
            self.accessory=matches.firstObject;[self record:@"verified target; attempting one EASession"];
            EASession *session=[[EASession alloc]initWithAccessory:self.accessory forProtocol:XMProtocol];
            if(!session||!session.inputStream||!session.outputStream){[self stopWith:@"EASession取得不可（ほかのアプリが通信中の可能性）"];return;}
            self.session=session;self.outbox=[NSMutableData data];self.leaseUntil=[NSDate dateWithTimeIntervalSinceNow:300];self.leaseUptime=NSProcessInfo.processInfo.systemUptime+300;
            NSString *leaseToken=self.sessionToken;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(self.session&&[self.sessionToken isEqual:leaseToken])[self stopWith:@"5分間の通信テスト終了"];});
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
-(void)background:(NSNotification *)note{(void)note;if(self.busy&&!self.session)[self stopWith:@"接続待ち中にバックグラウンド移動"];else if(self.session){[self record:@"background with leased session"];[self publishState];}}
-(void)cancel{[self stopWith:@"ユーザー中止"];}
-(void)enqueue:(NSData *)data{
    if(![self leaseValid]||!data.length)return;
    if(self.outbox.length+data.length>4096){[self stopWith:@"送信キュー上限"];return;}
    [self.outbox appendData:data];[self flush];
}
-(void)flush{
    if(![self leaseValid])return;
    NSOutputStream *stream=self.session.outputStream;
    while(stream&&stream.hasSpaceAvailable&&self.outbox.length){
        NSInteger n=[stream write:self.outbox.bytes maxLength:self.outbox.length];
        if(n<0){[self stopWith:@"ストリーム書込エラー"];return;}
        if(n==0)break;
        [self.outbox replaceBytesInRange:NSMakeRange(0,(NSUInteger)n) withBytes:NULL length:0];if(self.awaitingQueryWrite){NSUInteger sent=(NSUInteger)n;self.queryBytesRemaining=sent>=self.queryBytesRemaining?0:self.queryBytesRemaining-sent;if(!self.queryBytesRemaining){self.awaitingQueryWrite=NO;[self armResponseTimer:self.ticket];}}[self record:[NSString stringWithFormat:@"stream wrote=%ld queued=%lu",(long)n,(unsigned long)self.outbox.length]];
    }
}
-(void)beginDrain{
    if(self.started||![self leaseValid])return;
    self.started=YES;self.draining=YES;[self record:@"both streams ready; drain buffered frames 300ms"];
    NSString *token=self.sessionToken;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{if(self.session&&self.draining&&[self.sessionToken isEqual:token]){self.draining=NO;[self record:@"drain complete; initial iAP seq=1"];[self sendCurrent];}});
}
-(void)sendCurrent{
    if(![self leaseValid]||self.finishing)return;
    uint8_t buf[XM_MAX_FRAME];size_t n=xm_link_query(&_link,buf,sizeof buf);
    if(!n){[self stopWith:@"無効な読取要求"];return;}
    [self record:[NSString stringWithFormat:@"queryIndex=%u seq=%u retry=%u",_link.index,_link.seq,_link.retries]];
    if(self.awaitingQueryWrite||self.outbox.length>4096-n){[self stopWith:@"前の送信が未完了"];return;}
    NSUInteger t=++self.ticket;self.awaitingQueryWrite=YES;self.queryBytesRemaining=self.outbox.length+n;[self enqueue:[NSData dataWithBytes:buf length:n]];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2000*NSEC_PER_MSEC),dispatch_get_main_queue(),^{if(self.session&&self.ticket==t&&self.awaitingQueryWrite)[self stopWith:@"送信完了タイムアウト（再送なし）"];});
}
-(void)armResponseTimer:(NSUInteger)t{
    [self record:@"query fully written; response timer armed"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1800*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(!self.session||self.finishing||self.ticket!=t)return;
        [self record:[NSString stringWithFormat:@"timeout index=%u ack=%d reply=%d",_link.index,_link.ack,_link.reply]];
        unsigned e=xm_link_timeout(&_link);[self event:e];
    });
}
-(void)event:(unsigned)e{
    if(!self.session)return;
    if(e&XM_LINK_UPDATE){[self updateDisplay];[self publishState];}
    if(e&XM_LINK_DONE){
        ++self.ticket;
        if(_link.failed){self.finishing=YES;[self flush];dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{if(self.finishing)[self stopWith:@"通信応答が途切れたため終了"];});return;}
        self.busy=NO;self.finishing=NO;if(_link.op==XM_LINK_INITIAL)self.initialComplete=YES;
        self.commandStatus=_link.op==XM_LINK_MODE?(_link.mode_change_confirmed?@"complete":@"unconfirmed"):(_link.partial?@"partial":@"complete");
        self.stateLabel.text=_link.op==XM_LINK_MODE?(_link.mode_change_confirmed?@"切替・読戻し一致":@"切替は確認できませんでした"):(_link.partial?@"一部の読取が未確認・接続維持中":@"残量読取完了・接続維持中（最大5分）");
        [self record:[NSString stringWithFormat:@"batch done op=%d L=%d R=%d case=%d mode=%d ncValue=%d confirmedChange=%d",_link.op,_link.left,_link.right,_link.case_battery,_link.mode,_link.nc_value,_link.mode_change_confirmed]];
        [self flush];[self updateDisplay];[self publishState];
    }else if(e&XM_LINK_SEND)[self sendCurrent];
}
-(void)consume:(const xm_frame *)f{
    if(![self leaseValid]||self.finishing)return;
    BOOL preQuery=!self.started||self.draining||self.awaitingQueryWrite;
    if(f->length>=2&&f->length<=12&&f->type==XM_DATA1&&(f->data[0]==0x01||f->data[0]==0x23||f->data[0]==0x67||f->data[0]==0x25||f->data[0]==0x69)){
        NSMutableString *s=[NSMutableString stringWithString:@"response:"];
        for(size_t i=0;i<f->length;i++)[s appendFormat:@" %02x",f->data[i]];
        [self record:s];
    }
    [self record:[NSString stringWithFormat:@"RX type=%02x seq=%u len=%lu phase=%@",f->type,f->seq,(unsigned long)f->length,preQuery?@"drain":@"active"]];
    if(f->type==XM_ACK)[self record:[NSString stringWithFormat:@"ACK current=%u accepted=%d",_link.seq,(!preQuery&&!_link.done&&f->length==0&&f->seq==(_link.seq^1))]];
    // Before the first GET is fully sent, ACK buffered incoming data without consuming it as a response.
    unsigned e=preQuery?xm_link_drain_frame(&_link,f):xm_link_frame(&_link,f);
    if(e&XM_LINK_ACK){
        [self record:[NSString stringWithFormat:@"TX ACK seq=%u",_link.ack_seq]];
        uint8_t ack[XM_MAX_FRAME];size_t n=xm_encode(XM_ACK,_link.ack_seq,NULL,0,ack,sizeof ack);
        if(n)[self enqueue:[NSData dataWithBytes:ack length:n]];
    }
    if(!preQuery)[self event:e];
}
-(void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e{
    if(![self leaseValid])return;
    if(e==NSStreamEventOpenCompleted){
        if(s==self.session.inputStream)self.inputOpen=YES;
        if(s==self.session.outputStream)self.outputOpen=YES;
    }else if(e==NSStreamEventHasSpaceAvailable){self.outputOpen=YES;[self flush];}
    else if(e==NSStreamEventHasBytesAvailable){
        self.inputOpen=YES;if(self.session&&!self.started&&self.outputOpen){[self beginDrain];}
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
    if(self.session&&!self.started&&self.inputOpen&&self.outputOpen)[self beginDrain];
}
-(void)stopWith:(NSString *)reason{
    if(!self.busy&&!self.session)return;
    ++self.ticket;[self.watchTimer invalidate];self.watchTimer=nil;
    EASession *session=self.session;self.session=nil;
    if(session){NSStream *input=session.inputStream,*output=session.outputStream;
        for(NSStream *s in @[input?:[NSNull null],output?:[NSNull null]]){if(![s isKindOfClass:NSStream.class])continue;s.delegate=nil;[s close];[s removeFromRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];}}
    if(self.registered){[EAAccessoryManager.sharedAccessoryManager unregisterForLocalNotifications];self.registered=NO;}
    self.accessory=nil;self.outbox=nil;self.initialComplete=NO;if(![reason hasPrefix:@"Sonyのデータ接続が見つかりません"])self.ownerAcknowledged=NO;self.busy=self.finishing=self.draining=self.awaitingQueryWrite=NO;self.queryBytesRemaining=0;self.startButton.enabled=self.pickerButton.enabled=YES;self.stopButton.enabled=NO;
    self.stateLabel.text=reason;self.commandStatus=@"closed";self.leaseUntil=[NSDate date];[self updateDisplay];[self publishState];
    if([reason hasPrefix:@"Sonyのデータ接続が見つかりません"])[self serviceRequest:@"sample"];
    [self record:[NSString stringWithFormat:@"result: %@ L=%d R=%d case=%d mode=%d rawNCValue=%d ambient=%d timeouts=%u unknownLayouts=%u",reason,_link.left,_link.right,_link.case_battery,_link.mode,_link.nc_value,_link.ambient,_link.timeouts,_link.unknown_layouts]];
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
