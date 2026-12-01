#import "DeviceLink.h"
#import "Keyboard.h"

enum { ControlPSM = 0x11, InterruptPSM = 0x13, MotionSlots = 2 };
static NSData *packet(uint8_t header, NSData *payload) {
    NSMutableData *data = [NSMutableData dataWithBytes:&header length:1];
    if (payload) [data appendData:payload];
    return data;
}
static NSString *ioFailure(NSString *action, IOReturn code) {
    return [NSString stringWithFormat:NSLocalizedString(@"%@ (0x%08x). Select your Mac on the device and try again.", nil), action, (unsigned)code];
}
static BOOL sameChannel(IOBluetoothL2CAPChannel *a, IOBluetoothL2CAPChannel *b) {
    return a && b && (a == b || (a.objectID != 0 && a.objectID == b.objectID));
}
static id child(IOBluetoothSDPDataElement *element, NSUInteger index) {
    NSArray *values = element.getArrayValue;
    return index < values.count ? values[index] : nil;
}

@implementation DeviceLink {
    IOBluetoothSDPServiceRecord *_record;
    IOBluetoothUserNotification *_controlListener, *_interruptListener;
    IOBluetoothL2CAPChannel *_control, *_interrupt;
    BOOL _controlOpen, _interruptOpen;
    BluetoothL2CAPPSM _openingPSM;
    NSTimer *_timeout;
    NSData *_lastReport, *_motionPackets[MotionSlots];
    uintptr_t _motionSequence, _motionTokens[MotionSlots];
    BOOL _submittingMotion, _waitingForQueue;
    NSTimer *_queueRetry;
    uint8_t _protocolMode, _leds, _pointerButtons;
    NSString *_status;
}
@synthesize target = _target;
- (BOOL)published { return _record != nil; }
- (BOOL)channelsOpen { return _controlOpen && _interruptOpen; }
- (BOOL)ready { return self.channelsOpen && _target.isPaired; }
- (BOOL)connecting { return (_control || _interrupt) && !self.ready; }
- (NSString *)status { return _status ?: NSLocalizedString(@"Pair a device to get started, or refresh to select a paired device.", nil); }
- (void)note:(NSString *)status {
    _status = [status copy];
    if (self.changed) self.changed();
}
- (BOOL)publish {
    if (_record) return YES;
    if (!IOBluetoothHostController.defaultController.powerState) {
        [self note:NSLocalizedString(@"Turn on Bluetooth and allow TabRelay to use it, then try again.", nil)];
        return NO;
    }
    _record = [IOBluetoothSDPServiceRecord publishedServiceRecordWithDictionary:KeyboardServiceDictionary()];
    if (!_record) {
        [self note:NSLocalizedString(@"Could not start the keyboard service. Check Bluetooth access and quit any other Bluetooth keyboard apps.", nil)];
        return NO;
    }
    BluetoothL2CAPPSM actualControl = 0;
    IOBluetoothSDPDataElement *additional = [_record getAttributeDataElement:0x000d];
    NSNumber *actualInterrupt = [child(child(child(additional, 0), 0), 1) getNumberValue];
    if ([_record getL2CAPPSM:&actualControl] || actualControl != ControlPSM || actualInterrupt.unsignedIntValue != InterruptPSM) {
        [self stop];
        [self note:[NSString stringWithFormat:NSLocalizedString(@"HID channels unavailable (control %u, input %@). Quit any other Bluetooth keyboard apps and try again.", nil), actualControl, actualInterrupt ?: NSLocalizedString(@"unknown", nil)]];
        return NO;
    }
    _controlListener = [self listen:ControlPSM];
    _interruptListener = [self listen:InterruptPSM];
    if (!_controlListener || !_interruptListener) {
        [self stop]; [self note:NSLocalizedString(@"Could not listen for HID connections. Check Bluetooth permissions.", nil)]; return NO;
    }
    [self note:NSLocalizedString(@"Keyboard service ready. Choose a paired device or pair a new one.", nil)];
    return YES;
}
- (IOBluetoothUserNotification *)listen:(BluetoothL2CAPPSM)psm {
    return [IOBluetoothL2CAPChannel registerForChannelOpenNotifications:self selector:@selector(incoming:channel:)
        withPSM:psm direction:kIOBluetoothUserNotificationChannelDirectionIncoming];
}
- (void)selectTarget:(IOBluetoothDevice *)device {
    if ([_target.addressString isEqual:device.addressString]) return;
    [self disconnect]; _target = device;
    [self note:device ? [NSString stringWithFormat:NSLocalizedString(@"%@ selected. Ready to connect.", nil), device.nameOrAddress] : NSLocalizedString(@"Choose a paired device.", nil)];
}
- (void)disconnect {
    [_timeout invalidate]; _timeout = nil;
    [_queueRetry invalidate]; _queueRetry = nil; _waitingForQueue = NO;
    IOBluetoothL2CAPChannel *interrupt = _interrupt, *control = _control;
    _interrupt = nil; _control = nil;
    _controlOpen = NO; _interruptOpen = NO;
    for (NSUInteger i=0; i<MotionSlots; i++) _motionPackets[i] = nil;
    _lastReport = nil; _protocolMode = 1; _leds = 0; _pointerButtons = 0;
    [interrupt setDelegate:nil]; [control setDelegate:nil];
    [interrupt closeChannel]; [control closeChannel];
}
- (void)stop {
    [_controlListener unregister]; [_interruptListener unregister];
    _controlListener = nil; _interruptListener = nil;
    [self disconnect]; [_record removeServiceRecord]; _record = nil;
}
- (void)cancelConnection {
    [self disconnect]; [self note:NSLocalizedString(@"Connection cancelled. You can reconnect at any time.", nil)];
}
- (void)endSession {
    [self stop]; [self note:NSLocalizedString(@"Keyboard disconnected. Click Connect to reconnect.", nil)];
}
- (void)armTimeout {
    [_timeout invalidate];
    _timeout = [NSTimer scheduledTimerWithTimeInterval:18 repeats:NO block:^(NSTimer *timer) {
        NSString *transport = self->_target.isConnected ? NSLocalizedString(@"Bluetooth is connected", nil) : NSLocalizedString(@"Bluetooth is disconnected", nil);
        NSString *missing = self->_controlOpen ? NSLocalizedString(@"input channel", nil) : NSLocalizedString(@"control channel", nil);
        [self disconnect];
        [self note:[NSString stringWithFormat:NSLocalizedString(@"%@. The keyboard %@ is unavailable. Select your Mac in the device’s Bluetooth settings and try again.", nil),transport,missing]];
    }];
}
- (void)connect {
    if (self.ready || !_record) return;
    if (!_target.isPaired) { [self note:NSLocalizedString(@"Pair the device in Bluetooth settings, then refresh and select it.", nil)]; return; }
    if (!_control) {
        [self armTimeout]; [self note:NSLocalizedString(@"Opening the control channel…", nil)]; [self openPSM:ControlPSM];
    } else if (_controlOpen && !_interrupt) {
        [self armTimeout]; [self openPSM:InterruptPSM];
    }
}
- (void)openPSM:(BluetoothL2CAPPSM)psm {
    IOBluetoothL2CAPChannel *channel = nil;
    _openingPSM = psm;
    IOReturn err = [_target openL2CAPChannelAsync:&channel withPSM:psm delegate:self];
    _openingPSM = 0;
    if (err || !channel) {
        [self disconnect]; [self note:ioFailure(NSLocalizedString(@"The device declined the HID connection", nil), err)]; return;
    }
    IOBluetoothL2CAPChannel *current = psm == ControlPSM ? _control : _interrupt;
    if (current && !sameChannel(current, channel)) {
        [channel setDelegate:nil]; [channel closeChannel]; return;
    }
    if (psm == ControlPSM) _control = channel; else _interrupt = channel;
}
- (void)incoming:(IOBluetoothUserNotification *)notification channel:(IOBluetoothL2CAPChannel *)channel {
    if (!_record || !channel.device.isPaired) return;
    if (![channel.device.addressString isEqual:_target.addressString]) {
        if (!self.acceptNewPair || !self.acceptNewPair(channel.device)) return;
        [self selectTarget:channel.device];
    }
    BOOL isControl = channel.PSM == ControlPSM;
    IOBluetoothL2CAPChannel *existing = isControl ? _control : _interrupt;
    if (existing && !sameChannel(existing, channel)) {
        if (isControl ? _controlOpen : _interruptOpen) return;
        // The host can dial back while our outgoing connection is still pending.
        if (isControl) _control = nil; else _interrupt = nil;
        [existing setDelegate:nil]; [existing closeChannel];
    }
    if (isControl) _control = channel; else _interrupt = channel;
    if ([channel setDelegate:self] != kIOReturnSuccess) {
        [self disconnect]; [self note:NSLocalizedString(@"Could not accept the HID channel. Reconnect the device.", nil)]; return;
    }
    if (isControl) _controlOpen = YES; else _interruptOpen = YES;
    [self updateChannels];
}
- (void)l2capChannelOpenComplete:(IOBluetoothL2CAPChannel *)channel status:(IOReturn)err {
    if (_openingPSM && channel.PSM == _openingPSM && [channel.device.addressString isEqual:_target.addressString]) {
        // The framework may complete an already-open channel before returning its reference.
        dispatch_async(dispatch_get_main_queue(), ^{ [self l2capChannelOpenComplete:channel status:err]; });
        return;
    }
    if (!sameChannel(channel, _control) && !sameChannel(channel, _interrupt)) return;
    if (err) { [self disconnect]; [self note:ioFailure(NSLocalizedString(@"The device did not open the HID channel", nil), err)]; return; }
    if (sameChannel(channel, _control)) _controlOpen = YES; else _interruptOpen = YES;
    if (sameChannel(channel, _control) && !channel.isIncoming && !_interrupt) [self openPSM:InterruptPSM];
    if (_control || _interrupt) [self updateChannels];
}
- (void)updateChannels {
    if (self.ready) {
        [_timeout invalidate]; _timeout = nil;
        [self note:[NSString stringWithFormat:NSLocalizedString(@"Keyboard connected to %@.", nil), _target.nameOrAddress]];
    } else {
        [self armTimeout];
        [self note:_controlOpen ? NSLocalizedString(@"Control channel connected. Waiting for input…", nil) : NSLocalizedString(@"Input channel connected. Waiting for control…", nil)];
    }
}
- (void)l2capChannelClosed:(IOBluetoothL2CAPChannel *)channel {
    if (!sameChannel(channel, _interrupt) && !sameChannel(channel, _control)) return;
    [self disconnect]; [self note:NSLocalizedString(@"Device disconnected. Input returned to your Mac.", nil)];
}
- (BOOL)write:(NSData *)data to:(IOBluetoothL2CAPChannel *)channel {
    if (!channel) return NO;
    IOReturn result = [channel writeSync:(void *)data.bytes length:(UInt16)data.length];
    if (!result) return YES;
    [self disconnect]; [self note:ioFailure(NSLocalizedString(@"Bluetooth write failed. Input returned to your Mac", nil), result)]; return NO;
}
- (BOOL)sendReport:(NSData *)report {
    if (!self.ready || report.length != 8) return NO;
    if (![self write:packet(0xa1, packet(1, report)) to:_interrupt]) return NO;
    _lastReport = [report copy]; return YES;
}
- (NSData *)pointerBody:(NSData *)full {
    return _protocolMode == 0 ? [full subdataWithRange:NSMakeRange(0,3)] : full;
}
- (BOOL)tryPointerMotion:(NSData *)report {
    // Both channels already belong to the selected, paired host. Keep pairing lookups off the motion path.
    if (!_interruptOpen || !_controlOpen || !_target || report.length != 5) return NO;
    if (_waitingForQueue) return NO;
    NSUInteger slot = 0;
    while (slot < MotionSlots && _motionPackets[slot]) slot++;
    if (slot == MotionSlots) return NO;
    NSData *data = packet(0xa1,packet(2,[self pointerBody:report]));
    _motionPackets[slot] = data;
    uintptr_t token = ++_motionSequence;
    _motionTokens[slot] = token;
    _submittingMotion = YES;
    IOReturn result = [_interrupt writeAsync:(void *)data.bytes length:(UInt16)data.length refcon:(void *)token];
    _submittingMotion = NO;
    if (result == kIOReturnSuccess) return YES;
    _motionPackets[slot] = nil;
    if (result == kIOReturnBusy || result == kIOReturnNoResources) {
        _waitingForQueue = YES;
        if (!_motionPackets[1-slot]) {
            // There may be no completion to wake the writer when the very first write was refused.
            __weak DeviceLink *weakSelf = self;
            _queueRetry = [NSTimer timerWithTimeInterval:0.008 repeats:NO block:^(NSTimer *timer) {
                DeviceLink *link = weakSelf;
                if (link && timer == link->_queueRetry) [link wakeMotionWriter];
            }];
            [NSRunLoop.mainRunLoop addTimer:_queueRetry forMode:NSRunLoopCommonModes];
        }
        return NO;
    }
    [self disconnect]; [self note:ioFailure(NSLocalizedString(@"Pointer transfer interrupted", nil),result)]; return NO;
}
- (void)l2capChannelWriteComplete:(IOBluetoothL2CAPChannel *)channel refcon:(void *)refcon status:(IOReturn)status {
    if (!NSThread.isMainThread || _submittingMotion) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self l2capChannelWriteComplete:channel refcon:refcon status:status]; });
        return;
    }
    if (!sameChannel(channel, _interrupt)) return;
    NSUInteger slot = 0;
    while (slot < MotionSlots && (!_motionPackets[slot] || _motionTokens[slot] != (uintptr_t)refcon)) slot++;
    if (slot == MotionSlots) return;
    _motionPackets[slot] = nil;
    if (status) { [self disconnect]; [self note:ioFailure(NSLocalizedString(@"Pointer transfer interrupted", nil),status)]; return; }
    [self wakeMotionWriter];
}
- (void)l2capChannelQueueSpaceAvailable:(IOBluetoothL2CAPChannel *)channel {
    if (!NSThread.isMainThread || _submittingMotion) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self l2capChannelQueueSpaceAvailable:channel]; });
        return;
    }
    if (_waitingForQueue && sameChannel(channel,_interrupt)) [self wakeMotionWriter];
}
- (void)wakeMotionWriter {
    [_queueRetry invalidate]; _queueRetry = nil; _waitingForQueue = NO;
    if (self.motionWritable) self.motionWritable();
}
- (BOOL)sendPointer:(NSData *)report {
    if (!self.ready || report.length != 5) return NO;
    if (![self write:packet(0xa1,packet(2,[self pointerBody:report])) to:_interrupt]) return NO;
    _pointerButtons = ((const uint8_t *)report.bytes)[0]; return YES;
}
- (void)l2capChannelData:(IOBluetoothL2CAPChannel *)channel data:(void *)data length:(size_t)length {
    if (!length) return;
    const uint8_t *p = data;
    if (sameChannel(channel, _interrupt)) {
        if (length == 3 && p[0] == 0xa2 && p[1] == 1) _leds = p[2];
        return;
    }
    if (!sameChannel(channel, _control)) return;
    uint8_t command = p[0] >> 4, arg = p[0] & 0x0f;
    NSData *reply = nil;
    switch (command) {
        case 1: // HID_CONTROL; virtual cable unplug.
            if (arg == 5) { [self disconnect]; [self note:NSLocalizedString(@"The device disconnected the keyboard.", nil)]; }
            return;
        case 4: { // GET_REPORT, with optional little-endian buffer size
            uint8_t type = arg & 3;
            if (length != ((arg & 8) ? 4u : 2u) || (p[1] != 1 && p[1] != 2)) { reply = packet(2, nil); break; }
            if (type != 1 && type != 2) { reply = packet(3, nil); break; }
            NSData *body;
            if (p[1] == 2) {
                if (type != 1) { reply = packet(3,nil); break; }
                body = [self pointerBody:PointerReport(_pointerButtons,0,0,0,0)];
            } else body = type == 1 ? (_lastReport ?: [NSMutableData dataWithLength:8]) : packet(_leds, nil);
            NSData *report = packet(p[1], body);
            if (arg & 8) report = [report subdataWithRange:NSMakeRange(0, MIN(report.length, (NSUInteger)(p[2] | (p[3] << 8))))];
            reply = packet(0xa0 | type, report); break;
        }
        case 5: // SET_REPORT, output LEDs
            if (arg == 2 && length == 3 && p[1] == 1) { _leds = p[2]; reply = packet(0,nil); }
            else reply = packet(4,nil);
            break;
        case 6: reply = packet(0xa0, packet(_protocolMode, nil)); break;
        case 7:
            if (arg <= 1) { _protocolMode = arg; reply = packet(0,nil); }
            else reply = packet(4,nil);
            break;
        default: reply = packet(3,nil); // Unsupported transaction
    }
    [self write:reply to:_control];
}
@end
