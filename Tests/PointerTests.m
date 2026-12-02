#import "input/PointerCapture.h"
#import <GameController/GameController.h>

@interface PointerCapture (MouseTest)
- (void)startRawMouse;
- (void)observeMouse:(GCMouse *)mouse;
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
@interface ScrollSample : NSObject
@property BOOL hasPreciseScrollingDeltas;
@property NSEventPhase phase, momentumPhase;
@property CGFloat scrollingDeltaX, scrollingDeltaY;
@end
@implementation ScrollSample
- (NSEventType)type { return NSEventTypeScrollWheel; }
@end
@interface TimedPointer : PointerCapture
@property NSTimeInterval now;
@end
@implementation TimedPointer
- (instancetype)init {
    if ((self = [super init])) self.usesWideMouseReports = ^BOOL{ return NO; };
    return self;
}
- (NSArray<GCMouse *> *)connectedMice { return @[]; }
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
static NSEvent *touchMove(CGEventTimestamp stamp, int dx, int dy) {
    CGEventRef cg = CGEventCreateCopy(move(stamp,dx,dy).CGEvent);
    CGEventSetIntegerValueField(cg,kCGMouseEventSubtype,NSEventSubtypeTouch);
    NSEvent *event = [NSEvent eventWithCGEvent:cg]; CFRelease(cg); return event;
}
static NSEvent *clickEvent(CGEventType type, CGMouseButton button, BOOL touch) {
    CGEventRef cg = CGEventCreateMouseEvent(NULL,type,CGPointZero,button);
    if (touch) CGEventSetIntegerValueField(cg,kCGMouseEventSubtype,NSEventSubtypeTouch);
    NSEvent *event = [NSEvent eventWithCGEvent:cg]; CFRelease(cg); return event;
}
typedef void (^MouseStep)(int x, int y);

static NSPoint sumLegacyMotion(NSArray<NSData *> *reports) {
    NSPoint sum = NSZeroPoint;
    for (NSData *report in reports) {
        check(report.length == 5, @"expected legacy mouse report");
        const int8_t *axis = report.bytes;
        sum.x += axis[1]; sum.y += axis[2];
    }
    return sum;
}

static void warmMouseCadence(TimedPointer *p, MouseStep sample, NSTimeInterval period) {
    p.now += .1;
    // Let every previous tail drain, just as a running main loop would.
    [p flushMotion];
    for (int i = 0; i < 6; i++) {
        NSTimeInterval start = p.now;
        sample(181,-81);
        p.now = start + period/2 + .000001; [p flushMotion];
        p.now = start + period;
    }
}

