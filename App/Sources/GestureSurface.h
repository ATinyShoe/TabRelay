#import <Cocoa/Cocoa.h>

@interface GestureSurface : NSView
@property(nonatomic, copy) void (^onVerticalSwipe)(BOOL upward);
@property(nonatomic, copy) BOOL (^sharingIsActive)(void);
@property(nonatomic, copy) void (^onInterceptionLost)(void);
@property(nonatomic, readonly) BOOL trackingThree;
@property(nonatomic, copy) void (^onSingleFingerMove)(double x, double y);
- (BOOL)startInterception;
- (void)stopInterception;
@end
