#import "PointerCapture.h"
#import "bluetooth/Keyboard.h"
#import <unistd.h>
#import <GameController/GameController.h>
#import <os/log.h>

// Send the first sample immediately. Merge very closely spaced samples, including
// delivery bursts after AppKit was busy, before they reach the controller queue.
static const NSTimeInterval motionInterval = 0.004;
static const NSTimeInterval smoothInterval = 0.006;
static const NSTimeInterval maxSplitDelay = 0.004;
enum { fastMotionThreshold = 64 };

static BOOL stableMousePeriod(NSTimeInterval previous, NSTimeInterval current) {
    // Allow delivery jitter around a 125 Hz mouse's nominal 8 ms period.
    return previous >= 0.007 && previous <= 0.010 && current >= 0.007 && current <= 0.010 &&
        fabs(current - previous) <= 0.0015;
}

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
    NSPoint _scrollRemainder;
    uint8_t _buttons, _mouseButtons, _trackpadButtons;
    BOOL _inContact;
    BOOL _previousCoalescing;
    CFMachPortRef _moveTap;
    CFRunLoopSourceRef _moveSource;
    uint64_t _lastMoveStamp;
    BOOL _lastMoveEarly;
    __weak NSWindow *_window;
    NSTimeInterval _nextMotionTime;
    NSTimeInterval _lastMotionWriteTime;
    NSTimer *_motionTimer;
    NSTimer *_keepAlive;
    NSTimeInterval _scheduledMotionTime;
    BOOL _rawSplitPending;
    NSTimeInterval _previousMouseTime, _previousMouseGap, _splitTailDue;
    NSPoint _previousMouseDelta;
    int _splitTailX, _splitTailY;
    BOOL _systemMouseDelta;
    BOOL _flushingMotion;
    NSTimeInterval _lastSampleTime;
    NSTimeInterval _lastContactEndTime;
    NSPoint _strokePosition;
    BOOL _spreadSample;
    GCMouse *_rawMouse;
    NSMapTable<GCMouse *, NSObject *> *_observedMice;
    NSTimer *_mouseProbeTimer;
    BOOL _probeNextSystemMove;
    NSPoint _probeDelta;
    NSTimeInterval _lastSystemMouseMove;
    NSTimeInterval _lastRawMouseMove;
    id _mouseConnected, _mouseDisconnected;
    os_log_t _mouseTimingLog;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        _shareMouse = _shareTrackpad = YES;
        _trackpadSensitivity = 2;
        _mouseReportIntervalMS = 2;
        _fastMouseReportIntervalMS = 2;
        _mouseTimingLog = os_log_create("com.atinyshoe.tabrelay", "MouseTiming");
    }
    return self;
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
    [self startKeepAlive];
    _window = window;
    _lastMoveStamp = 0; _nextMotionTime = 0; _lastSampleTime = 0; _spreadSample = NO;
    _lastContactEndTime = 0;
    _activeSource = PointerSourceSystem;
    if (_shareMouse && _rawMouseMovement) [self startRawMouse];
    // Listen only to moves routed to this process and only during foreground sharing.
    _moveTap = CGEventTapCreateForPid(getpid(), kCGHeadInsertEventTap, kCGEventTapOptionListenOnly,
        CGEventMaskBit(kCGEventMouseMoved), earlyPointerMove, (__bridge void *)self);
    if (_moveTap) {
        _moveSource = CFMachPortCreateRunLoopSource(NULL,_moveTap,-1);
        if (_moveSource) CFRunLoopAddSource(CFRunLoopGetMain(),_moveSource,kCFRunLoopCommonModes);
    }
    return YES;
}
// The raw and window paths share one ordered report writer.
- (BOOL)hasPointerFocus {
    return _active && _window.keyWindow && NSApp.active;
}
- (void)resetMouseCadence {
    _previousMouseTime = _previousMouseGap = _splitTailDue = 0;
}
- (void)queueX:(double)x y:(double)y mouseMove:(BOOL)mouseMove {
    NSTimeInterval now = [self motionTime];
    NSTimeInterval gap = now - _previousMouseTime;
    // Only spread packets the 8-bit descriptor already requires. Require two
    // similar sampling periods and continued motion in the same direction.
    double dx = trunc(_dx + x), dy = trunc(_dy + y);
    double distance = fmax(fabs(dx), fabs(dy));
    BOOL hasTail = _splitTailX || _splitTailY;
    BOOL pace = !self.lowLatency && mouseMove && self.smoothMovement && !_buttons && !hasTail &&
        distance > 127 && distance <= 254 && [self largestPendingAxis] < 1 &&
        !self.wideAxes && stableMousePeriod(_previousMouseGap, gap) &&
        (_activeSource != PointerSourceMouse || _fastMouseReportIntervalMS <= 4) &&
        x * _previousMouseDelta.x + y * _previousMouseDelta.y >
            0.5 * hypot(x,y) * hypot(_previousMouseDelta.x,_previousMouseDelta.y);
    if (mouseMove) {
        _previousMouseGap = _previousMouseTime > 0 ? gap : 0;
        _previousMouseTime = now;
        _previousMouseDelta = NSMakePoint(x,y);
    } else {
        [self resetMouseCadence];
    }
    _systemMouseDelta = mouseMove && _activeSource == PointerSourceSystem;
    _splitTailDue = 0; // A newer sample takes priority over the old deadline.
    _dx += x; _dy += y;
    if (pace) {
        int firstX = (int)lround(dx / 2), firstY = (int)lround(dy / 2);
        NSData *report = [self reportWithX:firstX y:firstY wheel:0 pan:0];
        _spreadSample = NO;
        if (![self writeMotion:report synchronous:NO]) return; // Retry the full delta on the next writable callback.
        _dx -= dx; _dy -= dy;
        _splitTailX = (int)dx - firstX; _splitTailY = (int)dy - firstY;
        _splitTailDue = now + fmin(maxSplitDelay, gap / 2);
        _lastMotionWriteTime = now;
        _nextMotionTime = now + (_activeSource == PointerSourceMouse ? _fastMouseReportIntervalMS / 1000.0 : motionInterval);
        [self scheduleMotionIn:fmax(0, _splitTailDue - [self motionTime])];
        return;
    }
    [self flushMotion];
}
- (void)moveDirectByX:(double)x y:(double)y {
    if (!self.hasPointerFocus || !(x || y) || !isfinite(x) || !isfinite(y)) return;
    if (_activeSource == PointerSourceMouse) os_log_debug(_mouseTimingLog, "Mouse sample");
    _spreadSample = NO;
    [self queueX:x y:y mouseMove:_activeSource != PointerSourceTrackpad];
}
- (void)moveTrackpadByX:(double)x y:(double)y {
    if (!_shareTrackpad || !_trackpadContacts || !self.hasPointerFocus || !isfinite(x) || !isfinite(y)) return;
    if (!_inContact) { _inContact = YES; _strokePosition = NSZeroPoint; }
    if (_activeSource != PointerSourceTrackpad) {
        [self resetMouseCadence];
        if (_splitTailX || _splitTailY) [self flushMotion];
        _activeSource = PointerSourceTrackpad;
        _spreadSample = NO; _nextMotionTime = 0;
        if (self.sourceChanged) self.sourceChanged();
    }
    // Quantize the stroke position, so sub-step movements add up and reversing
    // the same path returns to the same reported position.
    NSPoint previous = _strokePosition;
    _strokePosition.x += x * _trackpadSensitivity;
    _strokePosition.y += y * _trackpadSensitivity;
    [self moveDirectByX:round(_strokePosition.x) - round(previous.x)
                      y:round(_strokePosition.y) - round(previous.y)];
}
- (void)endTrackpadContactAtTime:(NSTimeInterval)timestamp {
    if (!_inContact) return;
    _inContact = NO; _lastContactEndTime = timestamp;
    if (_activeSource != PointerSourceTrackpad) return;
    _activeSource = PointerSourceSystem;
    _lastSampleTime = 0;
    _nextMotionTime = 0;
    if (self.sourceChanged) self.sourceChanged();
}
- (void)finishMotionBeforeButton {
    [_motionTimer invalidate]; _motionTimer = nil; _nextMotionTime = 0; _rawSplitPending = NO;
    [self resetMouseCadence];
    [self flushSplitTail:YES];
    _spreadSample = NO; _lastSampleTime = 0;
    while ([self flushPending:YES spread:NO]) {}
}
- (void)setButton:(NSUInteger)button down:(BOOL)down {
    uint8_t mask = 1 << button;
    if (((_buttons & mask) != 0) == down) return;
    [self finishMotionBeforeButton];
    if (!_active) return;
    if (down) _buttons |= mask; else _buttons &= ~mask;
    self.send([self reportWithX:0 y:0 wheel:0 pan:0]);
}
- (void)button:(NSUInteger)button down:(BOOL)down trackpad:(BOOL)trackpad {
    uint8_t mask = 1 << button;
    uint8_t *source = trackpad ? &_trackpadButtons : &_mouseButtons;
    if (((*source & mask) != 0) == down) return;
    if (down) *source |= mask; else *source &= ~mask;
    if (!trackpad && button == 2 && self.onMiddleClick) {
        if (down) {
            [self finishMotionBeforeButton];
            if (_active && self.onMiddleClick) self.onMiddleClick();
        }
        return;
    }
    [self setButton:button down:((_mouseButtons | _trackpadButtons) & mask) != 0];
}
- (void)cancelMouseProbe {
    [_mouseProbeTimer invalidate]; _mouseProbeTimer = nil;
    _probeDelta = NSZeroPoint;
}
- (void)observeMouse:(GCMouse *)mouse {
    GCMouseInput *input = mouse.mouseInput;
    if (!input || !_active || !_shareMouse || [_observedMice objectForKey:mouse]) return;
    NSObject *registration = [NSObject new];
    [_observedMice setObject:registration forKey:mouse];
    if (!_rawMouse) _probeNextSystemMove = YES;
    // Match the window button/scroll ordering and the IOBluetooth writer's thread.
    mouse.handlerQueue = dispatch_get_main_queue();
    __weak PointerCapture *weakSelf = self;
    __weak GCMouse *weakMouse = mouse;
    input.mouseMovedHandler = ^(GCMouseInput *sender, float x, float y) {
        PointerCapture *capture = weakSelf;
        GCMouse *device = weakMouse;
        if (!capture || !device || [capture->_observedMice objectForKey:device] != registration ||
            !capture.hasPointerFocus || !(x || y) || !isfinite(x) || !isfinite(y)) return;
        // The pointer source follows the preference: with raw movement off the system pointer owns
        // every device, so a raw sample must not claim the source back.
        if (!capture.rawMouseMovement) return;
        NSTimeInterval now = [capture motionTime];
        if (capture->_rawMouse != device) {
            if (capture->_mouseButtons || capture->_trackpadButtons) return; // Keep one owner until release.
            if (!capture->_mouseProbeTimer && capture->_lastSystemMouseMove > 0 && now - capture->_lastSystemMouseMove < 0.008) {
                // The window just sent this movement. Arbitrate again on the next sample.
                capture->_lastSystemMouseMove = 0;
                capture->_probeNextSystemMove = YES;
                return;
            }
            capture->_rawMouse = device;
            [capture resetMouseCadence];
            capture->_spreadSample = NO; capture->_nextMotionTime = 0; capture->_rawSplitPending = NO;
            capture->_lastSystemMouseMove = 0;
            capture->_probeNextSystemMove = NO;
        }
        if (capture->_activeSource != PointerSourceMouse) {
            capture->_activeSource = PointerSourceMouse;
            if (capture.sourceChanged) capture.sourceChanged();
        }
        if (capture->_mouseProbeTimer) [capture cancelMouseProbe];
        capture->_lastRawMouseMove = now;
        [capture moveDirectByX:x y:-y];
    };
    NSArray *buttons = @[input.leftButton, input.rightButton ?: NSNull.null, input.middleButton ?: NSNull.null];
    [buttons enumerateObjectsUsingBlock:^(id item, NSUInteger i, BOOL *stop) {
        if (item == NSNull.null) return;
        GCControllerButtonInput *button = item;
        button.pressedChangedHandler = ^(GCControllerButtonInput *sender, float value, BOOL pressed) {
            PointerCapture *capture = weakSelf;
            GCMouse *device = weakMouse;
            if (capture && device && capture->_rawMouse == device && [capture->_observedMice objectForKey:device] == registration && capture.hasPointerFocus)
                [capture button:i down:pressed trackpad:NO];
        };
    }];
}
- (void)removeMouse:(GCMouse *)mouse {
    if (![_observedMice objectForKey:mouse]) return;
    [_observedMice removeObjectForKey:mouse];
    GCMouseInput *input = mouse.mouseInput;
    input.mouseMovedHandler = nil;
    input.leftButton.pressedChangedHandler = nil;
    input.rightButton.pressedChangedHandler = nil;
    input.middleButton.pressedChangedHandler = nil;
    if (mouse == _rawMouse) {
        for (NSUInteger i = 0; i < 3; i++) [self button:i down:NO trackpad:NO];
        _rawMouse = nil; _activeSource = PointerSourceSystem; _rawSplitPending = NO;
        [self resetMouseCadence];
        if (_splitTailX || _splitTailY) [self flushMotion];
        if (self.sourceChanged) self.sourceChanged();
    }
    if (!_observedMice.count && _mouseProbeTimer) [self finishMouseProbe];
}
- (NSArray<GCMouse *> *)connectedMice {
    return GCMouse.mice;
}
- (void)startRawMouse {
    _observedMice = [NSMapTable strongToStrongObjectsMapTable];
    _lastSystemMouseMove = _lastRawMouseMove = 0;
    _probeNextSystemMove = NO;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    __weak PointerCapture *weakSelf = self;
    _mouseConnected = [nc addObserverForName:GCMouseDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) { [weakSelf observeMouse:note.object]; }];
    _mouseDisconnected = [nc addObserverForName:GCMouseDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) { [weakSelf removeMouse:note.object]; }];
    for (GCMouse *mouse in self.connectedMice) [self observeMouse:mouse];
}
- (BOOL)wideAxes { return !self.usesWideMouseReports || self.usesWideMouseReports(); }
- (NSData *)reportWithX:(int)x y:(int)y wheel:(int)wheel pan:(int)pan {
    return self.wideAxes ? WidePointerReport(_buttons,x,y,wheel,pan) : PointerReport(_buttons,x,y,wheel,pan);
}
static int clampAxis(double value, int low, int high) { return (int)fmax(low,fmin(high,trunc(value))); }
- (BOOL)writeMotion:(NSData *)report synchronous:(BOOL)synchronous {
    if (!_active || _flushingMotion) return NO;
    _flushingMotion = YES;
    BOOL accepted = YES;
    if (synchronous) self.send(report);
    else accepted = self.tryMotion(report);
    if (_activeSource == PointerSourceMouse) {
        if (accepted) os_log_debug(_mouseTimingLog, "Motion submitted");
        else os_log_debug(_mouseTimingLog, "Motion write busy");
    }
    _flushingMotion = NO;
    return accepted && _active;
}
- (BOOL)flushSplitTail:(BOOL)synchronous {
    if (!_splitTailX && !_splitTailY) return YES;
    if (![self writeMotion:[self reportWithX:_splitTailX y:_splitTailY wheel:0 pan:0] synchronous:synchronous]) return NO;
    _splitTailX = _splitTailY = 0;
    _splitTailDue = 0;
    return YES;
}
- (BOOL)flushPending:(BOOL)synchronous spread:(BOOL)spread {
    BOOL wide = self.wideAxes;
    int low = wide ? INT16_MIN : -127, high = wide ? INT16_MAX : 127;
    int x = clampAxis(_dx, low, high), y = clampAxis(_dy, low, high);
    int wheel = clampAxis(_wheel,-127,127), pan = clampAxis(_pan,-127,127);
    if (!_active || _flushingMotion || !(x || y || wheel || pan)) return NO;
    if ((_activeSource == PointerSourceMouse || (_systemMouseDelta && !wide && self.smoothMovement)) &&
        (trunc(_dx) != x || trunc(_dy) != y)) {
        // Each chunk should follow the measured direction, including diagonal drags.
        double scale = 1.0 / fmax(trunc(_dx) / (_dx < 0 ? low : high), trunc(_dy) / (_dy < 0 ? low : high));
        x = (int)lround(trunc(_dx) * scale);
        y = (int)lround(trunc(_dy) * scale);
    }
    // Keep at most one third of an already observed movement for the next update.
    // Integer division leaves very small movements intact.
    if (spread) { x -= x / 3; y -= y / 3; }
    NSData *report = [self reportWithX:x y:y wheel:wheel pan:pan];
    if (![self writeMotion:report synchronous:synchronous]) return NO;
    _dx -= x; _dy -= y; _wheel -= wheel; _pan -= pan;
    return YES;
}
- (NSTimeInterval)motionTime { return NSProcessInfo.processInfo.systemUptime; }
- (void)scheduleMotionIn:(NSTimeInterval)delay {
    NSTimeInterval deadline = [self motionTime] + delay;
    if (_motionTimer && deadline >= _scheduledMotionTime) return;
    _scheduledMotionTime = deadline;
    if (_motionTimer) {
        _motionTimer.fireDate = [NSDate dateWithTimeIntervalSinceNow:delay];
        return;
    }
    __weak PointerCapture *weakSelf = self;
    _motionTimer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        PointerCapture *capture = weakSelf;
        if (!capture || timer != capture->_motionTimer) return;
        capture->_motionTimer = nil;
        [capture flushMotion];
    }];
    [NSRunLoop.mainRunLoop addTimer:_motionTimer forMode:NSRunLoopCommonModes];
}
- (void)setLowLatency:(BOOL)lowLatency {
    _lowLatency = lowLatency;
    if (_active) [self startKeepAlive];
}
- (void)startKeepAlive {
    [_keepAlive invalidate]; _keepAlive = nil;
    if (!_active || !self.lowLatency) return;
    __weak PointerCapture *weakSelf = self;
    _keepAlive = [NSTimer timerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *timer) {
        PointerCapture *capture = weakSelf;
        if (!capture || timer != capture->_keepAlive || !capture->_active || capture->_flushingMotion) return;
        // Never compete with real motion: a keep-alive packet in flight would delay the first
        // sample of a new stroke by a full connection event.
        if ([capture largestPendingAxis] >= 1) return;
        // A steady trickle of empty reports keeps the ACL out of sniff mode, so the first real
        // movement does not have to wait for the link to wake up. Use the queued writer: a busy
        // synchronous write would look like a transport failure and drop the connection.
        if (capture.tryMotion) capture.tryMotion([capture reportWithX:0 y:0 wheel:0 pan:0]);
    }];
    [NSRunLoop.mainRunLoop addTimer:_keepAlive forMode:NSRunLoopCommonModes];
}
- (double)largestPendingAxis {
    return fmax(fmax(fabs(_dx),fabs(_dy)),fmax(fabs(_wheel),fabs(_pan)));
}
- (void)flushMotion {
    if (!_active || _flushingMotion) return;
    if (self.lowLatency) {
        // Every queued sample leaves as soon as the transport accepts it: no report pacing,
        // no delayed split tail, no deliberate spreading across frames.
        _nextMotionTime = 0;
        _spreadSample = NO;
        while (_splitTailX || _splitTailY) { if (![self flushSplitTail:NO]) return; }
        while ([self largestPendingAxis] >= 1) {
            if (![self flushPending:NO spread:NO]) return;
        }
        _lastMotionWriteTime = [self motionTime];
        return;
    }
    if (_splitTailX || _splitTailY) {
        NSTimeInterval delay = _splitTailDue - [self motionTime];
        if (delay > 0 && self.smoothMovement) { [self scheduleMotionIn:delay]; return; }
        if (![self flushSplitTail:NO]) return;
    }
    double pending = [self largestPendingAxis];
    if (!_active || pending < 1) { _rawSplitPending = NO; return; }
    NSTimeInterval now = [self motionTime];
    NSTimeInterval remaining = _nextMotionTime - now;
    double mouseDistance = fmax(fabs(trunc(_dx)),fabs(trunc(_dy)));
    BOOL wide = self.wideAxes;
    double maxAxis = wide ? INT16_MAX : 127, minAxis = wide ? INT16_MIN : -127;
    BOOL splitXY = trunc(_dx) > maxAxis || trunc(_dx) < minAxis || trunc(_dy) > maxAxis || trunc(_dy) < minAxis;
    BOOL rawMouseMotion = _activeSource == PointerSourceMouse && mouseDistance >= 1;
    NSTimeInterval interval = motionInterval;
    if (rawMouseMotion) {
        NSInteger ms = mouseDistance >= fastMotionThreshold ? _fastMouseReportIntervalMS : _mouseReportIntervalMS;
        interval = ms / 1000.0;
        if (_nextMotionTime > 0) remaining = _lastMotionWriteTime + interval - now;
    }
    if (!rawMouseMotion) _rawSplitPending = NO;
    if (remaining > 0 && !splitXY && fabs(_wheel) < 128 && fabs(_pan) < 128 && !_rawSplitPending) {
        [self scheduleMotionIn:remaining];
        return;
    }
    [_motionTimer invalidate]; _motionTimer = nil;
    NSTimeInterval tailDelay = _lastSampleTime + smoothInterval - now;
    BOOL spread = _spreadSample && self.smoothMovement && tailDelay >= 0.003 &&
        !_buttons && fabs(_wheel) < 1 && fabs(_pan) < 1 && pending >= 3 && pending <= 127;
    _spreadSample = NO;
    if (![self flushPending:NO spread:spread]) return; // Transport will signal when space becomes available.
    _lastMotionWriteTime = [self motionTime];
    if (rawMouseMotion && splitXY) _rawSplitPending = YES;
    if (spread) {
        _nextMotionTime = _lastSampleTime + smoothInterval;
        [self scheduleMotionIn:fmax(0, _nextMotionTime - [self motionTime])];
        return;
    }
    _nextMotionTime = _lastMotionWriteTime + interval;
    // A split movement is already due. Send its remainder as soon as the
    // transport frees a slot, even for a small last chunk.
    double tail = [self largestPendingAxis];
    if (tail >= 1 && (!rawMouseMotion || _rawSplitPending)) {
        if (![self flushPending:NO spread:NO]) return;
        tail = [self largestPendingAxis];
    }
    if (tail < 1) _rawSplitPending = NO;
    if (tail >= 1) [self scheduleMotionIn:interval];
}
- (void)finishMouseProbe {
    NSPoint delta = _probeDelta;
    [self cancelMouseProbe];
    if (!self.hasPointerFocus) return;
    BOOL switched = _activeSource != PointerSourceSystem;
    [self resetMouseCadence];
    _rawMouse = nil; _activeSource = PointerSourceSystem;
    _rawSplitPending = NO; _lastSampleTime = 0;
    if (switched && self.sourceChanged) self.sourceChanged();
    _probeNextSystemMove = NO;
    _lastSystemMouseMove = [self motionTime];
    [self moveDirectByX:delta.x y:delta.y];
}
- (void)acceptMove:(NSEvent *)event early:(BOOL)early {
    if (!_active || !event || (early && (!_window.keyWindow || !NSApp.active || _buttons))) return;
    // A system copy of the last trackpad movement can arrive after the lift.
    BOOL touch = event.subtype == NSEventSubtypeTouch;
    if (touch ? !_shareTrackpad : !_shareMouse) return;
    if (touch && _trackpadContacts && (_inContact || (event.timestamp > 0 && event.timestamp <= _lastContactEndTime))) return;
    // The trackpad reports its travel twice: as contact samples and as ordinary pointer moves.
    // While a contact is down the contact path owns the pointer, so the system copy would only
    // flip the source back to the system pointer between two samples.
    if (!touch && _trackpadContacts && _inContact && !_rawMouse) return;
    // The process tap and AppKit can both deliver the same move. Whichever arrives first wins.
    // Event time comes from the same Quartz event on both paths.
    uint64_t stamp = event.CGEvent ? CGEventGetTimestamp(event.CGEvent) : 0;
    if (event.type == NSEventTypeMouseMoved && stamp) {
        if (stamp < _lastMoveStamp || (stamp == _lastMoveStamp && early != _lastMoveEarly)) return;
        _lastMoveStamp = stamp; _lastMoveEarly = early;
    }
    if (event.deltaX == 0 && event.deltaY == 0) return;
    NSTimeInterval now = [self motionTime];
    BOOL mouseMode = !touch && _rawMouseMovement;
    if (mouseMode && _observedMice.count) {
        // Give the two APIs a chance to deliver the same movement in either order.
        if (_rawMouse && now - _lastRawMouseMove < 0.030) return;
        // A pause alone is no reason to probe a previously silent mouse again.
        if (_mouseProbeTimer || _rawMouse || (!_buttons && _probeNextSystemMove)) {
            _probeDelta.x += event.deltaX; _probeDelta.y += event.deltaY;
            if (!_mouseProbeTimer) {
                __weak PointerCapture *weakSelf = self;
                _mouseProbeTimer = [NSTimer timerWithTimeInterval:0.008 repeats:NO block:^(NSTimer *timer) {
                    PointerCapture *capture = weakSelf;
                    if (capture && timer == capture->_mouseProbeTimer) [capture finishMouseProbe];
                }];
                [NSRunLoop.mainRunLoop addTimer:_mouseProbeTimer forMode:NSRunLoopCommonModes];
            }
            return;
        }
    }
    if (mouseMode) _lastSystemMouseMove = now;
    if (_activeSource != PointerSourceSystem) {
        [self resetMouseCadence];
        _activeSource = PointerSourceSystem;
        if (self.sourceChanged) self.sourceChanged();
    }
    NSTimeInterval gap = now - _lastSampleTime;
    _spreadSample = !mouseMode && event.type == NSEventTypeMouseMoved && _lastSampleTime > 0 &&
        gap >= motionInterval && gap <= 0.040;
    _lastSampleTime = now;
    [self queueX:event.deltaX y:event.deltaY mouseMove:!touch && event.type == NSEventTypeMouseMoved];
}
- (BOOL)consume:(NSEvent *)e {
    if (!_active) return NO;
    switch (e.type) {
        case NSEventTypeMouseMoved: case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDragged: case NSEventTypeOtherMouseDragged:
            [self acceptMove:e early:NO]; return YES;
        case NSEventTypeScrollWheel: {
            BOOL touch = e.phase != NSEventPhaseNone || e.momentumPhase != NSEventPhaseNone || (_inContact && e.hasPreciseScrollingDeltas);
            if (touch ? !_shareTrackpad : !_shareMouse) return YES;
            double x = e.scrollingDeltaX, y = e.scrollingDeltaY;
            if (e.hasPreciseScrollingDeltas) {
                if (e.momentumPhase != NSEventPhaseNone) return YES;
                if (e.phase & NSEventPhaseBegan) _scrollRemainder = NSZeroPoint;
                _scrollRemainder.x += x / 12.0; _scrollRemainder.y += y / 12.0;
                x = trunc(_scrollRemainder.x); y = trunc(_scrollRemainder.y);
                _scrollRemainder.x -= x; _scrollRemainder.y -= y;
                if (e.phase & (NSEventPhaseEnded | NSEventPhaseCancelled)) _scrollRemainder = NSZeroPoint;
            }
            _spreadSample = NO; _lastSampleTime = 0;
            [self resetMouseCadence];
            _wheel += y; _pan -= x; [self flushMotion];
            return YES;
        }
        case NSEventTypeLeftMouseDown: case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseDown: case NSEventTypeRightMouseUp:
        case NSEventTypeOtherMouseDown: case NSEventTypeOtherMouseUp: {
            if (e.buttonNumber < 0 || e.buttonNumber > 2) return YES;
            BOOL touch = e.subtype == NSEventSubtypeTouch;
            if (touch ? !_shareTrackpad : !_shareMouse) return YES;
            if (!touch && _mouseProbeTimer) [self finishMouseProbe];
            BOOL down = e.type == NSEventTypeLeftMouseDown || e.type == NSEventTypeRightMouseDown || e.type == NSEventTypeOtherMouseDown;
            // GCMouse owns raw buttons. AppKit still delivers trackpad clicks independently.
            GCMouseInput *raw = _rawMouse.mouseInput;
            BOOL rawButton = e.buttonNumber == 0 ? raw.leftButton != nil :
                (e.buttonNumber == 1 ? raw.rightButton != nil : raw.middleButton != nil);
            if (touch || !rawButton) [self button:e.buttonNumber down:down trackpad:touch];
            return YES;
        }
        default: return NO;
    }
}
- (void)stop {
    [_motionTimer invalidate]; _motionTimer = nil;
    if (!_active) return;
    // Settle an already-started split while the current host still owns input.
    if (self.send) [self flushSplitTail:YES];
    _active = NO; _window = nil;
    [_keepAlive invalidate]; _keepAlive = nil;
    _splitTailX = _splitTailY = 0; [self resetMouseCadence];
    if (_mouseConnected) [NSNotificationCenter.defaultCenter removeObserver:_mouseConnected];
    if (_mouseDisconnected) [NSNotificationCenter.defaultCenter removeObserver:_mouseDisconnected];
    _mouseConnected = _mouseDisconnected = nil;
    [self cancelMouseProbe];
    for (GCMouse *mouse in _observedMice.keyEnumerator.allObjects) [self removeMouse:mouse];
    _observedMice = nil;
    if (_moveSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(),_moveSource,kCFRunLoopCommonModes);
        CFRelease(_moveSource); _moveSource = NULL;
    }
    if (_moveTap) { CFMachPortInvalidate(_moveTap); CFRelease(_moveTap); _moveTap = NULL; }
    NSEvent.mouseCoalescingEnabled = _previousCoalescing;
    CGAssociateMouseAndMouseCursorPosition(true); CGWarpMouseCursorPosition(_previous); [NSCursor unhide];
    _dx = _dy = _wheel = _pan = 0;
    _scrollRemainder = NSZeroPoint;
    if (_buttons && self.send) {
        _buttons = 0;
        self.send([self reportWithX:0 y:0 wheel:0 pan:0]);
    }
    _buttons = _mouseButtons = _trackpadButtons = 0;
    _inContact = NO;
}
@end
