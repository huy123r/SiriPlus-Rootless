#import "SiriPlusCC.h"
#import <CoreFoundation/CoreFoundation.h>
#import <rootless.h>

static NSString *const kSiriPlusPrefsPath = @"/var/mobile/Library/Preferences/com.uckermark.siriplus.plist";

static UIImage *ResizeImage(UIImage *image, CGSize targetSize) {
    if (!image) {
        return nil;
    }
    UIGraphicsBeginImageContextWithOptions(targetSize, NO, 0.0);
    [image drawInRect:CGRectMake(0.0, 0.0, targetSize.width, targetSize.height)];
    UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return resized;
}

@implementation SiriPlusCC

- (UIImage *)iconGlyph {
    UIImage *glyph = [UIImage systemImageNamed:@"brain.head.profile"];
    if (!glyph) {
        glyph = [UIImage systemImageNamed:@"sparkles"];
    }
    return ResizeImage(glyph, CGSizeMake(40.0, 40.0));
}

- (UIColor *)selectedColor {
    return [UIColor blueColor];
}

- (BOOL)isSelected {
    NSString *path = ROOT_PATH_NS(kSiriPlusPrefsPath);
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
    NSNumber *enabled = prefs[@"tweakEnabled"];
    return enabled ? [enabled boolValue] : YES;
}

- (void)setSelected:(BOOL)selected {
    NSString *path = ROOT_PATH_NS(kSiriPlusPrefsPath);
    NSMutableDictionary *prefs = [NSMutableDictionary dictionaryWithContentsOfFile:path];
    if (!prefs) {
        prefs = [NSMutableDictionary dictionary];
    }
    prefs[@"tweakEnabled"] = @(selected);
    [prefs writeToFile:path atomically:YES];

    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.uckermark.siriplus"),
        NULL,
        NULL,
        YES
    );

    [super refreshState];
}

@end
