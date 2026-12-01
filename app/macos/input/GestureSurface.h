#import <Cocoa/Cocoa.h>

@interface GestureSurface : NSView
@property(nonatomic, copy) void (^onVerticalSwipe)(BOOL upward);
@property(nonatomic) BOOL requiresDoubleTap;
@property(nonatomic, copy) void (^onTwoFingerTap)(void);
@property(nonatomic, copy) void (^onSingleFingerMove)(double x, double y);
@property(nonatomic, copy) void (^onSingleFingerEnd)(NSTimeInterval timestamp);
@property(nonatomic, readonly) BOOL trackingThree;
- (BOOL)consumeSecondaryClick:(NSEvent *)event;
- (void)noteScroll;
- (void)reset;
@end
