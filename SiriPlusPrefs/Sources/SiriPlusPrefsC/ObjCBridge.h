#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ObjCBridge : NSObject
+ (nullable NSString *)getUDID;
+ (NSString *)getRootPath:(NSString *)path;
@end

NS_ASSUME_NONNULL_END
