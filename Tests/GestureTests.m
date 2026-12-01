#import "input/GestureSurface.h"
#import <math.h>

@interface Contact : NSObject
@property NSInteger identityNumber;
@property(nonatomic,strong) id device;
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
- (NSSet *)touchesMatchingPhase:(NSTouchPhase)phase inView:(NSView *)view { return phase == NSTouchPhaseTouching ? self.points : [NSSet set]; }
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

static NSEvent *timedContacts(unsigned count, double x, NSTimeInterval time, NSString *device) {
    TouchEvent *event = (id)contacts(count,x,0);
    event.timestamp = time;
    for (Contact *c in event.points) c.device = device;
    return (NSEvent *)event;
}
static void twoFingerTap(GestureSurface *view, NSTimeInterval time, double x, NSString *device) {
    [view touchesBeganWithEvent:timedContacts(2,x,time,device)];
    [view touchesEndedWithEvent:timedContacts(0,x,time+0.03,device)];
}

@interface SecondaryClick : NSObject
@property NSEventType type;
@property NSEventSubtype subtype;
@property NSTimeInterval timestamp;
@end
@implementation SecondaryClick
@end

int main(void) {
    @autoreleasepool {
        GestureSurface *view = [[GestureSurface alloc] initWithFrame:NSMakeRect(0,0,300,200)];
        NSMutableArray *directions = [NSMutableArray array];
        view.onVerticalSwipe = ^(BOOL up) { [directions addObject:@(up)]; };
        for (NSNumber *up in @[@YES,@NO]) {
            NSUInteger before = directions.count;
            [view touchesBeganWithEvent:contacts(3,0,0)];
            [view touchesMovedWithEvent:contacts(3,.01,up.boolValue ? .20 : -.20)];
            verify(directions.count == before, @"wait for successful completion before navigation");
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
        __block NSUInteger ends = 0;
        pad.onSingleFingerEnd = ^(NSTimeInterval timestamp) { ends++; };
        pad.onSingleFingerMove = ^(double x, double y) {
            total.x += x; total.y += y;
            if (x || y) steps++;
        };
        [pad touchesBeganWithEvent:contacts(1,0,0)];
        [pad touchesMovedWithEvent:contacts(1,.125,.25)];
        verify(steps==1 && fabs(total.x-50)<.001 && fabs(total.y+50)<.001, @"finger travel uses physical axes");
        [pad touchesMovedWithEvent:contacts(2,0,0)];
        verify(ends == 1, @"second active finger ends direct pointer input");
        [pad touchesEndedWithEvent:contacts(1,.4,.2)];
        [pad touchesCancelledWithEvent:contacts(0,0,0)];
        verify(ends == 1, @"remaining finger cannot start a second stroke during the tap");
        [pad touchesBeganWithEvent:contacts(1,-.1,-.1)];
        verify(steps==1, @"finger replacement, second finger and lift never jump");
        TouchEvent *thumb = (id)contacts(2,0,0);
        for (Contact *c in thumb.points) if (c.identityNumber==1) c.resting=YES;
        [pad touchesEndedWithEvent:contacts(0,0,0)]; [pad touchesBeganWithEvent:(id)thumb];
        verify(ends == 2, @"lifting a single finger releases pointer input");
        for (Contact *c in thumb.points) if (c.identityNumber==0) c.normalizedPosition=NSMakePoint(.3,.55);
        [pad touchesMovedWithEvent:(id)thumb];
        verify(steps==2 && fabs(total.x-90)<.001 && fabs(total.y+60)<.001, @"resting thumb does not stop movement");
        thumb.points = [thumb.points filteredSetUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(Contact *c, NSDictionary *bindings) {
            return c.resting;
        }]];
        [pad touchesEndedWithEvent:(id)thumb];
        verify(ends == 3, @"a resting thumb alone does not claim pointer input");
        [pad touchesBeganWithEvent:contacts(3,0,0)];
        [pad touchesMovedWithEvent:contacts(3,0,.2)];
        verify(steps==2, @"swipes never emit single-finger movement");
        puts("PASS: direct trackpad displacement, lift, thumb rejection and multi-finger transitions");
        puts("PASS: three-finger up/down, single fire, two/four-finger exclusion, horizontal and cancelled gestures");
        [directions removeAllObjects];
        [view touchesBeganWithEvent:contacts(3,0,0)];
        [view touchesMovedWithEvent:contacts(3,0,.2)];
        [view touchesCancelledWithEvent:contacts(1,0,0)];
        [view touchesEndedWithEvent:contacts(0,0,0)];
        verify(!directions.count, @"system cancellation discards even a threshold-crossing swipe");
        __block NSUInteger backs = 0;
        view.onTwoFingerTap = ^{ backs++; };
        [view touchesBeganWithEvent:contacts(2,0,0)];
        SecondaryClick *click = [SecondaryClick new];
        click.timestamp = 10; click.type = NSEventTypeRightMouseDown; click.subtype = NSEventSubtypeTouch;
        verify([view consumeSecondaryClick:(id)click], @"suppress tap-generated secondary down before lift");
        [view touchesEndedWithEvent:contacts(1,0,0)];
        [view touchesEndedWithEvent:contacts(0,0,0)];
        click.type = NSEventTypeRightMouseUp;
        verify([view consumeSecondaryClick:(id)click] && backs == 1, @"balanced secondary release and one Back");
        [view touchesBeganWithEvent:contacts(1,0,0)];
        [view touchesBeganWithEvent:contacts(2,0,0)];
        [view touchesEndedWithEvent:contacts(0,0,0)];
        click.type = NSEventTypeRightMouseDown;
        verify([view consumeSecondaryClick:(id)click] && backs == 2, @"system click after lift is also deduplicated");
        click.subtype = NSEventSubtypeMouseEvent;
        verify(![view consumeSecondaryClick:(id)click], @"external mouse right clicks are independent");
        [view touchesBeganWithEvent:contacts(2,0,0)];
        [view touchesMovedWithEvent:contacts(2,.1,0)];
        [view touchesEndedWithEvent:contacts(0,0,0)];
        [view touchesBeganWithEvent:contacts(2,0,0)]; [view noteScroll];
        [view touchesEndedWithEvent:contacts(0,0,0)];
        [view touchesBeganWithEvent:contacts(2,0,0)];
        TouchEvent *late = (id)contacts(0,0,0); late.timestamp += .5;
        [view touchesEndedWithEvent:(id)late];
        [view touchesBeganWithEvent:contacts(2,0,0)];
        [view touchesMovedWithEvent:contacts(3,0,0)];
        [view touchesEndedWithEvent:contacts(0,0,0)];
        [view touchesBeganWithEvent:contacts(2,0,0)];
        [view touchesCancelledWithEvent:contacts(0,0,0)];
        verify(backs == 2, @"scroll, movement, hold, third finger and cancellation never trigger Back");
        [view reset]; view.requiresDoubleTap = YES; backs = 0;
        NSTimeInterval step = MIN(0.12,NSEvent.doubleClickInterval*0.8);
        twoFingerTap(view,20,0,@"pad A");
        verify(backs == 0,@"first tap waits for the second");
        click.subtype = NSEventSubtypeTouch; click.timestamp = 20.04;
        verify([view consumeSecondaryClick:(id)click], @"first half does not open a context menu");
        click.type = NSEventTypeRightMouseUp; [view consumeSecondaryClick:(id)click];
        twoFingerTap(view,20+step,.008,@"pad A");
        verify(backs == 1,@"two taps within time and distance return once");
        twoFingerTap(view,20+2*step,0,@"pad A");
        verify(backs == 1,@"third tap starts a new pair");
        [view reset];
        twoFingerTap(view,30,0,@"pad A"); twoFingerTap(view,31+NSEvent.doubleClickInterval,0,@"pad A");
        [view reset];
        twoFingerTap(view,40,0,@"pad A"); twoFingerTap(view,40+step,.2,@"pad A");
        [view reset];
        twoFingerTap(view,50,0,@"pad A"); twoFingerTap(view,50+step,0,@"pad B");
        [view reset];
        twoFingerTap(view,60,0,@"pad A"); [view noteScroll]; twoFingerTap(view,60+step,0,@"pad A");
        [view reset];
        twoFingerTap(view,70,0,@"pad A"); [view touchesCancelledWithEvent:contacts(0,0,0)];
        twoFingerTap(view,70+step,0,@"pad A");
        [view reset];
        twoFingerTap(view,80,0,@"pad A"); [view reset]; twoFingerTap(view,80+step,0,@"pad A");
        verify(backs == 1,@"slow, distant, cross-device, scrolled, cancelled and cross-session taps do not pair");
        [view reset];
        [view touchesBeganWithEvent:timedContacts(2,0,90,@"pad A")];
        for (int i=0; i<2; i++) {
            click.timestamp = 90.02+i*step; click.type = NSEventTypeRightMouseDown;
            verify([view consumeSecondaryClick:(id)click],@"consume two-finger press");
            click.type = NSEventTypeRightMouseUp;
            verify([view consumeSecondaryClick:(id)click],@"consume matching release");
        }
        [view touchesEndedWithEvent:timedContacts(0,0,90.04+step,@"pad A")];
        twoFingerTap(view,90.04+2*step,0,@"pad A");
        verify(backs == 2,@"two physical presses with fingers resting send one Back and lift never repeats it");
        puts("PASS: two-finger double-tap and physical double-click, position, timing, scroll and session boundaries");
        view.onTwoFingerTap = nil;
        [view touchesBeganWithEvent:contacts(2,0,0)]; [view touchesEndedWithEvent:contacts(0,0,0)];
        verify(backs == 2, @"disabled tap leaves ordinary clicks intact");
        puts("PASS: native two-finger taps, secondary-click deduplication, scroll, holds and system cancellation");
    }
}