static void testOverflowPacing(BOOL raw) {
    TimedPointer *p = [TimedPointer new];
    p.now = 40; p.smoothMovement = YES; p.rawMouseMovement = YES;
    p.mouseReportIntervalMS = p.fastMouseReportIntervalMS = 4;
    [p setValue:@YES forKey:@"active"];
    MouseStub *mouse = [MouseStub new]; mouse.leftButton = [MouseButtonStub new];
    if (raw) { [p startRawMouse]; [p observeMouse:(id)mouse]; }
    MouseStep sample = ^(int x, int y) {
        if (raw) mouse.mouseMovedHandler((id)mouse,x,-y);
        else [p consume:move(llround(p.now * 1e9),x,y)];
    };
    __block BOOL writable = YES;
    NSMutableArray<NSData *> *reports = [NSMutableArray array];
    p.tryMotion = ^BOOL(NSData *r) { if (writable) [reports addObject:r]; return writable; };
    p.send = ^(NSData *r) { [reports addObject:r]; };
    sample(181,-81);
    check(reports.count == 2 && NSEqualPoints(sumLegacyMotion(reports),NSMakePoint(181,-81)),
          @"first 8-bit overflow after idle is submitted immediately");
    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; sample(181,-81);
    NSPoint front = sumLegacyMotion(reports);
    check(reports.count == 1 && fabs(front.x-90.5)==.5 && fabs(front.y+40.5)==.5,
          @"stable fast 8-bit movement sends a balanced first half");
    p.now += .0035; [p flushMotion];
    check(reports.count == 1, @"early writable callback cannot release a reserved half");
    p.now += .00051;
    [(NSTimer *)[p valueForKey:@"motionTimer"] fire];
    check(reports.count == 2 && NSEqualPoints(sumLegacyMotion(reports),NSMakePoint(181,-81)),
          @"a final timer delivers the signed odd remainder exactly once");
    [p flushMotion]; check(reports.count == 2, @"idle callback adds no extra motion");

    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; sample(181,-81);
    p.now += .001; sample(-181,81);
    p.now += .010; [p flushMotion];
    check(reports.count >= 3 && NSEqualPoints(sumLegacyMotion([reports subarrayWithRange:NSMakeRange(0,2)]), NSMakePoint(181,-81)) &&
          NSEqualPoints(sumLegacyMotion(reports),NSZeroPoint),
          @"early reversal releases the previous endpoint before starting the return stroke");

    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; sample(181,-81); p.now += .001;
    if (raw) mouse.leftButton.pressedChangedHandler((id)mouse.leftButton,1,YES);
    else [p consume:clickEvent(kCGEventLeftMouseDown,kCGMouseButtonLeft,NO)];
    check(reports.count == 3 && NSEqualPoints(sumLegacyMotion(reports), NSMakePoint(181,-81)) &&
          ((const uint8_t *)reports[1].bytes)[0] == 0 && ((const uint8_t *)reports[2].bytes)[0] == 1,
          @"click follows both motion packets even before the tail deadline");
    if (raw) mouse.leftButton.pressedChangedHandler((id)mouse.leftButton,0,NO);
    else [p consume:clickEvent(kCGEventLeftMouseUp,kCGMouseButtonLeft,NO)];

    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; sample(181,-81);
    writable = NO; p.now += .0041; [p flushMotion];
    check(reports.count == 1, @"rejected soft tail remains pending");
    p.now += .0039; sample(181,-81);
    writable = YES;
    for (int i=0; i<5; i++) { [p flushMotion]; p.now += .0041; }
    check(NSEqualPoints(sumLegacyMotion(reports), NSMakePoint(362,-162)), @"backpressure never loses or duplicates an odd remainder");

    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; writable = NO; sample(181,-81);
    check(!reports.count, @"failed first submission cannot commit a reserved half");
    p.now += .0005; writable = YES; [p flushMotion];
    check(reports.count == 2 && NSEqualPoints(sumLegacyMotion(reports),NSMakePoint(181,-81)),
          @"queue reopening drains both parts of an unsubmitted move without a new artificial deadline");

    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; writable = NO; sample(181,-81);
    check(!reports.count, @"mapped-click fixture rejects the first motion write");
    __block NSUInteger backActions = 0;
    p.onMiddleClick = ^{
        backActions++;
        check(reports.count == 2 && NSEqualPoints(sumLegacyMotion(reports),NSMakePoint(181,-81)),
              @"mapped middle-click sees the full movement when navigation begins");
    };
    p.now += .0005;
    [p consume:clickEvent(kCGEventOtherMouseDown,kCGMouseButtonCenter,NO)];
    [p consume:clickEvent(kCGEventOtherMouseUp,kCGMouseButtonCenter,NO)];
    p.onMiddleClick = nil; writable = YES; [p flushMotion];
    check(backActions == 1 && reports.count == 2, @"mapped middle-click leaves no button or duplicate motion behind");

    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; sample(181,-81);
    check(reports.count == 1, @"wheel fixture has a paced motion tail");
    ScrollSample *wheel = [ScrollSample new]; wheel.scrollingDeltaY = 1;
    p.now += .001; [p consume:(id)wheel];
    check(reports.count >= 2 && NSEqualPoints(sumLegacyMotion(reports),NSMakePoint(181,-81)),
          @"wheel input releases outstanding motion before its deadline");
    p.now += .010; [p flushMotion];
    check(reports.count == 3 && ((const int8_t *)reports[2].bytes)[3] == 1,
          @"one wheel increment follows both parts of the movement");

    warmMouseCadence(p,sample,.008);
    [reports removeAllObjects]; sample(181,-81); p.now += .002; sample(185,-77);
    check(reports.count >= 3 && NSEqualPoints(sumLegacyMotion([reports subarrayWithRange:NSMakeRange(0,2)]),NSMakePoint(181,-81)),
          @"new forward motion cannot be written ahead of the preceding tail");
    p.now += .010; [p flushMotion];
    check(NSEqualPoints(sumLegacyMotion(reports),NSMakePoint(366,-158)), @"both consecutive endpoints survive an early sample");

    warmMouseCadence(p,sample,.004);
    [reports removeAllObjects]; sample(181,-81);
    check(reports.count == 2 && NSEqualPoints(sumLegacyMotion(reports), NSMakePoint(181,-81)),
          @"4 ms input at a 4 ms setting keeps both 8-bit fragments immediate");
    p.smoothMovement = NO;
    warmMouseCadence(p,sample,.008); [reports removeAllObjects]; sample(181,-81);
    check(reports.count == 2, @"disabled smoothing bypasses the reserved half");
    p.smoothMovement = YES;
    p.usesWideMouseReports = ^BOOL { return YES; };
    warmMouseCadence(p,sample,.008); [reports removeAllObjects]; sample(181,-81);
    const uint8_t wide[] = {0,181,0,175,255,0,0};
    check(reports.count == 1 && [reports[0] isEqual:[NSData dataWithBytes:wide length:sizeof(wide)]],
          @"wide report keeps the complete movement in one write");
}

