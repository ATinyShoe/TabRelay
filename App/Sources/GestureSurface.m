#import "GestureSurface.h"
#import <ApplicationServices/ApplicationServices.h>

// Quartz exposes the tap API; these fields of a native Dock swipe are undocumented.
static const CGEventType companionEvent = 29, dockEvent = 30;
static const CGEventField hidType = 110, swipeAxis = 123, swipeProgress = 124,
    verticalVelocity = 130, swipePhase = 132;
enum { dockBegan = 1, dockChanged = 2, dockEnded = 4, dockCancelled = 8 };
static const int dockSwipe = 23, verticalAxis = 2;

@interface GestureSurface ()
- (BOOL)consumeDockEvent:(CGEventRef)event;
- (void)interceptionDisabled:(CGEventType)reason;
@end

static CGEventRef interceptGesture(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    GestureSurface *surface = (__bridge GestureSurface *)context;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        [surface interceptionDisabled:type];
        return event;
    }
    if (!event || !surface.sharingIsActive || !surface.sharingIsActive()) return event;
    return [surface consumeDockEvent:event] ? NULL : event;
}

@implementation GestureSurface {
    NSPoint _origin, _lastFinger;
    id _fingerID;
    BOOL _blocked, _trackingThree;
    NSSet *_identities;
    CFMachPortRef _tap;
    CFRunLoopSourceRef _source;
    BOOL _dockTracking, _dockFired, _touchFired;
    NSTimeInterval _dockEnded, _touchBegan, _touchCancelledAfterFiring;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _touchCancelledAfterFiring = _dockEnded = -1;
        self.allowedTouchTypes = NSTouchTypeMaskIndirect;
        self.wantsRestingTouches = YES;
    }
    return self;
}
- (void)resetTouches { _trackingThree = NO; _blocked = NO; _touchFired = NO; _identities = nil; }
- (BOOL)trackingThree { return _trackingThree || _dockTracking; }
- (BOOL)startInterception {
    [self stopInterception];
    if (!self.sharingIsActive || !self.sharingIsActive()) return NO;
    // WindowServer decides whether this process can install an active gesture tap.
    // Accessibility trust describes a different API. The tap is always session scoped.
    _tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
        CGEventMaskBit(companionEvent) | CGEventMaskBit(dockEvent), interceptGesture, (__bridge void *)self);
    if (!_tap) return NO;
    _source = CFMachPortCreateRunLoopSource(NULL, _tap, 0);
    if (!_source) { [self stopInterception]; return NO; }
    CFRunLoopAddSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
    CGEventTapEnable(_tap, true);
    if (!CGEventTapIsEnabled(_tap)) { [self stopInterception]; return NO; }
    return YES;
}
- (void)stopInterception {
    if (_tap) { CGEventTapEnable(_tap, false); CFMachPortInvalidate(_tap); }
    if (_source) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
        CFRelease(_source); _source = NULL;
    }
    if (_tap) { CFRelease(_tap); _tap = NULL; }
    _fingerID = nil;
    _dockTracking = NO; _dockFired = NO;
    _touchCancelledAfterFiring = _dockEnded = -1;
    [self resetTouches];
}
- (void)dealloc { [self stopInterception]; }
- (void)interceptionDisabled:(CGEventType)reason {
    if (reason == kCGEventTapDisabledByTimeout && _tap && self.sharingIsActive && self.sharingIsActive()) {
        [self resetTouches];
        _dockTracking = _dockFired = NO;
        _touchCancelledAfterFiring = _dockEnded = -1;
        CGEventTapEnable(_tap, true);
        if (CGEventTapIsEnabled(_tap)) return;
    }
    [self stopInterception];
    self.hidden = self.onSingleFingerMove == nil;
    if (self.onInterceptionLost) self.onInterceptionLost();
}
- (BOOL)consumeDockEvent:(CGEventRef)event {
    CGEventType type = CGEventGetType(event);
    int64_t subtype = CGEventGetIntegerValueField(event, hidType);
    if (type == companionEvent && subtype == 0) return _dockTracking;
    if ((type != dockEvent && type != companionEvent) || subtype != dockSwipe) return NO;
    int64_t axis = CGEventGetIntegerValueField(event, swipeAxis);
    int64_t phase = CGEventGetIntegerValueField(event, swipePhase);
    // Once a vertical swipe begins, packets without an axis still belong to it.
    if (axis != verticalAxis && !(_dockTracking && axis == 0 && phase != dockBegan)) return NO;
    NSTimeInterval time = CGEventGetTimestamp(event) / 1.0e9;
    if (phase == dockBegan) {
        if (_dockTracking) return YES;
        // AppKit can report the same fingers first, then cancel them when the Dock takes over.
        BOOL handoff = _touchCancelledAfterFiring >= 0 && fabs(time - _touchCancelledAfterFiring) < 0.08;
        _dockFired = _touchFired || handoff;
        _touchCancelledAfterFiring = -1;
        _dockTracking = YES;
    }
    if (!_dockTracking) return NO; // Leave a swipe that began before switching alone.
    if (!_dockFired && (phase == dockChanged || phase == dockEnded)) {
        double amount = CGEventGetDoubleValueField(event, swipeProgress);
        if (phase == dockEnded && amount == 0)
            amount = CGEventGetDoubleValueField(event, verticalVelocity);
        if (isfinite(amount) && amount != 0) {
            _dockFired = YES;
            if (self.onVerticalSwipe) self.onVerticalSwipe(amount > 0);
        }
    }
    if (phase == dockEnded || phase == dockCancelled) {
        _dockTracking = NO;
        _dockEnded = time;
        [self resetTouches];
    }
    return YES;
}
- (void)sampleFinger:(NSSet<NSTouch *> *)contacts {
    NSTouch *finger = nil;
    for (NSTouch *touch in contacts) {
        if (touch.resting) continue;
        if (finger) { _fingerID = nil; return; }
        finger = touch;
    }
    if (!finger || _dockTracking || _trackingThree || _blocked) { _fingerID = nil; return; }
    NSPoint position = finger.normalizedPosition;
    if ([_fingerID isEqual:finger.identity]) {
        NSSize size = finger.deviceSize;
        self.onSingleFingerMove((position.x - _lastFinger.x) * size.width,
                                (_lastFinger.y - position.y) * size.height);
    } else {
        self.onSingleFingerMove(0, 0); // Claim this stroke without jumping from its starting position.
    }
    _lastFinger = position;
    _fingerID = finger.identity;
}
- (void)sample:(NSEvent *)event {
    NSSet<NSTouch *> *contacts = [event touchesMatchingPhase:NSTouchPhaseTouching inView:self];
    if (self.onSingleFingerMove) [self sampleFinger:contacts];
    if (!contacts.count) { [self resetTouches]; return; }
    if (contacts.count > 3) { _blocked = YES; return; }
    if (_blocked || contacts.count != 3) return;
    NSPoint center = NSZeroPoint;
    NSMutableSet *ids = [NSMutableSet set];
    for (NSTouch *touch in contacts) {
        [ids addObject:touch.identity];
        center.x += touch.normalizedPosition.x / 3.0; center.y += touch.normalizedPosition.y / 3.0;
    }
    if (!_trackingThree) {
        _trackingThree = YES; _touchBegan = event.timestamp; _origin = center; _identities = ids;
        _touchCancelledAfterFiring = -1;
        return;
    }
    if (![_identities isEqual:ids]) { _blocked = YES; return; }
    CGFloat dx = center.x - _origin.x, dy = center.y - _origin.y;
    if (fabs(dy) >= 0.09 && fabs(dy) > fabs(dx) * 1.4) {
        _blocked = YES; // One action until all fingers are lifted.
        if (!_dockTracking && _touchBegan > _dockEnded && self.onVerticalSwipe) {
            _touchFired = YES;
            self.onVerticalSwipe(dy > 0);
        }
    }
}
- (void)touchesBeganWithEvent:(NSEvent *)event { [self sample:event]; }
- (void)touchesMovedWithEvent:(NSEvent *)event { [self sample:event]; }
- (void)touchesEndedWithEvent:(NSEvent *)event {
    if (_trackingThree) _blocked = YES;
    [self sample:event];
}
- (void)touchesCancelledWithEvent:(NSEvent *)event {
    _fingerID = nil;
    if (_touchFired) _touchCancelledAfterFiring = event.timestamp;
    [self resetTouches];
    _blocked = [event touchesMatchingPhase:NSTouchPhaseTouching inView:self].count != 0;
}
@end
