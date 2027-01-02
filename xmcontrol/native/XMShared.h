#import <Foundation/Foundation.h>
#define XM_VERSION @"0.1.0~beta7"
#define XM_PREF_CHANGED "com.rufwao.xmcontrol.preferences.changed"
#define XM_REFRESH_REQUEST "com.rufwao.xmcontrol.refresh"
#define XM_MODE_TEST_REQUEST "com.rufwao.xmcontrol.mode.test"
#define XM_SNAPSHOT_CHANGED "com.rufwao.xmcontrol.snapshot.changed"
#define XM_WIDGET_DIAG "com.rufwao.xmcontrol.widget.probe"
#define XM_SB_DIAG "com.rufwao.xmcontrol.springboard.probe"
NSDictionary *XMSettings(void);
void XMSetSetting(NSString *key,id value);
NSDictionary *XMReadSnapshot(void);
BOOL XMWriteSnapshot(NSDictionary *snapshot);
void XMRecord(NSString *component,NSString *event,NSInteger code);
NSString *XMReport(void);
void XMSignal(const char *name,uint32_t flags);
