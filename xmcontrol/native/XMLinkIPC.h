#import <Foundation/Foundation.h>
#import <notify.h>
#import <sys/stat.h>
// Fixed paths, mobile-only, no caller-supplied filenames. The app is the
// sole state writer; SpringBoard CC is the sole command writer. The
// SpringBoard BT probe is the sole service-evidence writer.
#define XMLINK_STATE_CHANGED "com.rufwao.xmcontrol.link.state.changed"
#define XMLINK_COMMAND "com.rufwao.xmcontrol.link.command"
#define XMLINK_SERVICE_REQ "com.rufwao.xmcontrol.link.service.request"
#define XMLINK_SERVICE_RES "com.rufwao.xmcontrol.link.service.result"
static NSString *const XMLinkStatePath=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.link.state.plist";
static NSString *const XMLinkCommandPath=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.link.command.plist";
static NSString *const XMLinkServiceRequestPath=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.link.service.request.plist";
static NSString *const XMLinkServiceResultPath=@"/var/mobile/Library/Preferences/com.rufwao.xmcontrol.link.service.result.plist";
static inline NSDictionary *XMLinkIPCRead(NSString *path){
    NSDictionary *attrs=[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if(!attrs||[attrs[NSFileSize] unsignedLongLongValue]>16384)return nil;
    NSDictionary *v=[NSDictionary dictionaryWithContentsOfFile:path];
    return [v isKindOfClass:NSDictionary.class]&&[v[@"schema"] isEqual:@1]?v:nil;
}
static inline BOOL XMLinkIPCWrite(NSString *path,NSDictionary *data,const char *notification){
    if(![data[@"schema"] isEqual:@1])return NO;
    BOOL ok=[data writeToFile:path atomically:YES];if(ok){chmod(path.fileSystemRepresentation,0600);if(notification)notify_post(notification);}return ok;
}
static inline BOOL XMLinkID(id v){return [v isKindOfClass:NSString.class]&&[(NSString *)v length]==36&&[[NSUUID alloc]initWithUUIDString:v]!=nil;}
static inline BOOL XMLinkRecent(id date,NSTimeInterval seconds){
    if(![date isKindOfClass:NSDate.class])return NO;
    NSTimeInterval age=-[date timeIntervalSinceNow];return age>=-1&&age<=seconds;
}
static inline BOOL XMLinkStateReady(NSDictionary *s){
    return [s[@"ready"] isEqual:@YES]&&XMLinkID(s[@"token"])&&[s[@"leaseUntil"] isKindOfClass:NSDate.class]&&[s[@"leaseUntil"] timeIntervalSinceNow]>0&&[s[@"leaseUntil"] timeIntervalSinceNow]<=310;
}
static inline NSString *XMLinkSendCommand(NSString *op,NSDictionary *state){
    if(!XMLinkStateReady(state)||[state[@"busy"] boolValue]||![@[@"refresh",@"nc",@"transparency",@"off"] containsObject:op])return nil;
    NSString *rid=NSUUID.UUID.UUIDString;
    NSDictionary *command=@{@"schema":@1,@"id":rid,@"token":state[@"token"],@"op":op,@"time":[NSDate date]};
    return XMLinkIPCWrite(XMLinkCommandPath,command,XMLINK_COMMAND)?rid:nil;
}
