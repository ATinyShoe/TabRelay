#import "../App/Sources/PointerCapture.h"
#import <GameController/GameController.h>

@interface PointerCapture (MouseTest)
- (void)startRawMouse;
@end
@interface MouseButtonStub : NSObject
@property(copy) GCControllerButtonValueChangedHandler pressedChangedHandler;
@end
@implementation MouseButtonStub
@end
@interface MouseStub : NSObject
@property(copy) GCMouseMoved mouseMovedHandler;
@property(strong) MouseButtonStub *leftButton;
@property(strong) dispatch_queue_t handlerQueue;
@end
@implementation MouseStub
- (id)mouseInput { return self; }
- (id)rightButton { return nil; }
- (id)middleButton { return nil; }
@end
@interface TimedPointer : PointerCapture
@property NSTimeInterval now;
@end
@implementation TimedPointer
- (GCMouse *)connectedMouse { return nil; }
- (BOOL)hasPointerFocus { return self.active; }
- (NSTimeInterval)motionTime { return self.now; }
@end

static void check(BOOL ok, NSString *msg) { if (!ok) { NSLog(@"FAIL: %@",msg); exit(1); } }
static NSEvent *move(CGEventTimestamp stamp, int dx, int dy) {
    CGEventRef cg = CGEventCreateMouseEvent(NULL,kCGEventMouseMoved,CGPointMake(50,60),kCGMouseButtonLeft);
    CGEventSetTimestamp(cg,stamp);
    CGEventSetIntegerValueField(cg,kCGMouseEventDeltaX,dx);
    CGEventSetIntegerValueField(cg,kCGMouseEventDeltaY,dy);
    NSEvent *event = [NSEvent eventWithCGEvent:cg]; CFRelease(cg); return event;
}
int main(void) {
    @autoreleasepool {
        TimedPointer *ptr = [TimedPointer new]; ptr.now = 1;
        [ptr setValue:@YES forKey:@"active"];
        NSMutableArray<NSData *> *reports = [NSMutableArray array];
        ptr.tryMotion = ^BOOL(NSData *data) { [reports addObject:data]; return YES; };
        NSEvent *sample = move(1000000000,3,-4);
        [ptr consume:sample];
        check(reports.count==1,@"AppKit fallback forwards normal motion");
        const int8_t *sent = reports[0].bytes;
        check(sent[1]==3 && sent[2]==-4,@"relative axes preserved");
        // Simulate an earlier Quartz callback for the exact same packet.
        [ptr setValue:@YES forKey:@"lastMoveEarly"];
        [ptr consume:sample]; check(reports.count==1,@"ignore duplicate delivery through AppKit");
        ptr.now += .008;
        [ptr consume:move(1008000000,4,1)]; check(reports.count==2,@"normal 125 Hz input sends immediately");
        ptr.now += .010;
        [reports removeAllObjects];
        for (int i = 0; i < 24; i++) [ptr consume:move(1020000000+i,3,-1)];
        check(reports.count == 1,@"first motion is immediate and burst does not flood the controller");
        ptr.now += .005;
        NSTimer *tail = [ptr valueForKey:@"motionTimer"]; [tail fire];
        check(reports.count == 2,@"final delta delivered on timer without additional input");
        const int8_t *merged = reports.lastObject.bytes;
        check(merged[1] == 69 && merged[2] == -23,@"preserve entire coalesced displacement");

        [reports removeAllObjects]; ptr.now += .008;
        [ptr consume:move(1040000000,300,-200)];
        check(reports.count == 2,@"large displacement uses both slots without waiting");
        ptr.now += .005;
        [(NSTimer *)[ptr valueForKey:@"motionTimer"] fire];
        NSInteger totalX = 0, totalY = 0;
        for (NSData *data in reports) {
            const int8_t *axes = data.bytes; totalX += axes[1]; totalY += axes[2];
        }
        check(totalX == 300 && totalY == -200, @"all large signed deltas survive splitting");
        [reports removeAllObjects];
        ptr.send = ^(NSData *data) { [reports addObject:data]; };
        [ptr consume:move(1050000000,8,0)];
        CGEventRef click = CGEventCreateMouseEvent(NULL,kCGEventLeftMouseDown,CGPointZero,kCGMouseButtonLeft);
        [ptr consume:[NSEvent eventWithCGEvent:click]]; CFRelease(click);
        const uint8_t beforeClick[] = {0,8,0,0,0}, clickDown[] = {1,0,0,0,0};
        check(reports.count == 2 && [reports[0] isEqual:[NSData dataWithBytes:beforeClick length:5]] &&
              [reports[1] isEqual:[NSData dataWithBytes:clickDown length:5]], @"queued movement precedes click");
        puts("PASS: immediate normal motion, duplicate suppression, burst coalescing, final displacement and click order");
        TimedPointer *smooth = [TimedPointer new]; smooth.now = 2; smooth.smoothMovement = YES;
        [smooth setValue:@YES forKey:@"active"];
        [reports removeAllObjects];
        __block BOOL writable = YES;
        smooth.tryMotion = ^BOOL(NSData *data) { if (writable) [reports addObject:data]; return writable; };
        smooth.send = ^(NSData *data) { [reports addObject:data]; };
        [smooth consume:move(2000000000,12,-6)];
        check(((const int8_t *)reports.lastObject.bytes)[1] == 12, @"first sample stays immediate");
        smooth.now += .012;
        [smooth consume:move(2012000000,12,-6)];
        const int8_t *front = reports.lastObject.bytes;
        check(reports.count == 2 && front[1] == 8 && front[2] == -4, @"spread measured displacement on both axes");
        smooth.now += .0061;
        [(NSTimer *)[smooth valueForKey:@"motionTimer"] fire];
        const int8_t *rest = reports.lastObject.bytes;
        check(reports.count == 3 && rest[1] == 4 && rest[2] == -2, @"deliver remainder on stop without overshoot");
        [smooth flushMotion]; check(reports.count == 3, @"stationary pointer stays stationary");
        smooth.now += .010; writable = NO;
        [smooth consume:move(2028000000,-9,3)];
        check(reports.count == 3, @"busy channel retains measured displacement");
        smooth.now += .010; writable = YES; [smooth flushMotion];
        check(reports.count == 4 && ((const int8_t *)reports.lastObject.bytes)[1] == -9, @"busy recovery drains in full");
        smooth.now += .009; [smooth consume:move(2047000000,9,0)];
        CGEventRef press = CGEventCreateMouseEvent(NULL,kCGEventLeftMouseDown,CGPointZero,kCGMouseButtonLeft);
        [smooth consume:[NSEvent eventWithCGEvent:press]]; CFRelease(press);
        check(reports.count == 7 && ((const int8_t *)reports[5].bytes)[1] == 3 &&
              ((const int8_t *)reports[6].bytes)[0] == 1, @"click uses the exact target position");
        TimedPointer *direct = [TimedPointer new]; direct.now = 3; direct.smoothMovement = YES;
        direct.preferredSource = PointerSourceTrackpad;
        [direct setValue:@YES forKey:@"active"];
        [reports removeAllObjects];
        direct.tryMotion = ^BOOL(NSData *d){ [reports addObject:d]; return YES; };
        direct.send = ^(NSData *d){ [reports addObject:d]; };
        [direct moveTrackpadByX:0 y:0]; // Anchor.
        [direct moveTrackpadByX:12 y:4]; direct.now += .008;
        [direct consume:move(3008000000,12,4)];
        [direct moveTrackpadByX:12 y:4];
        check(reports.count==2 && ((const int8_t *)reports.lastObject.bytes)[1]==12,
              @"contact input cannot be doubled or delayed by smoothing");
        [direct setValue:@(PointerSourceSystem) forKey:@"activeSource"];
        direct.preferredSource = PointerSourceMouse;
        [direct startRawMouse];
        MouseStub *mouse = [MouseStub new]; mouse.leftButton = [MouseButtonStub new];
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidConnectNotification object:mouse];
        check(direct.activeSource==PointerSourceMouse && mouse.mouseMovedHandler, @"raw mouse connects");
        direct.now += .010; [reports removeAllObjects];
        GCMouseMoved stale = mouse.mouseMovedHandler;
        stale((id)mouse,12,4);
        [direct consume:move(3018000000,12,-4)];
        mouse.leftButton.pressedChangedHandler((id)mouse.leftButton,1,YES);
        direct.now += .008; stale((id)mouse,9,-3);
        check(reports.count==3 && ((const int8_t *)reports[0].bytes)[2]==-4 &&
              ((const int8_t *)reports[2].bytes)[0]==1, @"raw drag has ordered buttons and one copy of motion");
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidDisconnectNotification object:mouse];
        stale((id)mouse,10,10);
        check(direct.activeSource==PointerSourceSystem && reports.count==4 && ((const uint8_t *)reports[3].bytes)[0]==0,
              @"unplug releases held button and ignores a stale callback");
        direct.now += .008; [direct consume:move(3034000000,2,0)];
        check(reports.count==5, @"window fallback resumes after unplug");
        puts("PASS: alternate input sources, no duplicate motion, raw drag, unplug and fallback");
        puts("PASS: paced pointer, immediate start, exact stop, radio backpressure and click position");
    }
}
