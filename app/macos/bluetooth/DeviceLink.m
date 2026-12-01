#import "AppLanguage.h"
#import "DeviceLink.h"
#import "Keyboard.h"
#import <os/log.h>

enum { ControlPSM = 0x11, InterruptPSM = 0x13, MotionSlots = 2 };
static NSData *packet(uint8_t header, NSData *payload) {
    NSMutableData *data = [NSMutableData dataWithBytes:&header length:1];
    if (payload) [data appendData:payload];
    return data;
}
static NSString *ioFailure(NSString *action, IOReturn code) {
    return [NSString stringWithFormat:AppText(@"%@ (0x%08x). Select your Mac on the device and try again."), action, (unsigned)code];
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
    IOBluetoothUserNotification *_resetListener;
    BOOL _canRecoverStaleConnection, _waitingForBaseband, _recoveredOnce;
    NSData *_lastReport, *_motionPackets[MotionSlots];
    uintptr_t _motionSequence, _motionTokens[MotionSlots];
    BOOL _submittingMotion, _waitingForQueue;
    NSTimer *_queueRetry;
    uint8_t _protocolMode, _leds, _pointerButtons;
    NSString *(^_status)(void);
}
@synthesize target = _target;
- (instancetype)init {
    if ((self = [super init])) _protocolMode = 1;
    return self;
}
- (BOOL)wideMouseReports { return _protocolMode == 1 && !self.legacyMouseReports; }
- (BOOL)published { return _record != nil; }
- (BOOL)channelsOpen { return _controlOpen && _interruptOpen; }
- (BOOL)ready { return self.channelsOpen && _target.isPaired; }
- (BOOL)connecting { return (_waitingForBaseband || _resetListener || _control || _interrupt) && !self.ready; }
- (NSString *)status { return _status ? _status() : AppText(@"Pair a device to get started, or refresh to select a paired device."); }
- (void)noteText:(NSString *(^)(void))status {
    _status = [status copy];
    if (self.changed) self.changed();
}
- (void)note:(NSString *)key {
    [self noteText:^{ return AppText(key); }];
}
- (void)noteFailure:(NSString *)key code:(IOReturn)code {
    [self noteText:^{ return ioFailure(AppText(key),code); }];
}
- (BOOL)publish {
    if (_record) return YES;
    if (!IOBluetoothHostController.defaultController.powerState) {
        [self note:@"Turn on Bluetooth and allow TabRelay to use it, then try again."];
        return NO;
    }
    // Install both listeners before the SDP record can prompt a paired host to dial back.
    _controlListener = [self listen:ControlPSM];
    _interruptListener = [self listen:InterruptPSM];
    if (!_controlListener || !_interruptListener) {
        [self stop]; [self note:@"Could not listen for HID connections. Check Bluetooth permissions."]; return NO;
    }
    _record = [IOBluetoothSDPServiceRecord publishedServiceRecordWithDictionary:KeyboardServiceDictionary(self.legacyMouseReports)];
    if (!_record) {
        [self stop];
        [self note:@"Could not start the keyboard service. Check Bluetooth access and quit any other Bluetooth keyboard apps."];
        return NO;
    }
    BluetoothL2CAPPSM actualControl = 0;
    IOBluetoothSDPDataElement *additional = [_record getAttributeDataElement:0x000d];
    NSNumber *actualInterrupt = [child(child(child(additional, 0), 0), 1) getNumberValue];
    if ([_record getL2CAPPSM:&actualControl] || actualControl != ControlPSM || actualInterrupt.unsignedIntValue != InterruptPSM) {
        [self stop];
        [self noteText:^{ return [NSString stringWithFormat:AppText(@"HID channels unavailable (control %u, input %@). Quit any other Bluetooth keyboard apps and try again."), actualControl, actualInterrupt ?: AppText(@"unknown")]; }];
        return NO;
    }
    os_log(OS_LOG_DEFAULT, "TabRelay HID listening for control and input");
    [self note:@"Keyboard service ready. Choose a paired device or pair a new one."];
    return YES;
}
- (IOBluetoothUserNotification *)listen:(BluetoothL2CAPPSM)psm {
    return [IOBluetoothL2CAPChannel registerForChannelOpenNotifications:self selector:@selector(incoming:channel:)
        withPSM:psm direction:kIOBluetoothUserNotificationChannelDirectionIncoming];
}
- (void)selectTarget:(IOBluetoothDevice *)device {
    if ([_target.addressString isEqual:device.addressString]) return;
    [self disconnect]; _target = device; _recoveredOnce = NO;
    if (device) {
        NSString *name = device.nameOrAddress;
        [self noteText:^{ return [NSString stringWithFormat:AppText(@"%@ selected. Ready to connect."),name]; }];
    } else [self note:@"Choose a paired device."];
}
- (void)disconnect {
    if (_control || _interrupt)
        os_log(OS_LOG_DEFAULT, "TabRelay HID closing channels: controlOpen=%d inputOpen=%d", _controlOpen, _interruptOpen);
    [_timeout invalidate]; _timeout = nil;
    [_resetListener unregister]; _resetListener = nil;
    _canRecoverStaleConnection = NO; _waitingForBaseband = NO;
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
    [self disconnect]; [self note:@"Connection cancelled. You can reconnect at any time."];
}
- (void)endSession {
    [self stop]; [self note:@"Keyboard disconnected. Click Connect to reconnect."];
}
- (void)armTimeout {
    [_timeout invalidate];
    _timeout = [NSTimer scheduledTimerWithTimeInterval:_canRecoverStaleConnection ? 5 : 18 repeats:NO block:^(NSTimer *timer) {
        // The host is here but never opened the HID channels. Recover a stale ACL once; after
        // that the only explanation left is an SDP cache without our keyboard service.
        BOOL waiting = self->_target.isPaired && self->_target.isConnected && !self->_controlOpen && !self->_interruptOpen;
        if (self->_canRecoverStaleConnection && !self->_recoveredOnce && waiting) {
            [self recoverStaleConnection];
            return;
        }
        NSString *transport = self->_target.isConnected ? @"Bluetooth is connected" : @"Bluetooth is disconnected";
        NSString *missing = self->_controlOpen ? @"input channel" : @"control channel";
        [self disconnect];
        if (waiting) {
            [self note:@"The device is paired without a keyboard service. Unpair it on the device, then pair again from TabRelay."];
            return;
        }
        [self noteText:^{ return [NSString stringWithFormat:AppText(@"%@. The keyboard %@ is unavailable. Select your Mac in the device’s Bluetooth settings and try again."),AppText(transport),AppText(missing)]; }];
    }];
}
- (void)recoverStaleConnection {
    _recoveredOnce = YES;
    [self disconnect];
    // A previously connected ACL can outlive this process's HID callbacks. Reconnect only
    // this peer, once per user request, and wait for macOS to report the old ACL down.
    _resetListener = [_target registerForDisconnectNotification:self selector:@selector(basebandClosed:device:)];
    if (!_resetListener) {
        [self note:@"Could not refresh the Bluetooth connection."];
        return;
    }
    [self note:@"Reconnecting the paired device…"];
    [self armTimeout];
    IOReturn result = [_target closeConnection];
    os_log(OS_LOG_DEFAULT, "TabRelay HID refreshing target connection: result=0x%x", result);
    if (_resetListener && !_target.isConnected) [self basebandClosed:_resetListener device:_target];
    else if (_resetListener && result) {
        [self disconnect];
        [self noteFailure:@"Could not refresh the Bluetooth connection." code:result];
    }
}
- (void)basebandClosed:(IOBluetoothUserNotification *)notification device:(IOBluetoothDevice *)device {
    if (!notification || notification != _resetListener || ![device.addressString isEqual:_target.addressString]) return;
    [_resetListener unregister]; _resetListener = nil;
    if (!_record || !_target.isPaired || self.ready) { [_timeout invalidate]; _timeout = nil; return; }
    [self armTimeout];
    if (!_control) [self openControlWhenConnected];
}
- (void)openControlWhenConnected {
    if (_target.isConnected) { [self openPSM:ControlPSM]; return; }
    // Begin L2CAP only after the baseband delegate reports that this process is connected.
    // Letting the L2CAP open implicitly bring up the radio link can lose its completion.
    _waitingForBaseband = YES;
    IOReturn result = [_target openConnection:self];
    if (result && _waitingForBaseband) [self connectionComplete:_target status:result];
}
- (void)connectionComplete:(IOBluetoothDevice *)device status:(IOReturn)result {
    if (!_waitingForBaseband || ![device.addressString isEqual:_target.addressString]) return;
    _waitingForBaseband = NO;
    if (_control || (_interrupt && result)) return;
    if (result || !_target.isPaired) {
        [self disconnect];
        [self noteFailure:@"Could not refresh the Bluetooth connection." code:result ?: kIOReturnNotPermitted];
        return;
    }
    [self armTimeout];
    [self openPSM:ControlPSM];
}
- (void)connect {
    if (self.ready || !_record || _resetListener || _waitingForBaseband) return;
    if (!_target.isPaired) { [self note:@"Pair the device in Bluetooth settings, then refresh and select it."]; return; }
    if (!_control) {
        _canRecoverStaleConnection = !_interrupt && _target.isConnected;
        [self armTimeout]; [self note:@"Opening the control channel…"]; [self openControlWhenConnected];
    } else if (_controlOpen && !_interrupt) {
        [self armTimeout]; [self openPSM:InterruptPSM];
    }
}
- (void)openPSM:(BluetoothL2CAPPSM)psm {
    IOBluetoothL2CAPChannel *channel = nil;
    _openingPSM = psm;
    IOReturn err = [_target openL2CAPChannelAsync:&channel withPSM:psm delegate:self];
    _openingPSM = 0;
    IOBluetoothL2CAPChannel *current = psm == ControlPSM ? _control : _interrupt;
    if (err || !channel) {
        // An incoming connection can win while the outgoing request is inside IOBluetooth.
        if (current && (psm == ControlPSM ? _controlOpen : _interruptOpen)) return;
        BOOL idle = !_controlOpen && !_interruptOpen;
        [self disconnect];
        if (_target.isPaired && _target.isConnected && idle) {
            // A connected host that refuses our dial has to dial us instead, which it only does
            // when its SDP cache lists the keyboard service.
            [self note:@"The device is paired without a keyboard service. Unpair it on the device, then pair again from TabRelay."];
            return;
        }
        [self noteFailure:@"The device declined the HID connection" code:err]; return;
    }
    if (current && !sameChannel(current, channel)) {
        [channel setDelegate:nil]; [channel closeChannel]; return;
    }
    if (psm == ControlPSM) _control = channel; else _interrupt = channel;
}
- (void)incoming:(IOBluetoothUserNotification *)notification channel:(IOBluetoothL2CAPChannel *)channel {
    BOOL selected = [channel.device.addressString isEqual:_target.addressString];
    BOOL paired = selected ? _target.isPaired : channel.device.isPaired;
    os_log(OS_LOG_DEFAULT, "TabRelay HID incoming psm=%u selected=%d paired=%d published=%d",
           (unsigned)channel.PSM, selected, paired, _record != nil);
    if (!_record || !paired || (channel.PSM != ControlPSM && channel.PSM != InterruptPSM)) return;
    if (!selected) {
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
    IOReturn result = [channel setDelegate:self];
    os_log(OS_LOG_DEFAULT, "TabRelay HID incoming delegate psm=%u result=0x%x", (unsigned)channel.PSM, result);
    if (result != kIOReturnSuccess) {
        [self disconnect]; [self note:@"Could not accept the HID channel. Reconnect the device."]; return;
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
    if (err) { [self disconnect]; [self noteFailure:@"The device did not open the HID channel" code:err]; return; }
    if (sameChannel(channel, _control)) _controlOpen = YES; else _interruptOpen = YES;
    if (sameChannel(channel, _control) && !channel.isIncoming && !_interrupt) [self openPSM:InterruptPSM];
    if (_control || _interrupt) [self updateChannels];
}
- (void)updateChannels {
    _canRecoverStaleConnection = NO;
    if (self.ready) {
        _waitingForBaseband = NO; _recoveredOnce = NO;
        [_resetListener unregister]; _resetListener = nil;
        [_timeout invalidate]; _timeout = nil;
        NSString *name = _target.nameOrAddress;
        [self noteText:^{ return [NSString stringWithFormat:AppText(@"Keyboard connected to %@."),name]; }];
    } else {
        [self armTimeout];
        [self note:_controlOpen ? @"Control channel connected. Waiting for input…" : @"Input channel connected. Waiting for control…"];
    }
}
- (void)l2capChannelClosed:(IOBluetoothL2CAPChannel *)channel {
    if (!sameChannel(channel, _interrupt) && !sameChannel(channel, _control)) return;
    [self disconnect]; [self note:@"Device disconnected. Input returned to your Mac."];
}
- (BOOL)write:(NSData *)data to:(IOBluetoothL2CAPChannel *)channel {
    if (!channel) return NO;
    IOReturn result = [channel writeSync:(void *)data.bytes length:(UInt16)data.length];
    if (!result) return YES;
    [self disconnect]; [self noteFailure:@"Bluetooth write failed. Input returned to your Mac" code:result]; return NO;
}
- (BOOL)sendReport:(NSData *)report {
    if (!self.ready || report.length != 8) return NO;
    if (![self write:packet(0xa1, packet(1, report)) to:_interrupt]) return NO;
    _lastReport = [report copy]; return YES;
}
- (NSData *)pointerPacket:(NSData *)report {
    if (report.length == 7 && self.wideMouseReports) return packet(0xa1, packet(3,report));
    if (report.length != 5 || self.wideMouseReports) return nil;
    NSData *body = _protocolMode == 0 ? [report subdataWithRange:NSMakeRange(0,3)] : report;
    return packet(0xa1, packet(2,body));
}
- (BOOL)tryPointerMotion:(NSData *)report {
    // Both channels already belong to the selected, paired host. Keep pairing lookups off the motion path.
    if (!_interruptOpen || !_controlOpen || !_target) return NO;
    if (_waitingForQueue) return NO;
    NSUInteger slot = 0;
    while (slot < MotionSlots && _motionPackets[slot]) slot++;
    if (slot == MotionSlots) return NO;
    NSData *data = [self pointerPacket:report];
    if (!data) return NO;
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
    [self disconnect]; [self noteFailure:@"Pointer transfer interrupted" code:result]; return NO;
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
    if (status) { [self disconnect]; [self noteFailure:@"Pointer transfer interrupted" code:status]; return; }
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
    if (!self.ready) return NO;
    NSData *data = [self pointerPacket:report];
    if (!data || ![self write:data to:_interrupt]) return NO;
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
            if (arg == 5) { [self disconnect]; [self note:@"The device disconnected the keyboard."]; }
            return;
        case 4: { // GET_REPORT, with optional little-endian buffer size
            uint8_t type = arg & 3;
            if (length != ((arg & 8) ? 4u : 2u) || (p[1] != 1 && p[1] != (self.wideMouseReports ? 3 : 2))) { reply = packet(2, nil); break; }
            if (type != 1 && type != 2) { reply = packet(3, nil); break; }
            NSData *body;
            if (p[1] != 1) {
                if (type != 1) { reply = packet(3,nil); break; }
                body = p[1] == 3 ? WidePointerReport(_pointerButtons,0,0,0,0) : PointerReport(_pointerButtons,0,0,0,0);
                if (_protocolMode == 0) body = [body subdataWithRange:NSMakeRange(0,3)];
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
