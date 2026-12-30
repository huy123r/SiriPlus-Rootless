#import "SiriPlusC.h"
#import <UIKit/UIKit.h>
#import <rootless.h>
#import <objc/message.h>

extern CFTypeRef _Nullable MGCopyAnswer(CFStringRef property) __attribute__((weak_import));

@implementation ObjCBridge

+ (nullable NSString *)getUDID {
    if (MGCopyAnswer == NULL) {
        return nil;
    }
    CFTypeRef udid = MGCopyAnswer(CFSTR("UniqueDeviceID"));
    if (udid == NULL) {
        return nil;
    }
    return CFBridgingRelease(udid);
}

+ (NSString *)getRootPath:(NSString *)path {
    return ROOT_PATH_NS(path);
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)installedApplications {
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspaceClass) {
        return @[];
    }
    SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
    if (![workspaceClass respondsToSelector:defaultSel]) {
        return @[];
    }
    id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultSel);
    SEL allAppsSel = NSSelectorFromString(@"allInstalledApplications");
    if (!workspace || ![workspace respondsToSelector:allAppsSel]) {
        return @[];
    }
    NSArray *proxies = ((id (*)(id, SEL))objc_msgSend)(workspace, allAppsSel);
    if (![proxies isKindOfClass:[NSArray class]]) {
        return @[];
    }

    SEL bundleIDSel = NSSelectorFromString(@"applicationIdentifier");
    SEL nameSel = NSSelectorFromString(@"localizedName");
    SEL itemNameSel = NSSelectorFromString(@"itemName");
    SEL typeSel = NSSelectorFromString(@"applicationType");

    NSMutableArray<NSDictionary<NSString *, NSString *> *> *result = [NSMutableArray array];
    for (id proxy in proxies) {
        if (![proxy respondsToSelector:bundleIDSel]) {
            continue;
        }
        NSString *bundleID = ((id (*)(id, SEL))objc_msgSend)(proxy, bundleIDSel);
        if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) {
            continue;
        }
        NSString *appType = @"";
        if ([proxy respondsToSelector:typeSel]) {
            id rawType = ((id (*)(id, SEL))objc_msgSend)(proxy, typeSel);
            if ([rawType isKindOfClass:[NSString class]]) {
                appType = rawType;
            }
        }
        if ([appType isEqualToString:@"Hidden"] || [appType isEqualToString:@"Internal"]) {
            continue;
        }
        NSString *displayName = nil;
        if ([proxy respondsToSelector:nameSel]) {
            id rawName = ((id (*)(id, SEL))objc_msgSend)(proxy, nameSel);
            if ([rawName isKindOfClass:[NSString class]] && ((NSString *)rawName).length > 0) {
                displayName = rawName;
            }
        }
        if ((!displayName || displayName.length == 0) && [proxy respondsToSelector:itemNameSel]) {
            id rawItem = ((id (*)(id, SEL))objc_msgSend)(proxy, itemNameSel);
            if ([rawItem isKindOfClass:[NSString class]] && ((NSString *)rawItem).length > 0) {
                displayName = rawItem;
            }
        }
        if (!displayName || displayName.length == 0) {
            displayName = bundleID;
        }
        [result addObject:@{
            @"bundleID": bundleID,
            @"name": displayName
        }];
    }
    return result;
}

+ (BOOL)openApplicationWithBundleID:(NSString *)bundleID {
    if (!bundleID || bundleID.length == 0) {
        return NO;
    }

    // 1. Prefer SpringBoard's native launchApplicationWithIdentifier:suspended: (accurate return value on iOS 14-16)
    UIApplication *app = [UIApplication sharedApplication];
    SEL sbLaunchSel = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
    if (app && [app respondsToSelector:sbLaunchSel]) {
        BOOL launched = ((BOOL (*)(id, SEL, NSString *, BOOL))objc_msgSend)(app, sbLaunchSel, bundleID, NO);
        if (launched) {
            return YES;
        }
    }

    // 2. Fallback to FBSSystemService openApplication:options:withResult:
    Class fbsClass = NSClassFromString(@"FBSSystemService");
    SEL sharedSel = NSSelectorFromString(@"sharedService");
    SEL fbsOpenSel = NSSelectorFromString(@"openApplication:options:withResult:");
    if (fbsClass && [fbsClass respondsToSelector:sharedSel]) {
        id service = ((id (*)(id, SEL))objc_msgSend)(fbsClass, sharedSel);
        if (service && [service respondsToSelector:fbsOpenSel]) {
            void (^emptyResult)(NSError *) = ^(NSError *err) {};
            ((void (*)(id, SEL, NSString *, NSDictionary *, id))objc_msgSend)(service, fbsOpenSel, bundleID, nil, emptyResult);
            return YES;
        }
    }

    // 3. Final fallback to LSApplicationWorkspace
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
    SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (workspaceClass && [workspaceClass respondsToSelector:defaultSel]) {
        id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultSel);
        if (workspace && [workspace respondsToSelector:openSel]) {
            ((void (*)(id, SEL, NSString *))objc_msgSend)(workspace, openSel, bundleID);
            // LSApplicationWorkspace dispatches asynchronously via FrontBoard and often returns NO even on success
            return YES;
        }
    }

    return NO;
}

+ (BOOL)isTextRequestInfo:(nullable id)info {
    if (!info) {
        return NO;
    }
    @try {
        SEL textSel = NSSelectorFromString(@"text");
        if ([info respondsToSelector:textSel]) {
            id rawText = ((id (*)(id, SEL))objc_msgSend)(info, textSel);
            if ([rawText isKindOfClass:[NSString class]] && ((NSString *)rawText).length > 0) {
                return YES;
            }
        }
    } @catch (NSException *exception) {
        NSLog(@"[SiriPlus] isTextRequestInfo exception: %@", exception);
    }
    return NO;
}

+ (void)dismissAppleSiriIfPresented {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            Class ctrlClass = NSClassFromString(@"SBAssistantController");
            if (!ctrlClass) {
                return;
            }
            SEL sharedSel = NSSelectorFromString(@"sharedInstanceIfExists");
            if (![ctrlClass respondsToSelector:sharedSel]) {
                sharedSel = NSSelectorFromString(@"sharedInstance");
            }
            if (![ctrlClass respondsToSelector:sharedSel]) {
                return;
            }
            id ctrl = ((id (*)(id, SEL))objc_msgSend)(ctrlClass, sharedSel);
            if (!ctrl) {
                return;
            }
            SEL dismissSel = NSSelectorFromString(@"dismissAssistantViewIfNecessary");
            if ([ctrl respondsToSelector:dismissSel]) {
                ((void (*)(id, SEL))objc_msgSend)(ctrl, dismissSel);
                return;
            }
            SEL dismissAnimSel = NSSelectorFromString(@"dismissAssistantViewIfNecessaryWithAnimation:");
            if ([ctrl respondsToSelector:dismissAnimSel]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(ctrl, dismissAnimSel, 1);
            }
        } @catch (NSException *exception) {
            NSLog(@"[SiriPlus] dismissAppleSiriIfPresented exception: %@", exception);
        }
    });
}

+ (BOOL)runSafely:(void (NS_NOESCAPE ^)(void))block error:(NSError * _Nullable * _Nullable)error {
    @try {
        if (block) {
            block();
        }
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSString *reason = exception.reason ?: exception.name ?: @"Objective-C exception";
            *error = [NSError errorWithDomain:@"com.uckermark.siriplus.objc"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: reason}];
        }
        return NO;
    }
}

@end
