#import "ObjCBridge.h"
#import <rootless.h>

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

@end