int main(void) {
    @autoreleasepool {
        testOverflowPacing(YES); testOverflowPacing(NO);
        puts("PASS: stable raw and system mouse overflow pacing, exact tails, turns, clicks and busy recovery");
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
        direct.trackpadContacts = YES;
        [direct setValue:@YES forKey:@"active"];
        [reports removeAllObjects];
        direct.tryMotion = ^BOOL(NSData *d){ [reports addObject:d]; return YES; };
        direct.send = ^(NSData *d){ [reports addObject:d]; };
        [direct moveTrackpadByX:0 y:0]; // Anchor.
        [direct moveTrackpadByX:12 y:4]; direct.now += .008;
        [direct consume:touchMove(3008000000,12,4)];
        [direct moveTrackpadByX:12 y:4];
        check(reports.count==2 && ((const int8_t *)reports.lastObject.bytes)[1]==24,
              @"default 2x contact sensitivity scales each sample exactly once");
        [direct consume:move(3008500000,12,4)];
        check(direct.activeSource == PointerSourceTrackpad && reports.count == 2,
              @"the trackpad's own system copy does not flip the source during a contact");
        [direct endTrackpadContactAtTime:3.010];
        [direct consume:touchMove(3009000000,12,4)];
        check(direct.activeSource == PointerSourceSystem && reports.count == 2,
              @"late system copy of the last touch is ignored after lift");
        direct.now += .008;
        [direct consume:move(3016000000,10,0)];
        check(reports.count == 3 && ((const int8_t *)reports.lastObject.bytes)[1] == 10,
              @"first external mouse movement after lift is forwarded in full");
        CGEventRef drag = CGEventCreateMouseEvent(NULL,kCGEventLeftMouseDragged,CGPointZero,kCGMouseButtonLeft);
        CGEventSetTimestamp(drag,0);
        CGEventSetIntegerValueField(drag,kCGMouseEventDeltaX,7);
        direct.now += .008;
        [direct consume:[NSEvent eventWithCGEvent:drag]]; CFRelease(drag);
        check(reports.count == 4 && ((const int8_t *)reports.lastObject.bytes)[1] == 7,
              @"an untimestamped mouse drag also resumes after lift");
        [direct moveTrackpadByX:0 y:0];
        [direct consume:touchMove(3032000000,10,0)];
        check(reports.count == 4 && direct.activeSource == PointerSourceTrackpad,
              @"a new contact claims only its own stroke");
        [direct endTrackpadContactAtTime:3.033];
        direct.rawMouseMovement = YES;
        [direct startRawMouse];
        MouseStub *silent = [MouseStub new]; silent.leftButton = [MouseButtonStub new];
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidConnectNotification object:silent];
        direct.now += .050; [reports removeAllObjects];
        [direct consume:move(3100000000,6,0)];
        direct.now += .009; [(NSTimer *)[direct valueForKey:@"mouseProbeTimer"] fire];
        check(direct.activeSource == PointerSourceSystem && reports.count == 1 &&
              ((const int8_t *)reports[0].bytes)[1] == 6, @"silent mouse interface cannot swallow system motion");
        direct.now += .050; [reports removeAllObjects];
        [direct consume:move(3110000000,12,0)];
        check(reports.count == 1 && ![direct valueForKey:@"mouseProbeTimer"] &&
              ((const int8_t *)reports[0].bytes)[1] == 12, @"confirmed system fallback resumes immediately after idle");
        direct.now += .012;
        [direct consume:move(3122000000,12,0)];
        check(reports.count == 2 && ((const int8_t *)reports[1].bytes)[1] == 12 &&
              ![direct valueForKey:@"motionTimer"], @"mouse fallback sends the entire movement without a smoothing tail");
        // A silent interface starts producing raw events after the system already sent this move.
        silent.mouseMovedHandler((id)silent,12,0);
        check(reports.count == 2 && direct.activeSource == PointerSourceSystem, @"late raw duplicate is suppressed");
        direct.now += .004;
        [direct consume:move(3126000000,7,0)];
        silent.mouseMovedHandler((id)silent,7,0);
        check(reports.count == 3 && ((const int8_t *)reports[2].bytes)[1] == 7 &&
              direct.activeSource == PointerSourceMouse, @"next raw event takes over the held system copy exactly once");
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidDisconnectNotification object:silent];
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidConnectNotification object:silent];
        MouseStub *mouse = [MouseStub new]; mouse.leftButton = [MouseButtonStub new];
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidConnectNotification object:mouse];
        check(direct.activeSource==PointerSourceSystem && mouse.mouseMovedHandler, @"a second mouse is observed before it moves");
        direct.now += .050; [reports removeAllObjects];
        [direct consume:move(3150000000,4,0)];
        GCMouseMoved stale = mouse.mouseMovedHandler;
        stale((id)mouse,4,0);
        check(direct.activeSource == PointerSourceMouse && reports.count == 1 &&
              ((const int8_t *)reports[0].bytes)[1] == 4 && ![direct valueForKey:@"mouseProbeTimer"],
              @"the moving mouse claims input and cancels the duplicate window sample");
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidDisconnectNotification object:silent];
        check(direct.activeSource == PointerSourceMouse, @"disconnecting an idle interface preserves raw capture");
        direct.tryMotion = ^BOOL(NSData *data) {
            if (writable) [reports addObject:data];
            return writable;
        };
        check(direct.mouseReportIntervalMS == 2 && direct.fastMouseReportIntervalMS == 2,
              @"new normal and fast settings default to 2 ms");
        for (NSNumber *interval in @[@8, @4]) {
            direct.mouseReportIntervalMS = interval.integerValue;
            direct.now += .050;
            [reports removeAllObjects];
            for (int i = 0; i < 32; i++) {
                stale((id)mouse,2,1);
                if (i == 0) check(reports.count == 1, @"first move after idle is immediate");
                direct.now += .00401;
            }
            [(NSTimer *)[direct valueForKey:@"motionTimer"] fire];
            NSUInteger expected = interval.integerValue == 8 ? 17 : 32;
            check(reports.count == expected, @"regular mouse motion follows the selected cadence including the tail");
            NSInteger x = 0, y = 0;
            for (NSData *report in reports) {
                const int8_t *axis = report.bytes;
                x += axis[1]; y += axis[2];
            }
            check(x == 64 && y == -32, @"both cadences preserve signed displacement");
            printf("PASS: %ld ms raw mouse: 32 samples -> %lu reports, total (%ld, %ld)\n",
                   (long)interval.integerValue,(unsigned long)reports.count,(long)x,(long)y);
        }
        direct.mouseReportIntervalMS = 7;
        for (NSNumber *fast in @[@1, @2, @5, @9]) {
            direct.fastMouseReportIntervalMS = fast.integerValue;
            direct.now += .050; [reports removeAllObjects];
            double start = direct.now;
            stale((id)mouse,1,0);
            direct.now += .0002; stale((id)mouse,70,0);
            double due = [[direct valueForKey:@"scheduledMotionTime"] doubleValue];
            check(reports.count == 1 && fabs(due-start-fast.doubleValue/1000.0) < .000001,
                  @"fast motion respects a user-selected interval on either side of the normal interval");
            direct.now = due+.00001; [(NSTimer *)[direct valueForKey:@"motionTimer"] fire];
            check(reports.count == 2, @"the custom fast interval delivers the final move");
            start = direct.now;
            direct.now += .0002; stale((id)mouse,2,0);
            due = [[direct valueForKey:@"scheduledMotionTime"] doubleValue];
            check(fabs(due-start-.007) < .000001, @"slowing down uses the custom normal interval");
            direct.now = due+.00001; [(NSTimer *)[direct valueForKey:@"motionTimer"] fire];
            check(reports.count == 3 && ((const int8_t *)reports[2].bytes)[1] == 2,
                  @"slow tail retained");
        }
        direct.usesWideMouseReports = ^BOOL{ return YES; };
        direct.now += .050; [reports removeAllObjects];
        stale((id)mouse,300,-100);
        const uint8_t wideDiagonal[] = {0,0x2c,0x01,0x64,0,0,0};
        check(reports.count == 1 && [reports[0] isEqual:[NSData dataWithBytes:wideDiagonal length:7]],
              @"(300,100) reaches the transport in one wide XY report");
        direct.now += .050;
        stale((id)mouse,-32768,-32767);
        const uint8_t limits[] = {0,0,0x80,0xff,0x7f,0,0};
        check(reports.count == 2 && [reports[1] isEqual:[NSData dataWithBytes:limits length:7]],
              @"both signed limits fit in one report");
        direct.now += .050;
        stale((id)mouse,-40000,-20000);
        const uint8_t chunk1[] = {0,0,0x80,0,0x40,0,0}, chunk2[] = {0,0xc0,0xe3,0x20,0x0e,0,0};
        check(reports.count == 4 && [reports[2] isEqual:[NSData dataWithBytes:chunk1 length:7]] &&
              [reports[3] isEqual:[NSData dataWithBytes:chunk2 length:7]], @"wide overflow keeps direction and entire remainder");
        puts("PASS: one-report 16-bit diagonal, signed endpoints and lossless overflow");
        direct.usesWideMouseReports = ^BOOL{ return NO; };
        direct.fastMouseReportIntervalMS = 2;
        direct.mouseReportIntervalMS = 8;
        [reports removeAllObjects];
        direct.now += .010;
        stale((id)mouse,3,-1);
        for (int i = 0; i < 6; i++) stale((id)mouse,2,1);
        direct.now += .0041;
        [direct flushMotion];
        check(reports.count == 1, @"a controller wakeup cannot release a burst ahead of its deadline");
        direct.now += .0041;
        [(NSTimer *)[direct valueForKey:@"motionTimer"] fire];
        check(reports.count == 2 && ((const int8_t *)reports.lastObject.bytes)[1] == 12,
              @"the last batch is delivered even when movement stops");
        direct.now += .020;
        writable = NO;
        stale((id)mouse,3,1); stale((id)mouse,4,2);
        check(reports.count == 2, @"a busy channel retains raw mouse motion");
        writable = YES; [direct flushMotion]; [direct flushMotion];
        const int8_t *resumed = reports.lastObject.bytes;
        check(reports.count == 3 && resumed[1] == 7 && resumed[2] == -3,
              @"channel availability flushes the accumulated raw movement exactly once");
        [reports removeAllObjects];
        direct.now += .020;
        for (NSUInteger i = 0; i < 25; i++) {
            stale((id)mouse,80,0);
            check(reports.count == i+1 && ((const int8_t *)reports.lastObject.bytes)[1] == 80,
                  @"fast horizontal samples reach the writer at 4 ms without a stop tail");
            direct.now += .00401;
        }
        [reports removeAllObjects];
        direct.now += .020;
        stale((id)mouse,-300,-100);
        check(reports.count == 2, @"large diagonal can use both slots");
        const int8_t *firstPart = reports[0].bytes, *secondPart = reports[1].bytes;
        check(firstPart[1] == -127 && firstPart[2] == 42 && secondPart[1] == -127 && secondPart[2] == 43,
              @"split signed motion follows the diagonal in both reports");
        direct.now += .001;
        writable = NO; [direct flushMotion];
        check(reports.count == 2, @"failed write retains the diagonal tail");
        writable = YES; [direct flushMotion]; [direct flushMotion];
        check(reports.count == 3 && ((const int8_t *)reports[2].bytes)[1] == -46 &&
              ((const int8_t *)reports[2].bytes)[2] == 15, @"next free slot delivers the proportional tail exactly once");
        [reports removeAllObjects];
        direct.now += .020; stale((id)mouse,1,0);
        double start = direct.now;
        direct.now += .0004; stale((id)mouse,1,0);
        direct.now += .0004; stale((id)mouse,65,0);
        double deadline = [[direct valueForKey:@"scheduledMotionTime"] doubleValue];
        check(fabs(deadline-start-.002) < .000001, @"acceleration advances an already armed slow timer");
        direct.now = start+.00201; [(NSTimer *)[direct valueForKey:@"motionTimer"] fire];
        check(reports.count == 2 && ((const int8_t *)reports[1].bytes)[1] == 66,
              @"the last fast delta is sent at the advanced deadline without new input");
        puts("PASS: fast horizontal and diagonal strokes, busy recovery and timer advance");
        [reports removeAllObjects];
        stale((id)mouse,12,4);
        [direct consume:move(3250000000,12,-4)];
        mouse.leftButton.pressedChangedHandler((id)mouse.leftButton,1,YES);
        direct.now += .008; stale((id)mouse,9,-3);
        check(reports.count==3 && ((const int8_t *)reports[0].bytes)[2]==-4 &&
              ((const int8_t *)reports[2].bytes)[0]==1, @"raw drag has ordered buttons and one copy of motion");
        direct.now += .001; stale((id)mouse,5,0);
        check(reports.count == 3, @"drag movement is pending before release");
        [NSNotificationCenter.defaultCenter postNotificationName:GCMouseDidDisconnectNotification object:mouse];
        stale((id)mouse,10,10);
        const int8_t *lastDrag = reports[3].bytes;
        check(direct.activeSource==PointerSourceSystem && reports.count==5 && lastDrag[0]==1 &&
              lastDrag[1]==5 && ((const uint8_t *)reports[4].bytes)[0]==0,
              @"unplug drains the drag before releasing the button and ignores stale callbacks");
        direct.now += .008; [direct consume:move(3300000000,2,0)];
        check(reports.count==6, @"window fallback resumes after unplug");
        puts("PASS: alternate input sources, no duplicate motion, raw drag, unplug and fallback");
        TimedPointer *scroll = [TimedPointer new]; scroll.now = 5;
        [scroll setValue:@YES forKey:@"active"]; [reports removeAllObjects];
        scroll.tryMotion = ^BOOL(NSData *data) { [reports addObject:data]; return YES; };
        ScrollSample *swipe = [ScrollSample new];
        swipe.hasPreciseScrollingDeltas = YES; swipe.phase = NSEventPhaseBegan;
        swipe.scrollingDeltaX = -12; swipe.scrollingDeltaY = 12;
        [scroll consume:(id)swipe];
        swipe.phase = NSEventPhaseNone;
        for (NSNumber *phase in @[@(NSEventPhaseBegan), @(NSEventPhaseChanged), @(NSEventPhaseEnded)]) {
            swipe.momentumPhase = phase.unsignedIntegerValue; scroll.now += .010;
            [scroll consume:(id)swipe];
        }
        check(reports.count == 1 && ((const int8_t *)reports[0].bytes)[3] == 1 &&
              ((const int8_t *)reports[0].bytes)[4] == 1, @"one two-finger movement sends only physical scroll, on both axes");
        swipe.momentumPhase = NSEventPhaseNone; swipe.phase = NSEventPhaseBegan;
        swipe.scrollingDeltaY = 8; swipe.scrollingDeltaX = 0;
        [scroll consume:(id)swipe]; [scroll consume:(id)swipe];
        check(reports.count == 1, @"fractional wheel motion does not carry into another gesture");
        swipe.hasPreciseScrollingDeltas = NO; swipe.phase = NSEventPhaseNone; swipe.scrollingDeltaY = 1;
        [scroll consume:(id)swipe];
        check(reports.count == 2 && ((const int8_t *)reports[1].bytes)[3] == 1, @"physical mouse wheel ticks still pass");
        puts("PASS: silent and multiple mice, duplicate source handoff, two-finger scroll momentum and wheel ticks");
        TimedPointer *stroke = [TimedPointer new];
        stroke.trackpadContacts = YES;
        [stroke setValue:@YES forKey:@"active"];
        __block NSInteger sumX = 0, sumY = 0, count = 0;
        stroke.tryMotion = ^BOOL(NSData *report) {
            if (!writable) return NO;
            const int8_t *axis = report.bytes;
            sumX += axis[1]; sumY += axis[2]; count++;
            return YES;
        };
        // Replay a 10 mm/s horizontal stroke sampled at 125 Hz.
        double step = 10 * .008 * 72 / 25.4;
        for (int i = 1; i <= 125; i++) {
            stroke.now += .008;
            [stroke moveTrackpadByX:step y:0];
            check(sumX == lround(i * step * 2), @"slow stroke follows the nearest cumulative position");
        }
        check(count == 57 && sumX == 57 && sumY == 0, @"slow stroke produces 57 updates in one second");
        [stroke endTrackpadContactAtTime:stroke.now];
        stroke.trackpadSensitivity = 1;
        stroke.now += .008;
        writable = NO;
        [stroke moveTrackpadByX:.5 y:-.5];
        check(count == 57, @"blocked write stays queued");
        writable = YES;
        [stroke flushMotion]; [stroke flushMotion];
        check(count == 58 && sumX == 58 && sumY == -1, @"half steps sent just once after a blocked write");
        stroke.now += .008;
        [stroke moveTrackpadByX:-.5 y:.5];
        check(count == 59 && sumX == 57 && sumY == 0, @"reversing to the stroke origin has zero net movement");
        puts("PASS: slow trackpad updates, sensitivity, exact reversal, and blocked writes");
        TimedPointer *split = [TimedPointer new]; split.now = 10;
        [split setValue:@YES forKey:@"active"]; [reports removeAllObjects];
        split.tryMotion = ^BOOL(NSData *r){ [reports addObject:r]; return YES; };
        split.send = ^(NSData *r){ [reports addObject:r]; };
        split.shareMouse = NO; split.shareTrackpad = YES;
        [split consume:move(10000000000,9,0)]; [split consume:touchMove(10001000000,5,0)];
        check(reports.count == 1 && ((const int8_t *)reports[0].bytes)[1] == 5, @"trackpad only excludes mouse movement");
        split.shareMouse = YES; split.shareTrackpad = NO; split.now += .010;
        [split consume:touchMove(10010000000,7,0)]; [split consume:move(10012000000,3,0)];
        check(reports.count == 2 && ((const int8_t *)reports[1].bytes)[1] == 3, @"mouse only excludes trackpad movement");
        __block int backs = 0; split.onMiddleClick = ^{ backs++; };
        [split consume:clickEvent(kCGEventOtherMouseDown,kCGMouseButtonCenter,NO)];
        [split consume:clickEvent(kCGEventOtherMouseDown,kCGMouseButtonCenter,NO)];
        [split consume:clickEvent(kCGEventOtherMouseUp,kCGMouseButtonCenter,NO)];
        check(backs == 1 && reports.count == 2, @"one Back without a middle button report");
        split.onMiddleClick = nil;
        [split consume:clickEvent(kCGEventOtherMouseDown,kCGMouseButtonCenter,NO)];
        [split consume:clickEvent(kCGEventOtherMouseUp,kCGMouseButtonCenter,NO)];
        check(reports.count == 4 && ((const int8_t *)reports[2].bytes)[0] == 4, @"disabled preset forwards normal middle click");
        split.now += .010; [reports removeAllObjects];
        swipe.phase = NSEventPhaseChanged; swipe.hasPreciseScrollingDeltas = YES; swipe.scrollingDeltaY = 24;
        [split consume:(id)swipe]; check(!reports.count, @"trackpad scroll is excluded in mouse-only mode");
        swipe.phase = NSEventPhaseNone; swipe.hasPreciseScrollingDeltas = NO; swipe.scrollingDeltaY = 1;
        [split consume:(id)swipe]; check(reports.count == 1, @"wheel stays active in mouse-only mode");
        split.shareTrackpad = YES; split.shareMouse = NO; split.now += .010;
        [split consume:(id)swipe]; check(reports.count == 1, @"wheel is excluded in trackpad-only mode");
        swipe.phase = NSEventPhaseChanged; swipe.hasPreciseScrollingDeltas = YES; swipe.scrollingDeltaY = 24;
        [split consume:(id)swipe]; check(reports.count == 2, @"trackpad scroll stays active independently");
        split.shareMouse = YES; [reports removeAllObjects];
        [split consume:clickEvent(kCGEventLeftMouseDown,kCGMouseButtonLeft,NO)];
        [split consume:clickEvent(kCGEventLeftMouseDown,kCGMouseButtonLeft,YES)];
        [split consume:clickEvent(kCGEventLeftMouseUp,kCGMouseButtonLeft,YES)];
        check(reports.count == 1, @"trackpad release does not release a held mouse button");
        [split consume:clickEvent(kCGEventLeftMouseUp,kCGMouseButtonLeft,NO)];
        check(reports.count == 2 && ((const int8_t *)reports[1].bytes)[0] == 0, @"last source releases the shared HID button");
        puts("PASS: independent physical sources and middle-click preset");
        puts("PASS: paced pointer, immediate start, exact stop, radio backpressure and click position");
    }
}
