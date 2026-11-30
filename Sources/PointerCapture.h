#import <Cocoa/Cocoa.h>
@interface PointerCapture : NSObject
@property(nonatomic, readonly) BOOL active;
@property(nonatomic) BOOL smoothMovement;
@property(nonatomic, copy) void (^send)(NSData *report);
@property(nonatomic, copy) BOOL (^tryMotion)(NSData *report);
- (void)flushMotion;
- (BOOL)startInWindow:(NSWindow *)window;
- (BOOL)consume:(NSEvent *)event;
- (void)stop;
@end
