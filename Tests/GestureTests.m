#import "../App/Sources/GestureSurface.h"
#import <math.h>

@interface Contact : NSObject
@property NSInteger identityNumber;
@property NSPoint normalizedPosition;
@property(getter=isResting) BOOL resting;
@end
@implementation Contact
- (NSSize)deviceSize { return NSMakeSize(400,200); }
- (id)identity { return @(_identityNumber); }
@end

@interface TouchEvent : NSObject
@property NSSet *points;
@property NSTimeInterval timestamp;
@end
@implementation TouchEvent
- (NSSet *)touchesMatchingPhase:(NSTouchPhase)phase inView:(NSView *)view { return self.points; }
@end

static NSEvent *contacts(unsigned count, double dx, double dy) {
    NSMutableSet *points = [NSMutableSet set];
    for (unsigned i=0; i<count; i++) {
        Contact *c = [Contact new]; c.identityNumber = i; c.normalizedPosition = NSMakePoint(.2+.1*i+dx,.5+dy);
        [points addObject:c];
    }
    TouchEvent *event = [TouchEvent new]; event.points = points; event.timestamp = 10;
    return (NSEvent *)event;
}
static void verify(BOOL ok, NSString *name) { if (!ok) { NSLog(@"FAIL: %@",name); exit(1); } }

@interface GestureSurface (TestEvents)
- (BOOL)consumeDockEvent:(CGEventRef)event;
@end

