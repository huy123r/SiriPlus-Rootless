#import "SiriPlusC.h"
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
        // Skip hidden internal daemons that cannot be launched as user apps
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
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspaceClass) {
        return NO;
    }
    SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
    if (![workspaceClass respondsToSelector:defaultSel]) {
        return NO;
    }
    id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultSel);
    SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (!workspace || ![workspace respondsToSelector:openSel]) {
        return NO;
    }
    return ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(workspace, openSel, bundleID);
}

@end
