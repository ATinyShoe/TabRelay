#import "PointerCapture.h"
#import "Keyboard.h"
#import <unistd.h>
#import <GameController/GameController.h>

// Send the first sample immediately. Merge very closely spaced samples, including
// delivery bursts after AppKit was busy, before they reach the controller queue.
static const NSTimeInterval motionInterval = 0.004;
static const NSTimeInterval smoothInterval = 0.006;

@interface PointerCapture ()
- (void)acceptMove:(NSEvent *)event early:(BOOL)early;
@end

static CGEventRef earlyPointerMove(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    // Buttons, drags and gestures stay ordered in the window event stream.
    if (type == kCGEventMouseMoved && event) {
        PointerCapture *capture = (__bridge PointerCapture *)context;
        [capture acceptMove:[NSEvent eventWithCGEvent:event] early:YES];
    }
    return event;
}

@implementation PointerCapture {
    CGPoint _previous;
    double _dx, _dy, _wheel, _pan;
    uint8_t _buttons;
    BOOL _previousCoalescing;
    CFMachPortRef _moveTap;
    CFRunLoopSourceRef _moveSource;
    uint64_t _lastMoveStamp;
    BOOL _lastMoveEarly;
    __weak NSWindow *_window;
    NSTimeInterval _nextMotionTime;
    NSTimer *_motionTimer;
    BOOL _flushingMotion;
    NSTimeInterval _lastSampleTime;
    BOOL _spreadSample;
    GCMouse *_rawMouse;
    id _mouseConnected, _mouseDisconnected;
    NSUInteger _mouseGeneration;
}
- (BOOL)startInWindow:(NSWindow *)window {
    if (_active) return YES;
    if (!window.isKeyWindow || !NSApp.isActive) return NO;
    CGEventRef snapshot = CGEventCreate(NULL);
    if (!snapshot) return NO;
    _previous = CGEventGetLocation(snapshot); CFRelease(snapshot);
    // Keep the event location inside our foreground window while receiving relative deltas.
    NSPoint center = NSMakePoint(NSMidX(window.frame),NSMidY(window.frame));
    CGPoint anchor = CGPointMake(center.x, NSMaxY(NSScreen.screens.firstObject.frame) - center.y);
    if (CGWarpMouseCursorPosition(anchor) != kCGErrorSuccess) return NO;
    if (CGAssociateMouseAndMouseCursorPosition(false) != kCGErrorSuccess) {
        CGWarpMouseCursorPosition(_previous); return NO;
    }
    _previousCoalescing = NSEvent.isMouseCoalescingEnabled;
    NSEvent.mouseCoalescingEnabled = NO;
    [NSCursor hide]; _active = YES;
    _window = window;
    _lastMoveStamp = 0; _nextMotionTime = 0; _lastSampleTime = 0; _spreadSample = NO;
    _activeSource = PointerSourceSystem;
    if (self.preferredSource == PointerSourceMouse) [self startRawMouse];
    // Listen only to moves routed to this process and only during foreground sharing.
    _moveTap = CGEventTapCreateForPid(getpid(), kCGHeadInsertEventTap, kCGEventTapOptionListenOnly,
        CGEventMaskBit(kCGEventMouseMoved), earlyPointerMove, (__bridge void *)self);
    if (_moveTap) {
        _moveSource = CFMachPortCreateRunLoopSource(NULL,_moveTap,-1);
        if (_moveSource) CFRunLoopAddSource(CFRunLoopGetMain(),_moveSource,kCFRunLoopCommonModes);
    }
    return YES;
}
// The raw and window paths share one ordered report writer. Choose one source of
// movement per session so a physical sample cannot also arrive as an AppKit move.
- (BOOL)hasPointerFocus {
    return _active && _window.keyWindow && NSApp.active;
}
- (void)moveDirectByX:(double)x y:(double)y {
    if (!self.hasPointerFocus || !(x || y) || !isfinite(x) || !isfinite(y)) return;
    _spreadSample = NO;
    _dx += x; _dy += y;
    [self flushMotion];
}
- (void)moveTrackpadByX:(double)x y:(double)y {
    if (self.preferredSource != PointerSourceTrackpad || !self.hasPointerFocus) return;
    if (_activeSource != PointerSourceTrackpad) {
        _activeSource = PointerSourceTrackpad;
        _spreadSample = NO; _nextMotionTime = 0;
        if (self.sourceChanged) self.sourceChanged();
    }
    [self moveDirectByX:x y:y];
}
- (void)setButton:(NSUInteger)button down:(BOOL)down {
    uint8_t mask = 1 << button;
    if (((_buttons & mask) != 0) == down) return;
    [_motionTimer invalidate]; _motionTimer = nil; _nextMotionTime = 0;
    _spreadSample = NO; _lastSampleTime = 0;
    while ([self flushPending:YES spread:NO]) {}
    if (!_active) return;
    if (down) _buttons |= mask; else _buttons &= ~mask;
    self.send(PointerReport(_buttons,0,0,0,0));
}
- (void)attachMouse:(GCMouse *)mouse {
    GCMouseInput *input = mouse.mouseInput;
    if (!input || _rawMouse || !_active || _buttons) return;
    _rawMouse = mouse; _activeSource = PointerSourceMouse;
    _spreadSample = NO; _nextMotionTime = 0;
    NSUInteger generation = ++_mouseGeneration;
    // Match the window button/scroll ordering and the IOBluetooth writer's thread.
    mouse.handlerQueue = dispatch_get_main_queue();
    __weak PointerCapture *weakSelf = self;
    input.mouseMovedHandler = ^(GCMouseInput *sender, float x, float y) {
        PointerCapture *capture = weakSelf;
        if (capture && generation == capture->_mouseGeneration) [capture moveDirectByX:x y:-y];
    };
    NSArray *buttons = @[input.leftButton, input.rightButton ?: NSNull.null, input.middleButton ?: NSNull.null];
    [buttons enumerateObjectsUsingBlock:^(id item, NSUInteger i, BOOL *stop) {
        if (item == NSNull.null) return;
        GCControllerButtonInput *button = item;
        button.pressedChangedHandler = ^(GCControllerButtonInput *sender, float value, BOOL pressed) {
            PointerCapture *capture = weakSelf;
            if (capture && generation == capture->_mouseGeneration && capture.hasPointerFocus)
                [capture setButton:i down:pressed];
        };
    }];
    if (self.sourceChanged) self.sourceChanged();
}
- (void)detachMouse {
    ++_mouseGeneration;
    GCMouseInput *input = _rawMouse.mouseInput;
    input.mouseMovedHandler = nil;
    input.leftButton.pressedChangedHandler = nil;
    input.rightButton.pressedChangedHandler = nil;
    input.middleButton.pressedChangedHandler = nil;
    _rawMouse = nil;
    _activeSource = PointerSourceSystem;
}
- (GCMouse *)connectedMouse {
    return GCMouse.current ?: GCMouse.mice.firstObject;
}
- (void)startRawMouse {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    __weak PointerCapture *weakSelf = self;
    _mouseConnected = [nc addObserverForName:GCMouseDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) { [weakSelf attachMouse:note.object]; }];
    _mouseDisconnected = [nc addObserverForName:GCMouseDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) {
            PointerCapture *capture = weakSelf;
            if (!capture || note.object != capture->_rawMouse) return;
            [capture detachMouse];
            for (NSUInteger i = 0; i < 3; i++) [capture setButton:i down:NO];
            GCMouse *next = capture.connectedMouse;
            if (next && next != note.object) [capture attachMouse:next];
            if (!capture->_rawMouse && capture.sourceChanged) capture.sourceChanged();
        }];
    [self attachMouse:self.connectedMouse];
}
static int axisDelta(double value) { return (int)fmax(-127,fmin(127,trunc(value))); }
- (BOOL)flushPending:(BOOL)synchronous spread:(BOOL)spread {
    int x = axisDelta(_dx), y = axisDelta(_dy), wheel = axisDelta(_wheel), pan = axisDelta(_pan);
    if (!_active || _flushingMotion || !(x || y || wheel || pan)) return NO;
    // Keep at most one third of an already observed movement for the next update.
    // Integer division leaves very small movements intact.
    if (spread) { x -= x / 3; y -= y / 3; }
    NSData *report = PointerReport(_buttons,x,y,wheel,pan);
    _flushingMotion = YES;
    BOOL accepted = YES;
    if (synchronous) self.send(report);
    else accepted = self.tryMotion(report);
    _flushingMotion = NO;
    if (!accepted || !_active) return NO;
    _dx -= x; _dy -= y; _wheel -= wheel; _pan -= pan;
    return YES;
}
- (NSTimeInterval)motionTime { return NSProcessInfo.processInfo.systemUptime; }
- (void)scheduleMotionIn:(NSTimeInterval)delay {
    if (_motionTimer) return;
    __weak PointerCapture *weakSelf = self;
    _motionTimer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        PointerCapture *capture = weakSelf;
        if (!capture || timer != capture->_motionTimer) return;
        capture->_motionTimer = nil;
        [capture flushMotion];
    }];
    [NSRunLoop.mainRunLoop addTimer:_motionTimer forMode:NSRunLoopCommonModes];
}
- (double)largestPendingAxis {
    return fmax(fmax(fabs(_dx),fabs(_dy)),fmax(fabs(_wheel),fabs(_pan)));
}
- (void)flushMotion {
    double pending = [self largestPendingAxis];
    if (!_active || pending < 1) return;
    NSTimeInterval now = [self motionTime];
    NSTimeInterval remaining = _nextMotionTime - now;
    if (remaining > 0 && pending < 128) {
        [self scheduleMotionIn:remaining];
        return;
    }
    [_motionTimer invalidate]; _motionTimer = nil;
    NSTimeInterval tailDelay = _lastSampleTime + smoothInterval - now;
    BOOL spread = _spreadSample && self.smoothMovement && tailDelay >= 0.003 &&
        !_buttons && !axisDelta(_wheel) && !axisDelta(_pan) && pending >= 3 && pending <= 127;
    _spreadSample = NO;
    if (![self flushPending:NO spread:spread]) return; // Transport will signal when space becomes available.
    if (spread) {
        _nextMotionTime = _lastSampleTime + smoothInterval;
        [self scheduleMotionIn:fmax(0, _nextMotionTime - [self motionTime])];
        return;
    }
    _nextMotionTime = [self motionTime] + motionInterval;
    // Split large displacements immediately when the transport has another free slot.
    if ([self largestPendingAxis] < 1 || ![self flushPending:NO spread:NO]) return;
    if ([self largestPendingAxis] >= 1) [self scheduleMotionIn:motionInterval];
}
- (void)acceptMove:(NSEvent *)event early:(BOOL)early {
    if (!_active || _activeSource != PointerSourceSystem || !event || (early && (!_window.keyWindow || !NSApp.active || _buttons))) return;
    // The process tap and AppKit can both deliver the same move. Whichever arrives first wins.
    // Event time comes from the same Quartz event on both paths.
    uint64_t stamp = event.CGEvent ? CGEventGetTimestamp(event.CGEvent) : 0;
    if (event.type == NSEventTypeMouseMoved && stamp) {
        if (stamp < _lastMoveStamp || (stamp == _lastMoveStamp && early != _lastMoveEarly)) return;
        _lastMoveStamp = stamp; _lastMoveEarly = early;
    }
    if (event.deltaX == 0 && event.deltaY == 0) return;
    NSTimeInterval now = [self motionTime];
    NSTimeInterval gap = now - _lastSampleTime;
    _spreadSample = event.type == NSEventTypeMouseMoved && _lastSampleTime > 0 &&
        gap >= motionInterval && gap <= 0.040;
    _lastSampleTime = now;
    _dx += event.deltaX; _dy += event.deltaY; [self flushMotion];
}
- (BOOL)consume:(NSEvent *)e {
    if (!_active) return NO;
    switch (e.type) {
        case NSEventTypeMouseMoved: case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDragged: case NSEventTypeOtherMouseDragged:
            [self acceptMove:e early:NO]; return YES;
        case NSEventTypeScrollWheel: {
            _spreadSample = NO; _lastSampleTime = 0;
            double scale = e.hasPreciseScrollingDeltas ? 12.0 : 1.0;
            _wheel += e.scrollingDeltaY / scale; _pan -= e.scrollingDeltaX / scale; [self flushMotion];
            return YES;
        }
        case NSEventTypeLeftMouseDown: case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseDown: case NSEventTypeRightMouseUp:
        case NSEventTypeOtherMouseDown: case NSEventTypeOtherMouseUp: {
            if (e.buttonNumber < 0 || e.buttonNumber > 2) return YES;
            if (_activeSource != PointerSourceMouse) {
                BOOL down = e.type == NSEventTypeLeftMouseDown || e.type == NSEventTypeRightMouseDown || e.type == NSEventTypeOtherMouseDown;
                [self setButton:e.buttonNumber down:down];
                if (!down && !_buttons && self.preferredSource == PointerSourceMouse && !_rawMouse)
                    [self attachMouse:self.connectedMouse];
            }
            return YES;
        }
        default: return NO;
    }
}
- (void)stop {
    [_motionTimer invalidate]; _motionTimer = nil;
    if (!_active) return;
    _active = NO; _window = nil;
    if (_mouseConnected) [NSNotificationCenter.defaultCenter removeObserver:_mouseConnected];
    if (_mouseDisconnected) [NSNotificationCenter.defaultCenter removeObserver:_mouseDisconnected];
    _mouseConnected = _mouseDisconnected = nil;
    [self detachMouse];
    if (_moveSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(),_moveSource,kCFRunLoopCommonModes);
        CFRelease(_moveSource); _moveSource = NULL;
    }
    if (_moveTap) { CFMachPortInvalidate(_moveTap); CFRelease(_moveTap); _moveTap = NULL; }
    NSEvent.mouseCoalescingEnabled = _previousCoalescing;
    CGAssociateMouseAndMouseCursorPosition(true); CGWarpMouseCursorPosition(_previous); [NSCursor unhide];
    _dx = _dy = _wheel = _pan = 0;
    if (_buttons && self.send) self.send(PointerReport(0,0,0,0,0));
    _buttons = 0;
}
@end