// Field 132 uses HID phase values (1 begin, 2 change, 4 end, 8 cancel).
// These events go directly to the recognizer and never enter the system event stream.
static BOOL dock(GestureSurface *view, int type, int subtype, int axis, int phase,
                 double progress, double velocity) {
    CGEventRef event = CGEventCreate(NULL);
    CGEventSetType(event, (CGEventType)type);
    CGEventSetTimestamp(event, 10000000000ULL);
    CGEventSetIntegerValueField(event, 110, subtype);
    CGEventSetIntegerValueField(event, 123, axis);
    CGEventSetIntegerValueField(event, 132, phase);
    CGEventSetDoubleValueField(event, 124, progress);
    CGEventSetDoubleValueField(event, 130, velocity);
    BOOL consumed = [view consumeDockEvent:event];
    CFRelease(event);
    return consumed;
}
int main(void) {
    @autoreleasepool {
        GestureSurface *view = [[GestureSurface alloc] initWithFrame:NSMakeRect(0,0,300,200)];
        NSMutableArray *directions = [NSMutableArray array];
        view.onVerticalSwipe = ^(BOOL up) { [directions addObject:@(up)]; };
        for (NSNumber *up in @[@YES,@NO]) {
            NSUInteger before = directions.count;
            [view touchesBeganWithEvent:contacts(3,0,0)];
            [view touchesMovedWithEvent:contacts(3,.01,up.boolValue ? .20 : -.20)];
            verify(directions.count == before+1, @"fires before finger lift");
            [view touchesMovedWithEvent:contacts(3,0,.28)];
            [view touchesEndedWithEvent:contacts(2,0,0)];
            [view touchesEndedWithEvent:contacts(0,0,0)];
        }
        for (unsigned count=2; count<=4; count+=2) {
            [view touchesBeganWithEvent:contacts(count,0,0)];
            [view touchesMovedWithEvent:contacts(count,0,.20)];
            [view touchesEndedWithEvent:contacts(0,0,0)];
        }
        [view touchesBeganWithEvent:contacts(3,0,0)];
        [view touchesMovedWithEvent:contacts(3,.35,.13)];
        [view touchesEndedWithEvent:contacts(0,0,0)];
        [view touchesBeganWithEvent:contacts(3,0,0)];
        [view touchesMovedWithEvent:contacts(3,0,.04)];
        [view touchesCancelledWithEvent:contacts(0,0,0)];
        verify(([directions isEqual:@[@YES,@NO]]),@"three fingers up/down once, ignores other gestures and cancellation");
        GestureSurface *pad = [[GestureSurface alloc] initWithFrame:NSZeroRect];
        __block NSPoint total = NSZeroPoint;
        __block NSUInteger steps = 0;
        pad.onSingleFingerMove = ^(double x, double y) {
            total.x += x; total.y += y;
            if (x || y) steps++;
        };
        [pad touchesBeganWithEvent:contacts(1,0,0)];
        [pad touchesMovedWithEvent:contacts(1,.125,.25)];
        verify(steps==1 && fabs(total.x-50)<.001 && fabs(total.y+50)<.001, @"finger travel uses physical axes");
        [pad touchesMovedWithEvent:contacts(2,0,0)];
        [pad touchesEndedWithEvent:contacts(1,.4,.2)];
        [pad touchesCancelledWithEvent:contacts(0,0,0)];
        [pad touchesBeganWithEvent:contacts(1,-.1,-.1)];
        verify(steps==1, @"finger replacement, second finger and lift never jump");
        TouchEvent *thumb = (id)contacts(2,0,0);
        for (Contact *c in thumb.points) if (c.identityNumber==1) c.resting=YES;
        [pad touchesEndedWithEvent:contacts(0,0,0)]; [pad touchesBeganWithEvent:(id)thumb];
        for (Contact *c in thumb.points) if (c.identityNumber==0) c.normalizedPosition=NSMakePoint(.3,.55);
        [pad touchesMovedWithEvent:(id)thumb];
        verify(steps==2 && fabs(total.x-90)<.001 && fabs(total.y+60)<.001, @"resting thumb does not stop movement");
        [pad touchesBeganWithEvent:contacts(3,0,0)];
        [pad touchesMovedWithEvent:contacts(3,0,.2)];
        verify(steps==2, @"swipes never emit single-finger movement");
        puts("PASS: direct trackpad displacement, lift, thumb rejection and multi-finger transitions");
        puts("PASS: three-finger up/down, single fire, two/four-finger exclusion, horizontal and cancelled gestures");
        [directions removeAllObjects];
        verify(!dock(view,30,23,1,1,0,0), @"horizontal swipe passes");
        verify(!dock(view,30,23,3,1,0,0), @"pinch passes");
        verify(!dock(view,30,11,2,1,0,0), @"unrelated event passes");
        verify(!dock(view,30,23,2,2,.3,0), @"leave pre-session gesture alone");
        // AppKit fires first, then cancels its touches as the system classifies the swipe.
        [view touchesBeganWithEvent:contacts(3,0,0)];
        [view touchesMovedWithEvent:contacts(3,0,.2)];
        [view touchesCancelledWithEvent:contacts(0,0,0)];
        verify(dock(view,30,23,2,1,0,0), @"suppress Dock begin");
        verify(dock(view,29,0,0,0,0,0), @"suppress paired marker");
        verify(!dock(view,29,11,0,0,0,0), @"preserve non-marker gesture");
        verify(dock(view,30,23,2,2,.3,0), @"suppress Dock change");
        verify(dock(view,30,23,2,4,.4,0), @"suppress Dock end");
        verify(!dock(view,29,0,0,0,0,0), @"unpaired marker passes");
        // Dock takes over first; raw or repeated updates must not fire a second action.
        dock(view,30,23,2,1,0,0);
        [view touchesBeganWithEvent:contacts(3,0,0)];
        [view touchesMovedWithEvent:contacts(3,0,-.21)];
        dock(view,30,23,2,2,-.12,0);
        dock(view,30,23,2,2,-.22,0);
        dock(view,30,23,2,4,-.25,0);
        dock(view,30,23,2,1,0,0);
        dock(view,30,23,2,4,0,5);
        dock(view,30,23,2,1,0,0);
        dock(view,30,23,2,8,0,0);
        verify(([directions isEqual:@[@YES,@NO,@YES]]), @"handoff, both directions, flick and cancellation");
        dock(view,30,23,2,1,0,0);
        [view stopInterception];
        verify(!dock(view,30,23,2,4,-.2,0), @"release unfinished swipe");
        [directions removeAllObjects];
        verify(dock(view,29,23,2,1,0,0), @"classified vertical begin in companion stream");
        verify(dock(view,30,23,2,2,.2,0), @"vertical change fires once");
        verify(dock(view,29,23,2,1,0,0), @"duplicate begin stays captured");
        verify(dock(view,30,23,0,2,.25,0), @"continuation can omit axis");
        verify(dock(view,30,23,0,4,0,0), @"axis-free end releases capture");
        verify(!view.trackingThree && !dock(view,29,0,0,0,0,0), @"no marker interception after release");
        verify(dock(view,30,23,2,1,0,0) && dock(view,30,23,0,4,0,-3),
               @"axis-free downward flick on end");
        verify(([directions isEqual:@[@YES,@NO]]), @"one navigation action per vertical swipe");
        verify(![view startInterception], @"idle surface never installs a tap");
        puts("PASS: session swipe filtering, single delivery across AppKit/Dock, up/down and release");
    }
}
