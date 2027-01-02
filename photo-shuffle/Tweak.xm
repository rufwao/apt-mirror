#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>
#include "ShuffleLogic.h"
#include "DiagnosticState.h"
#import <notify.h>
#include <time.h>

static NSString *const PSFDomain=@"com.rufwao.photoshufflefix";
static BOOL PSFDiagnostics=YES, PSFActive=NO;
static char PSFLock,PSFControllerTokenKey;
static NSMutableDictionary *PSFHistory;
static NSMutableDictionary *PSFPending;
static NSMutableDictionary *PSFLogAliases;
static NSString *PSFPath;
static NSUInteger PSFLogCount=0;
static BOOL PSFHooked=NO;
static CFAbsoluteTime PSFLastPrefs=0;
static int PSFDiagToken=-1, PSFPrefToken=-1;
static uint64_t PSFPrefGeneration=0;
static NSString *PSFDir(void);
static uint32_t PSFDiagFlags=0;
static void PSFState(uint32_t set, uint32_t clear) {
    @synchronized(@"com.rufwao.photoshufflefix.state.lock") {
        PSFDiagFlags=(PSFDiagFlags & ~clear) | set;
        if(PSFDiagToken>=0) {
            notify_set_state(PSFDiagToken,psf_diag_pack((uint32_t)time(NULL),PSFDiagFlags));
            notify_post(PSF_DIAG_NAME);
        }
    }
}

