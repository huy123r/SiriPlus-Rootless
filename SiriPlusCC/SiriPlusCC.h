#import <UIKit/UIKit.h>

#if __has_include(<ControlCenterUIKit/CCUIToggleModule.h>)
#import <ControlCenterUIKit/CCUIToggleModule.h>
#else
@interface CCUIToggleModule : NSObject
@property (nonatomic, readonly, copy) UIImage *iconGlyph;
@property (nonatomic, readonly, copy) UIColor *selectedColor;
@property (nonatomic, assign, getter=isSelected) BOOL selected;
- (void)refreshState;
@end
#endif

@interface SiriPlusCC : CCUIToggleModule
@end
