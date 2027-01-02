#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <notify.h>
#import "../native/XMShared.h"
@interface XMReportView : UIViewController
@property(nonatomic,strong) UITextView *text;
@property(nonatomic,strong) UIBarButtonItem *share;
@property(nonatomic,copy) NSString *report;
@end
@implementation XMReportView
-(void)viewDidLoad{
    [super viewDidLoad];self.title=@"診断ログ";self.view.backgroundColor=UIColor.systemBackgroundColor;
    self.text=[UITextView new];self.text.editable=NO;self.text.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];self.text.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:self.text]; UILayoutGuide *g=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[self.text.topAnchor constraintEqualToAnchor:g.topAnchor],[self.text.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],[self.text.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],[self.text.trailingAnchor constraintEqualToAnchor:g.trailingAnchor]]];
    self.share=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(shareReport)];
    self.navigationItem.rightBarButtonItems=@[self.share,[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)]];
    [self refresh];
}
-(void)refresh{
    self.share.enabled=NO;self.text.text=@"取得中…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{NSString *r=[NSString stringWithFormat:@"iOS %@\n%@",UIDevice.currentDevice.systemVersion,XMReport()];
        dispatch_async(dispatch_get_main_queue(),^{self.report=r;self.text.text=r;self.share.enabled=YES;});});
}
-(void)shareReport{
    if(!self.report.length)return;
    UIActivityViewController *a=[[UIActivityViewController alloc]initWithActivityItems:@[self.report] applicationActivities:nil];
    if(a.popoverPresentationController)a.popoverPresentationController.barButtonItem=self.share;
    [self presentViewController:a animated:YES completion:nil];
}
@end
@interface XMRootListController : PSListController
@end
@implementation XMRootListController
-(NSMutableArray *)specifiers{if(!_specifiers)_specifiers=[self loadSpecifiersFromPlistName:@"Root" target:self bundle:[NSBundle bundleForClass:self.class]];return _specifiers;}
-(id)readPreferenceValue:(PSSpecifier *)s{return XMSettings()[[s propertyForKey:@"key"]]?:[s propertyForKey:@"default"];}
-(void)setPreferenceValue:(id)v specifier:(PSSpecifier *)s{XMSetSetting([s propertyForKey:@"key"],v);}
-(void)showDiagnostics{[self.navigationController pushViewController:[XMReportView new] animated:YES];}
-(void)refreshNow{notify_post(XM_REFRESH_REQUEST);}
-(void)testTransparency{
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"外音取り込みテスト" message:@"先に純正SonitusでNCに切り替え、手動診断を実行してから15秒以上待ってください。条件が不明なら実行されません。テスト中はSonitusやSound Connectを操作しないでください。" preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"一度だけ試す" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){notify_post(XM_MODE_TEST_REQUEST);}]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
