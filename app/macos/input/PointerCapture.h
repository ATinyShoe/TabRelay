#import <Cocoa/Cocoa.h>
typedef NS_ENUM(NSInteger, PointerSource) {
    PointerSourceSystem, PointerSourceTrackpad, PointerSourceMouse
};
@interface PointerCapture : NSObject
@property(nonatomic, readonly) BOOL active;
@property(nonatomic) BOOL smoothMovement;
@property(nonatomic) NSInteger trackpadSensitivity;
@property(nonatomic) NSInteger mouseReportIntervalMS;
@property(nonatomic) NSInteger fastMouseReportIntervalMS;
@property(nonatomic, copy) void (^send)(NSData *report);
@property(nonatomic, copy) BOOL (^tryMotion)(NSData *report);
@property(nonatomic, copy) BOOL (^usesWideMouseReports)(void);
@property(nonatomic) BOOL shareMouse, shareTrackpad, rawMouseMovement, trackpadContacts;
@property(nonatomic) BOOL lowLatency;
@property(nonatomic) NSInteger pointerRateCap;
@property(nonatomic, copy) void (^onMiddleClick)(void);
@property(nonatomic, readonly) PointerSource activeSource;
@property(nonatomic, copy) void (^sourceChanged)(void);
- (void)moveTrackpadByX:(double)x y:(double)y;
- (void)endTrackpadContactAtTime:(NSTimeInterval)timestamp;
- (void)flushMotion;
- (BOOL)startInWindow:(NSWindow *)window;
- (BOOL)consume:(NSEvent *)event;
- (void)stop;
@end