static id PSFObject(id obj,NSString *name) {
    if(!obj)return nil;
    SEL sel=NSSelectorFromString(name);
    NSMethodSignature *s=[obj methodSignatureForSelector:sel];
    if(!s||s.numberOfArguments!=2||s.methodReturnType[0]!='@')return nil;
    return ((id(*)(id,SEL))objc_msgSend)(obj,sel);
}
static BOOL PSFBool(id obj,NSString *name,BOOL *known) {
    if(known)*known=NO;
    SEL sel=NSSelectorFromString(name); NSMethodSignature *s=[obj methodSignatureForSelector:sel];
    if(!s||s.numberOfArguments!=2||!(s.methodReturnType[0]=='B'||s.methodReturnType[0]=='c'))return NO;
    if(known)*known=YES; return ((BOOL(*)(id,SEL))objc_msgSend)(obj,sel);
}
static NSNumber *PSFInteger(id obj,NSString *name) {
    SEL sel=NSSelectorFromString(name);
    NSMethodSignature *s=[obj methodSignatureForSelector:sel];
    if(!s||s.numberOfArguments!=2||!(s.methodReturnType[0]=='Q'||s.methodReturnType[0]=='q'))return nil;
    return @(((NSUInteger(*)(id,SEL))objc_msgSend)(obj,sel));
}
static NSNumber *PSFCounter(id obj){return PSFInteger(obj,@"significantEventsCounter");}
static NSString *PSFHash(NSString *value) {
    if(![value isKindOfClass:NSString.class]||!value.length||value.length>65536)return nil;
    NSData *data=[value dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,digest);
    NSMutableString *ret=[NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH*2];
    for(NSUInteger i=0;i<CC_SHA256_DIGEST_LENGTH;i++) [ret appendFormat:@"%02x",digest[i]];
    return ret;
}
static NSString *PSFKey(id media) {
    Class cls=NSClassFromString(@"PFPosterMedia");
    if(!cls||![media isKindOfClass:cls])return nil;
    id asset=PSFObject(media,@"assetUUID");
    if([asset isKindOfClass:NSString.class]&&[asset length])return PSFHash([@"asset:" stringByAppendingString:asset]);
    id sub=PSFObject(media,@"subpath");
    if([sub isKindOfClass:NSString.class]&&[sub length])return PSFHash([@"path:" stringByAppendingString:sub]);
    return nil;
}
static void PSFReadPrefs(BOOL force) {
    // Read on the first call, subsequently at most once per second, and on notification.
    @synchronized(PSFDomain) {
        CFAbsoluteTime now=CFAbsoluteTimeGetCurrent();
        if(!force&&now-PSFLastPrefs<1)return;
        PSFLastPrefs=now;
        CFPreferencesAppSynchronize((__bridge CFStringRef)PSFDomain);
        NSDictionary *file=[NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.rufwao.photoshufflefix.plist"]?:@{};
        id active=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Randomize"),(__bridge CFStringRef)PSFDomain))?:file[@"Randomize"];
        id diag=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Diagnostics"),(__bridge CFStringRef)PSFDomain))?:file[@"Diagnostics"];
        id gen=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Generation"),(__bridge CFStringRef)PSFDomain))?:file[@"Generation"];
        uint64_t generation=[gen respondsToSelector:@selector(unsignedLongLongValue)]?[gen unsignedLongLongValue]:0;
        BOOL newActive=[active respondsToSelector:@selector(boolValue)]?[active boolValue]:NO;
        BOOL newDiag=[diag respondsToSelector:@selector(boolValue)]?[diag boolValue]:YES;
        NSString *dir=PSFDir();
        NSString *prefsPath=[dir stringByAppendingPathComponent:@"settings.plist"];
        NSDictionary *local=prefsPath?[NSDictionary dictionaryWithContentsOfFile:prefsPath]:nil;
        uint64_t localGeneration=[local[@"Generation"] unsignedLongLongValue];
        if(localGeneration>generation) {
            generation=localGeneration;newActive=[local[@"Randomize"] boolValue];newDiag=[local[@"Diagnostics"] boolValue];
        }
        uint64_t state=0;
        if(PSFPrefToken>=0 && notify_get_state(PSFPrefToken,&state)==NOTIFY_STATUS_OK &&
            (psf_pref_flags(state)&PSF_P_VALID) && psf_pref_generation(state)>=generation) {
            generation=psf_pref_generation(state);
            newActive=(psf_pref_flags(state)&PSF_P_ACTIVE)!=0;newDiag=(psf_pref_flags(state)&PSF_P_DIAG)!=0;
        }
        // A stale global read must not undo a newer setting received over notify.
        if(generation>=PSFPrefGeneration){
            PSFActive=newActive;PSFDiagnostics=newDiag;PSFPrefGeneration=generation;
            if(generation>localGeneration && prefsPath &&
               [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]){
               [@{@"Generation":@(generation),@"Randomize":@(newActive),@"Diagnostics":@(newDiag)} writeToFile:prefsPath atomically:YES];
            }
        }
        PSFState((PSFActive?PSF_D_ACTIVE:0)|(PSFDiagnostics?PSF_D_ENABLED:0),PSF_D_ACTIVE|PSF_D_ENABLED);
    }
}
static void PSFPrefsChanged(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *obj,CFDictionaryRef userInfo) {
    (void)center;(void)observer;(void)name;(void)obj;(void)userInfo;
    PSFReadPrefs(YES);
}
static NSString *PSFDir(void) {
    // Preference/history only in the provider's own home, not Apple's poster data store.
    NSString *home=NSHomeDirectory();
    if(!home.length)return nil;
    return [home stringByAppendingPathComponent:@"Library/Application Support/PhotoShuffleFix"];
}
static void PSFLog(NSString *msg) {
    if(!PSFDiagnostics||!msg)return;
    // Bounded diagnostics, no media/config identifiers, no images/paths of photos.
    static dispatch_queue_t q;static dispatch_once_t once;
    dispatch_once(&once,^{q=dispatch_queue_create("com.rufwao.photoshufflefix.log",DISPATCH_QUEUE_SERIAL);});
    NSString *line=[NSString stringWithFormat:@"%@ %@\n",[NSDate date],msg];
    dispatch_async(q,^{
        if(++PSFLogCount>2000)return;
        NSLog(@"[PhotoShuffleFix] %@",msg);
        NSFileManager *fm=NSFileManager.defaultManager;
        // Prefer a convenient mobile log when the extension's sandbox allows it.
        NSString *dir=@"/var/mobile/Library/Logs";
        if(![fm isWritableFileAtPath:dir])dir=PSFDir();
        if(!dir){PSFState(PSF_D_LOG_FAILED,0);return;}
        if(![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]){PSFState(PSF_D_LOG_FAILED,0);return;}
        NSString *path=[dir stringByAppendingPathComponent:@"PhotoShuffleFix.log"];
        if([[[fm attributesOfItemAtPath:path error:NULL] objectForKey:NSFileSize] unsignedLongLongValue]>65536)
            [fm removeItemAtPath:path error:NULL];
        NSData *d=[line dataUsingEncoding:NSUTF8StringEncoding];
        BOOL wrote=NO;
        if(![fm fileExistsAtPath:path]) wrote=[d writeToFile:path atomically:YES];
        else @try {NSFileHandle *handle=[NSFileHandle fileHandleForWritingAtPath:path];if(handle){[handle seekToEndOfFile];[handle writeData:d];[handle closeFile];wrote=YES;}} @catch(__unused NSException *e){}
        if(!wrote&&![dir isEqual:PSFDir()]){
            NSString *fallback=PSFDir();
            if(fallback&&[fm createDirectoryAtPath:fallback withIntermediateDirectories:YES attributes:nil error:NULL]){
                NSString *f=[fallback stringByAppendingPathComponent:@"PhotoShuffleFix.log"];
                if([[[fm attributesOfItemAtPath:f error:NULL] objectForKey:NSFileSize] unsignedLongLongValue]>65536) [fm removeItemAtPath:f error:NULL];
                if(![fm fileExistsAtPath:f])wrote=[d writeToFile:f atomically:YES];
                else @try {NSFileHandle *handle=[NSFileHandle fileHandleForWritingAtPath:f];[handle seekToEndOfFile];[handle writeData:d];[handle closeFile];wrote=YES;} @catch(__unused NSException *e){}
            }
        }
        PSFState(wrote?PSF_D_LOG_OK:PSF_D_LOG_FAILED,0);
    });
}
static void PSFLoadHistory(void) {
    if(PSFHistory)return;
    NSString *dir=PSFDir(); PSFPath=[dir stringByAppendingPathComponent:@"state.plist"];
    NSDictionary *in=PSFPath?[NSDictionary dictionaryWithContentsOfFile:PSFPath]:nil;
    PSFHistory=[NSMutableDictionary dictionary];
    PSFPending=[NSMutableDictionary dictionary];
    if([in isKindOfClass:NSDictionary.class])for(id key in in){
        if(![key isKindOfClass:NSString.class]||[key length]!=64||PSFHistory.count>=64)continue;
        id entry=in[key];if(![entry isKindOfClass:NSDictionary.class])continue;
        NSArray *raw=entry[@"seen"]; if(![raw isKindOfClass:NSArray.class]||raw.count>PSF_MAX_MEDIA)continue;
        NSMutableArray *seen=[NSMutableArray array];
        for(id x in raw)if([x isKindOfClass:NSString.class]&&[x length]==64)[seen addObject:x];
        NSString *last=[entry[@"last"] isKindOfClass:NSString.class]&&[entry[@"last"] length]==64?entry[@"last"]:@"";
        PSFHistory[key]=[@{@"seen":seen,@"last":last} mutableCopy];
    }
}
static void PSFSaveHistory(void) {
    NSString *dir=PSFDir();
    if(!dir||!PSFPath||![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]||
       ![PSFHistory writeToFile:PSFPath atomically:YES])PSFLog(@"history persistence unavailable; in-memory only");
}
static BOOL PSFNormal(id controller,NSString **why) {
    id env=PSFObject(controller,@"environment");if(!env){if(why)*why=@"no rendering environment";return NO;}
    for(NSString *flag in @[@"pu_isPlayground",@"pu_isPreview",@"pu_isSnapshot"]){
        BOOL known=NO;BOOL yes=PSFBool(env,flag,&known);
        if(!known||yes){if(why)*why=[NSString stringWithFormat:@"%@=%@",flag,known?@"YES":@"unavailable"];return NO;}
    }
    return YES;
}
static NSDictionary *PSFInfo(id controller,NSString **why) {
    if(!PSFNormal(controller,why))return nil;
    id cfg=PSFObject(controller,@"posterConfiguration");
    Class configClass=NSClassFromString(@"PFPosterConfiguration");
    if(!configClass||![cfg isKindOfClass:configClass]){if(why)*why=@"configuration class missing";return nil;}
    id shuffle=PSFObject(cfg,@"shuffleConfiguration");
    if(!shuffle){if(why)*why=@"not shuffle configuration";return nil;}
    id media=PSFObject(cfg,@"media");
    if(![media isKindOfClass:NSArray.class]||[media count]<2||[media count]>PSF_MAX_MEDIA){if(why)*why=[NSString stringWithFormat:@"native pool count=%lu",(unsigned long)([media isKindOfClass:NSArray.class]?[media count]:0)];return nil;}
    NSArray *items=[media copy]; NSMutableArray *keys=[NSMutableArray arrayWithCapacity:items.count];
    for(id item in items){NSString *k=PSFKey(item);if(!k||[keys containsObject:k]){if(why)*why=@"missing/duplicate native media key";return nil;}[keys addObject:k];}
    id identifier=PSFObject(cfg,@"identifier");
    NSString *key=[identifier isKindOfClass:NSString.class]&&[identifier length]?
        PSFHash([@"config:" stringByAppendingString:identifier]):
        PSFHash([@"pool:" stringByAppendingString:[[keys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]]);
    NSNumber *counter=PSFCounter(controller);
    if(!key||!counter){if(why)*why=@"configuration key/counter unavailable";return nil;}
    NSString *token=objc_getAssociatedObject(controller,&PSFControllerTokenKey);
    if(!token){token=NSUUID.UUID.UUIDString;objc_setAssociatedObject(controller,&PSFControllerTokenKey,token,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
    return @{@"items":items,@"keys":keys,@"key":key,@"counter":counter,@"token":token,@"frequency":PSFInteger(shuffle,@"shuffleFrequency")?:@"unknown",@"type":PSFInteger(shuffle,@"shuffleType")?:@"unknown"};
}
static NSUInteger PSFAlias(NSDictionary *info) {
    @synchronized(PSFDomain){
        if(!PSFLogAliases)PSFLogAliases=[NSMutableDictionary dictionary];
        NSNumber *a=PSFLogAliases[info[@"key"]];
        if(!a){if(PSFLogAliases.count>=64)[PSFLogAliases removeAllObjects];a=@(PSFLogAliases.count+1);PSFLogAliases[info[@"key"]]=a;}
        return a.unsignedIntegerValue;
    }
}
static NSUInteger PSFOrdinal(NSArray *keys,NSString *value){
    NSUInteger idx=[keys indexOfObject:value?:@""];
    return idx==NSNotFound?0:idx+1;
}
static NSMutableDictionary *PSFEntry(NSDictionary *info) {
    PSFLoadHistory();NSString *key=info[@"key"];
    NSMutableDictionary *entry=PSFHistory[key];
    if(!entry){
        if(PSFHistory.count>=64){NSString *victim=PSFHistory.allKeys.firstObject;if(victim){[PSFHistory removeObjectForKey:victim];[PSFPending removeObjectForKey:victim];}}
        entry=[@{@"seen":[NSMutableArray array],@"last":@""} mutableCopy];PSFHistory[key]=entry;
    }
    NSArray *keys=info[@"keys"];
    NSMutableArray *seen=[entry[@"seen"] mutableCopy];
    [seen filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id x,NSDictionary *bindings){(void)bindings;return [keys containsObject:x];}]];
    entry[@"seen"]=seen;
    if(![keys containsObject:entry[@"last"]]) entry[@"last"]=@"";
    return entry;
}
static void PSFConfirm(id controller,NSDictionary *info) {
    if(!info)return;
    NSString *current=PSFKey(PSFObject(controller,@"currentPosterMedia"));
    if(!current||![info[@"keys"] containsObject:current])return;
    PSFLog([NSString stringWithFormat:@"display set=%lu event=%@ current=%lu/%lu mode=%@",(unsigned long)PSFAlias(info),info[@"counter"],(unsigned long)PSFOrdinal(info[@"keys"],current),(unsigned long)[info[@"keys"] count],PSFActive?@"randomize":@"observe"]);
    if(!PSFActive)return;
    @synchronized(PSFDomain){
        NSMutableDictionary *entry=PSFEntry(info);
        if([entry[@"last"] isEqual:current])return;
        NSDictionary *pending=PSFPending[info[@"key"]];
        BOOL match=[pending[@"selected"] isEqual:current]&&[pending[@"counter"] isEqual:info[@"counter"]]&&[pending[@"token"] isEqual:info[@"token"]];
        NSMutableArray *seen=entry[@"seen"];
        if(match&&[pending[@"reset"] boolValue])[seen removeAllObjects];
        if(![seen containsObject:current])[seen addObject:current];
        entry[@"last"]=current;PSFSaveHistory();
        PSFLog([NSString stringWithFormat:@"confirmed selection: seen=%lu total=%lu selectedByTweak=%d",(unsigned long)seen.count,(unsigned long)[info[@"keys"] count],match]);
    }
}
static id PSFChoose(id controller,id native) {
    PSFReadPrefs(NO);
    PSFState(PSF_D_EVENT,0);
    NSString *why=nil; NSDictionary *info=PSFInfo(controller,&why);
    if(!info){PSFLog([NSString stringWithFormat:@"next: native fallback (%@)",why?:@"unknown"]);return native;}
    NSArray *keys=info[@"keys"], *items=info[@"items"];
    NSString *nativeKey=PSFKey(native);if(!nativeKey||![keys containsObject:nativeKey]){PSFLog(@"next: native choice not in configured pool; unchanged");return native;}
    PSFState(PSF_D_ELIGIBLE,0);
    PSFLog([NSString stringWithFormat:@"next: eligible set=%lu event=%@ count=%lu native=%lu current=%lu frequency=%@ type=%@ mode=%@",(unsigned long)PSFAlias(info),info[@"counter"],(unsigned long)keys.count,(unsigned long)PSFOrdinal(keys,nativeKey),(unsigned long)PSFOrdinal(keys,PSFKey(PSFObject(controller,@"currentPosterMedia"))),info[@"frequency"],info[@"type"],PSFActive?@"randomize":@"observe"]);
    if(!PSFActive)return native;
    PSFConfirm(controller,info);
    @synchronized(PSFDomain){
        NSMutableDictionary *entry=PSFEntry(info);
        NSString *key=info[@"key"];NSNumber *counter=info[@"counter"];
        NSDictionary *p=PSFPending[key];
        if([p[@"counter"] isEqual:counter]&&[p[@"token"] isEqual:info[@"token"]]){
            NSUInteger cached=[keys indexOfObject:p[@"selected"]?:@""];
            if(cached!=NSNotFound)return items[cached]; // same event, same decision
        }
        NSString *current=PSFKey(PSFObject(controller,@"currentPosterMedia"));
        NSUInteger avoid=[keys indexOfObject:current?:entry[@"last"]?:@""];
        bool seen[PSF_MAX_MEDIA]={0}; size_t candidates[PSF_MAX_MEDIA]; bool reset=false;
        NSArray *visited=entry[@"seen"];
        for(NSUInteger i=0;i<keys.count;i++)seen[i]=[visited containsObject:keys[i]];
        size_t count=psf_candidates(seen,keys.count,avoid==NSNotFound?PSF_NO_INDEX:avoid,candidates,&reset);
        if(!count)return native;
        NSUInteger selected=candidates[arc4random_uniform((uint32_t)count)];
        PSFPending[key]=@{@"counter":counter,@"token":info[@"token"],@"selected":keys[selected],@"reset":@(reset)};
        PSFLog([NSString stringWithFormat:@"chosen set=%lu event=%@ photo=%lu/%lu (remaining=%lu newCycle=%d)",(unsigned long)PSFAlias(info),info[@"counter"],(unsigned long)(selected+1),(unsigned long)keys.count,(unsigned long)count,reset]);
        return items[selected];
    }
}
%group PhotoShuffleFix
%hook PUWallpaperPosterController
-(id)_nextPosterMedia {
    id native=%orig; // preserve native side effects, choose only existing native media.
    @try{return PSFChoose(self,native);} @catch(__unused NSException *e){PSFLog(@"selection exception; native fallback");return native;}
}
-(void)_updateCurrentPosterMedia {
    %orig;
    @try {PSFReadPrefs(NO);PSFConfirm(self,PSFInfo(self,NULL));}
    @catch(__unused NSException *e){PSFLog(@"confirmation exception; native unchanged");}
}
%end
%end
static void PSFTryInstall(void) {
    if(PSFHooked)return;
    Class cls=NSClassFromString(@"PUWallpaperPosterController");
    Method next=cls?class_getInstanceMethod(cls,NSSelectorFromString(@"_nextPosterMedia")):NULL;
    Method update=cls?class_getInstanceMethod(cls,NSSelectorFromString(@"_updateCurrentPosterMedia")):NULL;
    if(!next||!update)return;
    char nextRet[8]={0},updateRet[8]={0};
    method_getReturnType(next,nextRet,sizeof(nextRet));method_getReturnType(update,updateRet,sizeof(updateRet));
    if(method_getNumberOfArguments(next)!=2||method_getNumberOfArguments(update)!=2||
       nextRet[0]!='@'||updateRet[0]!='v'){PSFLog(@"unknown runtime signature; no hook installed");return;}
    %init(PhotoShuffleFix); PSFHooked=YES; PSFState(PSF_D_HOOKED,0); PSFLog(@"PhotoShuffleFix beta2 hooked verified runtime selectors");
}
%ctor {
    if(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion!=16)return;
    NSString *process=NSProcessInfo.processInfo.processName;
    NSString *bundle=NSBundle.mainBundle.bundleIdentifier;
    if(![process isEqualToString:@"PhotosPosterProvider"]&&![bundle isEqualToString:@"com.apple.PhotosUIPrivate.PhotosPosterProvider"])return;
    int t=-1;
    if(notify_register_check(PSF_DIAG_NAME,&t)==NOTIFY_STATUS_OK)PSFDiagToken=t;
    t=-1;if(notify_register_check(PSF_PREF_NAME,&t)==NOTIFY_STATUS_OK)PSFPrefToken=t;
    PSFState(PSF_D_LOADED,0);
    PSFReadPrefs(YES);
    PSFLog(@"PhotoShuffleFix beta2 loaded in PhotosPosterProvider");
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),&PSFLock,PSFPrefsChanged,
        CFSTR("com.rufwao.photoshufflefix/preferences.changed"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
    PSFTryInstall();
    if(!PSFHooked)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.25*NSEC_PER_SEC)),dispatch_get_main_queue(),^{PSFTryInstall();});
    if(!PSFHooked)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.0*NSEC_PER_SEC)),dispatch_get_main_queue(),^{PSFTryInstall();if(!PSFHooked)PSFLog(@"runtime class/signature unavailable; inactive");});
}
