#import "GestureSurface.h"

static const NSTimeInterval tapDuration = 0.25;
static const CGFloat tapTravel = 7; // Trackpad points, about 2.5 mm.

@implementation GestureSurface {
    NSMutableDictionary<id<NSCopying>, NSValue *> *_starts;
    NSTimeInterval _began, _lastTap, _pendingTapStart, _firstPress;
    NSPoint _tapCenter, _pendingTapCenter;
    id _touchDevice, _pendingTapDevice;
    BOOL _sawTwo, _tapMoved, _blocked, _secondaryDown, _usedDoublePress;
    NSInteger _swipeDirection;
    NSUInteger _activeContacts;
    NSPoint _lastFinger, _threeOrigin;
    id _fingerID;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.allowedTouchTypes = NSTouchTypeMaskIndirect;
        self.wantsRestingTouches = YES;
        _starts = [NSMutableDictionary dictionary];
        _lastTap = _pendingTapStart = _firstPress = -1;
    }
    return self;
}
- (void)endFinger:(NSTimeInterval)time {
    if (!_fingerID) return;
    _fingerID = nil;
    if (self.onSingleFingerEnd) self.onSingleFingerEnd(time);
}
- (void)clearStroke {
    [_starts removeAllObjects];
    _sawTwo = _tapMoved = _trackingThree = _blocked = NO;
    _swipeDirection = 0;
    _touchDevice = nil; _activeContacts = 0;
    _firstPress = -1; _usedDoublePress = NO;
}
- (void)discardPendingTap {
    _pendingTapStart = -1;
    _pendingTapDevice = nil;
}
- (void)completeTapAt:(NSTimeInterval)time {
    _lastTap = time; // Deduplicate the secondary click, including the first half of a double tap.
    if (self.requiresDoubleTap) {
        NSTimeInterval gap = _began - _pendingTapStart;
        BOOL samePad = _pendingTapDevice == _touchDevice || [_pendingTapDevice isEqual:_touchDevice];
        BOOL pair = _pendingTapStart >= 0 && gap >= 0 && gap <= NSEvent.doubleClickInterval && samePad &&
            hypot(_tapCenter.x-_pendingTapCenter.x, _tapCenter.y-_pendingTapCenter.y) <= 2*tapTravel;
        if (!pair) {
            _pendingTapStart = _began;
            _pendingTapCenter = _tapCenter;
            _pendingTapDevice = _touchDevice;
            return;
        }
    }
    [self discardPendingTap];
    self.onTwoFingerTap();
}
- (void)reset {
    [self endFinger:NSProcessInfo.processInfo.systemUptime];
    [self clearStroke];
    [self discardPendingTap];
    _lastTap = -1; _secondaryDown = NO;
}
- (void)noteScroll {
    if (_starts.count) _tapMoved = YES;
    [self discardPendingTap];
}
- (BOOL)consumeSecondaryClick:(NSEvent *)event {
    if (!self.onTwoFingerTap || (event.type != NSEventTypeRightMouseDown && event.type != NSEventTypeRightMouseUp) ||
        event.subtype != NSEventSubtypeTouch) return NO;
    if (event.type == NSEventTypeRightMouseUp) {
        BOOL handled = _secondaryDown; _secondaryDown = NO; return handled;
    }
    NSTimeInterval time = event.timestamp;
    if (_secondaryDown) return YES;
    BOOL twoDown = _sawTwo && !_blocked && !_tapMoved && _starts.count == 2;
    if (self.requiresDoubleTap && twoDown && _activeContacts == 2) {
        // Two mechanical presses can occur during one uninterrupted two-finger contact.
        _secondaryDown = YES;
        if (_firstPress >= 0 && time >= _firstPress && time - _firstPress <= NSEvent.doubleClickInterval) {
            _usedDoublePress = YES; _firstPress = -1;
            [self discardPendingTap];
            self.onTwoFingerTap();
        } else _firstPress = time;
        return YES;
    }
    _secondaryDown = (twoDown && time - _began <= tapDuration) ||
        (_lastTap >= 0 && time >= _lastTap && time - _lastTap < 0.08);
    return _secondaryDown;
}
- (void)measureTravel:(NSTouch *)touch from:(NSPoint)origin {
    NSPoint pos = touch.normalizedPosition; NSSize size = touch.deviceSize;
    if (hypot((pos.x-origin.x)*size.width,(pos.y-origin.y)*size.height) > tapTravel) _tapMoved = YES;
}
- (void)sample:(NSEvent *)event ended:(BOOL)endedNormally {
    NSTimeInterval time = event.timestamp;
    NSSet *contacts = [event touchesMatchingPhase:NSTouchPhaseTouching inView:self];
    NSUInteger count = 0;
    NSTouch *finger = nil;
    NSPoint center = NSZeroPoint;
    for (NSTouch *touch in contacts) {
        if (touch.resting) continue;
        count++; finger = touch;
        NSPoint pos = touch.normalizedPosition;
        if (!_starts.count) {
            _began = time; _lastTap = -1;
            _touchDevice = touch.device;
        } else if (_touchDevice != touch.device && ![_touchDevice isEqual:touch.device]) {
            _blocked = YES;
        }
        NSValue *start = _starts[touch.identity];
        if (!start) _starts[touch.identity] = [NSValue valueWithPoint:pos];
        else [self measureTravel:touch from:start.pointValue];
        center.x += pos.x; center.y += pos.y;
    }
    for (NSTouch *ended in [event touchesMatchingPhase:NSTouchPhaseEnded inView:self]) {
        NSValue *start = _starts[ended.identity];
        if (start) [self measureTravel:ended from:start.pointValue];
    }
    _activeContacts = count;
    if (count == 0) {
        BOOL tap = endedNormally && !_usedDoublePress && _sawTwo && _starts.count == 2 && !_blocked && !_tapMoved && time-_began <= tapDuration;
        NSInteger direction = endedNormally && !_blocked ? _swipeDirection : 0;
        [self endFinger:time];
        if (_usedDoublePress) _lastTap = time;
        if (tap && self.onTwoFingerTap) [self completeTapAt:time];
        else if (_starts.count) [self discardPendingTap];
        [self clearStroke];
        if (direction && self.onVerticalSwipe) self.onVerticalSwipe(direction > 0);
        return;
    }
    if (_starts.count > 3 || count > 3) _blocked = YES;
    if (count == 2 && !_sawTwo) {
        _sawTwo = YES;
        NSSize size = finger.deviceSize;
        _tapCenter = NSMakePoint(center.x*size.width/2, center.y*size.height/2);
    }
    if (count == 1 && !_sawTwo && !_blocked && !_trackingThree && self.onSingleFingerMove) {
        NSPoint pos = finger.normalizedPosition;
        if ([_fingerID isEqual:finger.identity]) {
            NSSize size = finger.deviceSize;
            self.onSingleFingerMove((pos.x-_lastFinger.x)*size.width,(_lastFinger.y-pos.y)*size.height);
        } else self.onSingleFingerMove(0,0);
        _fingerID = finger.identity; _lastFinger = pos;
    } else [self endFinger:time];
    if (count != 3 || _blocked || !self.onVerticalSwipe) return;
    center.x /= 3; center.y /= 3;
    if (!_trackingThree) { _trackingThree = YES; _threeOrigin = center; }
    CGFloat dx = center.x - _threeOrigin.x, dy = center.y - _threeOrigin.y;
    if (!_swipeDirection && fabs(dy) >= 0.09 && fabs(dy) > fabs(dx)*1.4) _swipeDirection = dy > 0 ? 1 : -1;
}
- (void)touchesBeganWithEvent:(NSEvent *)event { [self sample:event ended:NO]; }
- (void)touchesMovedWithEvent:(NSEvent *)event { [self sample:event ended:NO]; }
- (void)touchesEndedWithEvent:(NSEvent *)event { [self sample:event ended:YES]; }
- (void)touchesCancelledWithEvent:(NSEvent *)event {
    [self endFinger:event.timestamp]; [self clearStroke]; [self discardPendingTap];
    _blocked = [event touchesMatchingPhase:NSTouchPhaseTouching inView:self].count > 0;
}
@end
