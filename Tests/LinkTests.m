#import "bluetooth/DeviceLink.h"
#import "bluetooth/Keyboard.h"
#import "AppLanguage.h"

// Exercise the actual HIDP handlers without radio hardware.
@interface DeviceLink (TestCallbacks)
- (void)l2capChannelOpenComplete:(IOBluetoothL2CAPChannel *)channel status:(IOReturn)error;
- (void)l2capChannelClosed:(IOBluetoothL2CAPChannel *)channel;
- (void)l2capChannelWriteComplete:(IOBluetoothL2CAPChannel *)ch refcon:(void *)ref status:(IOReturn)err;
- (void)l2capChannelQueueSpaceAvailable:(IOBluetoothL2CAPChannel *)channel;
- (void)incoming:(id)notification channel:(IOBluetoothL2CAPChannel *)channel;
- (void)l2capChannelData:(IOBluetoothL2CAPChannel *)channel data:(void *)data length:(size_t)length;
@end
@interface TestDevice : NSObject
@property(nonatomic,copy) NSString *addressString;
@property(nonatomic) BOOL unpaired;
@property(nonatomic,getter=isConnected) BOOL connected;
@property(nonatomic) NSUInteger resets;
@property(nonatomic) NSUInteger opens;
@property(nonatomic) BluetoothL2CAPPSM lastPSM;
@property(nonatomic,weak) id basebandDelegate;
@property(nonatomic,strong) id pendingChannel;
@property(nonatomic,copy) void (^duringOpen)(void);
@end
@implementation TestDevice
- (BOOL)isPaired { return !self.unpaired; }
- (NSString *)nameOrAddress { return @"Test tablet"; }
- (id)registerForDisconnectNotification:(id)observer selector:(SEL)selector { return self; }
- (void)unregister {}
- (IOReturn)closeConnection { self.resets++; self.connected = NO; return kIOReturnSuccess; }
- (IOReturn)openConnection:(id)delegate { self.basebandDelegate = delegate; return kIOReturnSuccess; }
- (IOReturn)openL2CAPChannelAsync:(IOBluetoothL2CAPChannel **)outChannel withPSM:(BluetoothL2CAPPSM)psm delegate:(id)delegate {
    self.opens++; self.lastPSM = psm;
    if (self.duringOpen) self.duringOpen();
    *outChannel = self.pendingChannel;
    return *outChannel ? kIOReturnSuccess : kIOReturnBusy;
}
@end
@interface TestChannel : NSObject
@property(nonatomic,strong) TestDevice *device;
@property(nonatomic) NSUInteger PSM;
@property(nonatomic) NSUInteger objectID;
@property(nonatomic) BOOL closed;
@property(nonatomic) void *writeToken;
@property(nonatomic) IOReturn asyncResult;
@property(nonatomic,strong) NSData *lastPacket;
@end
@implementation TestChannel
- (BOOL)isIncoming { return NO; }
- (IOReturn)writeAsync:(void *)data length:(UInt16)size refcon:(void *)ref {
    if (_asyncResult) return _asyncResult;
    self.writeToken = ref; self.lastPacket = [NSData dataWithBytes:data length:size]; return 0;
}
- (IOReturn)setDelegate:(id)value { return 0; }
- (IOReturn)closeChannel { _closed = YES; return 0; }
- (IOReturn)writeSync:(void *)data length:(UInt16)size { _lastPacket = [NSData dataWithBytes:data length:size]; return 0; }
@end
static void expect(BOOL ok, NSString *msg) {
    if (!ok) { fprintf(stderr,"FAIL: %s\n",msg.UTF8String); exit(1); }
}
static TestChannel *channel(TestDevice *device, int psm, int ident) {
    TestChannel *c = [TestChannel new]; c.device = device; c.PSM = psm; c.objectID = ident; return c;
}
static BOOL bytes(NSData *data, const uint8_t *expected, size_t size) {
    return data.length == size && memcmp(data.bytes,expected,size) == 0;
}
static void testChannelRetry(void) {
    DeviceLink *link = [DeviceLink new];
    [link setValue:[NSObject new] forKey:@"record"];
    TestDevice *tablet = [TestDevice new]; tablet.addressString = @"paired";
    [link selectTarget:(id)tablet];
    TestChannel *failed = channel(tablet,0x11,10), *control = channel(tablet,0x11,11);
    TestChannel *input = channel(tablet,0x13,12);
    tablet.pendingChannel = failed; [link connect];
    tablet.connected = YES;
    [tablet.basebandDelegate connectionComplete:(id)tablet status:0];
    NSTimer *originalDeadline = [link valueForKey:@"requestTimer"];
    [link l2capChannelOpenComplete:(id)failed status:kIOReturnError];
    NSTimer *retry = [link valueForKey:@"channelRetry"];
    expect(failed.closed && retry.valid && link.connecting && tablet.resets == 0, @"a failed HID open keeps the paired link and user request");
    tablet.pendingChannel = control; [retry fire];
    for (int i=0; i<136; i++) [link l2capChannelOpenComplete:(id)failed status:kIOReturnError];
    [link l2capChannelOpenComplete:(id)failed status:0]; [link l2capChannelClosed:(id)failed];
    expect(tablet.opens == 2 && tablet.lastPSM == 0x11 && !control.closed && ![link valueForKey:@"channelRetry"], @"late callbacks cannot open input or abort the new attempt");
    tablet.pendingChannel = nil; // The input open now fails synchronously.
    [link l2capChannelOpenComplete:(id)control status:0];
    expect(tablet.lastPSM == 0x13 && link.connecting && !control.closed && originalDeadline == [link valueForKey:@"requestTimer"],
           @"an input failure preserves the working control channel and original deadline");
    tablet.pendingChannel = input; [[link valueForKey:@"channelRetry"] fire];
    expect(tablet.lastPSM == 0x13, @"only the missing input channel is reopened");
    [link l2capChannelOpenComplete:(id)input status:0];
    expect(link.ready && !originalDeadline.valid && ![link valueForKey:@"channelRetry"], @"one click reaches ready after both failed opens");
    [link disconnect];

    tablet.pendingChannel = nil; [link connect];
    retry = [link valueForKey:@"channelRetry"];
    [link incoming:nil channel:(id)channel(tablet,0x11,13)];
    [link incoming:nil channel:(id)channel(tablet,0x13,14)];
    NSUInteger opens = tablet.opens; [retry fire];
    expect(link.ready && !retry.valid && tablet.opens == opens, @"incoming connections win during backoff");
    [link disconnect];

    [link connect]; retry = [link valueForKey:@"channelRetry"];
    opens = tablet.opens; [link cancelConnection]; [retry fire];
    expect(!link.connecting && !retry.valid && tablet.opens == opens, @"cancel stops scheduled work");
    [link connect]; retry = [link valueForKey:@"channelRetry"];
    TestDevice *other = [TestDevice new]; other.addressString = @"other";
    [link selectTarget:(id)other]; [retry fire];
    expect(!link.connecting && !retry.valid && other.opens == 0, @"switching devices cancels the old retry");
    [link selectTarget:(id)tablet];

    opens = tablet.opens;
    [link connect]; originalDeadline = [link valueForKey:@"requestTimer"];
    for (int i=0; i<3; i++) {
        retry = [link valueForKey:@"channelRetry"];
        expect(retry.valid, @"transient failure schedules a bounded retry"); [retry fire];
    }
    expect(tablet.opens == opens+4 && ![link valueForKey:@"channelRetry"] && link.connecting, @"after three retries wait for the peer");
    [originalDeadline fire];
    expect(!link.ready && !link.connecting && tablet.opens == opens+4, @"hard deadline ends the original request");
    puts("PASS: recover control and input without re-pairing, late callbacks, incoming takeover, cancellation and retry limit");
}
int main(void) {
    @autoreleasepool {
        testChannelRetry();
        DeviceLink *link = [DeviceLink new];
        [link setValue:[NSObject new] forKey:@"record"]; // stand-in for a published SDP record
        TestDevice *tablet = [TestDevice new]; tablet.addressString = @"Test";
        TestChannel *ctl = channel(tablet,0x11,1), *input = channel(tablet,0x13,2);
        [link incoming:nil channel:(id)ctl]; expect(!link.target, @"unselected host ignored");
        link.acceptNewPair = ^BOOL(IOBluetoothDevice *d){ return d == (id)tablet; };
        [link incoming:nil channel:(id)ctl]; expect(link.target == (id)tablet && !link.ready, @"new paired host accepted, only control ready");
        TestChannel *pending = channel(tablet,0x13,3);
        [link setValue:pending forKey:@"interrupt"];
        [link incoming:nil channel:(id)input]; expect(pending.closed && link.ready, @"incoming input wins over pending outgoing channel");
        Keyboard *kb = [Keyboard new]; kb.modifiers = DeviceModifiers(8,YES); [kb setKey:8 pressed:YES];
        expect([link sendReport:kb.report] && bytes(input.lastPacket,(uint8_t[]){0xa1,1,1,0,6,0,0,0,0,0},10), @"Command+C emits left Ctrl+C");
        [kb reset]; kb.modifiers = DeviceModifiers(0x80,YES); [kb setKey:0 pressed:YES];
        expect([link sendReport:kb.report] && bytes(input.lastPacket,(uint8_t[]){0xa1,1,16,0,4,0,0,0,0,0},10), @"right Command+A emits right Ctrl+A");
        expect(DeviceModifiers(0xff,YES)==0x77 && DeviceModifiers(0x88,NO)==0x88, @"both sides and native mapping");
        NSData *mouse = WidePointerReport(1,300,-200,2,-3);
        const uint8_t wide[] = {0xa1,3,1,0x2c,0x01,0x38,0xff,2,253};
        expect(link.wideMouseReports && [link sendPointer:mouse] && bytes(input.lastPacket,wide,sizeof(wide)), @"wide XY, buttons, wheel and pan");
        __block int wakeups = 0;
        link.motionWritable = ^{ wakeups++; };
        input.asyncResult = kIOReturnBusy;
        expect(![link tryPointerMotion:mouse] && link.ready, @"busy first write preserves both channels");
        [link l2capChannelQueueSpaceAvailable:(id)pending];
        expect(wakeups == 0, @"unrelated queue callback ignored");
        [link l2capChannelQueueSpaceAvailable:(id)input];
        expect(wakeups == 1, @"space notification retries even without any in-flight writes");
        input.asyncResult = kIOReturnNoResources;
        expect(![link tryPointerMotion:mouse] && link.ready, @"transient exhaustion keeps connection");
        NSTimer *retry = [link valueForKey:@"queueRetry"]; [retry fire];
        expect(wakeups == 2 && ![link valueForKey:@"queueRetry"], @"timer wakes writer if radio sends no notification");
        input.asyncResult = kIOReturnSuccess;
        expect([link tryPointerMotion:mouse] && input.writeToken, @"first motion starts immediately");
        expect(bytes(input.lastPacket,wide,sizeof(wide)), @"async movement matches wide descriptor");
        void *first = input.writeToken;
        expect([link tryPointerMotion:mouse] && input.writeToken != first, @"preserve the next move while the first is in flight");
        void *second = input.writeToken;
        expect(![link tryPointerMotion:mouse], @"cap backlog at two reports");
        [link l2capChannelWriteComplete:(id)input refcon:input.writeToken status:0];
        expect([link tryPointerMotion:mouse], @"next motion accepted upon completion");
        [link l2capChannelWriteComplete:(id)input refcon:second status:0];
        expect(![link tryPointerMotion:mouse], @"ignore stale completion after slot reuse");
        [link l2capChannelWriteComplete:(id)input refcon:first status:0];
        expect([link tryPointerMotion:mouse], @"release the matching slot for out-of-order callbacks");
        [kb reset]; [kb setKey:53 pressed:YES];
        expect([link sendReport:kb.report] && bytes(input.lastPacket,(uint8_t[]){0xa1,1,0,0,41,0,0,0,0,0},10), @"Escape reaches peer as HID usage 41");
        uint8_t getMouse[] = {0x41,3};
        [link l2capChannelData:(id)ctl data:getMouse length:2];
        expect(bytes(ctl.lastPacket,(uint8_t[]){0xa1,3,1,0,0,0,0,0,0},9), @"GET_REPORT mouse does not repeat movement");
        NSData *legacy = PointerReport(1,200,-200,2,-3);
        link.legacyMouseReports = YES;
        expect(!link.wideMouseReports && [link sendPointer:legacy] && bytes(input.lastPacket,(uint8_t[]){0xa1,2,1,127,129,2,253},7), @"legacy report matches cached descriptor");
        link.legacyMouseReports = NO;
        uint8_t boot = 0x70;
        [link l2capChannelData:(id)ctl data:&boot length:1];
        expect(!link.wideMouseReports && [link sendPointer:legacy] && bytes(input.lastPacket,(uint8_t[]){0xa1,2,1,127,129},5), @"boot mouse wire format");
        [link disconnect]; expect(!link.ready && ![link sendPointer:mouse], @"disconnect stops pointer forwarding");
        TestDevice *incomingPeer = [TestDevice new]; incomingPeer.addressString = tablet.addressString;
        incomingPeer.unpaired = YES; // The callback wrapper can lag the selected paired-device record.
        ctl = channel(incomingPeer,0x11,4); input = channel(incomingPeer,0x13,5);
        tablet.duringOpen = ^{
            [link incoming:nil channel:(id)ctl];
            [link incoming:nil channel:(id)input];
        };
        tablet.connected = YES;
        [link connect];
        expect(link.ready && !ctl.closed && !input.closed, @"a failed outgoing attempt preserves both accepted incoming channels");
        tablet.duringOpen = nil;
        [link disconnect];
        tablet.connected = YES;
        tablet.pendingChannel = channel(tablet,0x11,6);
        [link connect];
        [[link valueForKey:@"timeout"] fire];
        expect(tablet.resets == 1 && link.connecting && tablet.basebandDelegate && ![link valueForKey:@"control"],
               @"recovery waits for a new baseband connection before opening HID");
        tablet.connected = YES;
        [tablet.basebandDelegate connectionComplete:(id)tablet status:0];
        expect([link valueForKey:@"control"] == tablet.pendingChannel, @"baseband completion starts the new control channel");
        [[link valueForKey:@"timeout"] fire];
        expect(tablet.resets == 1 && !link.connecting, @"give up after a single baseband recovery");
        expect([link.status containsString:AppText(@"control channel")], @"timeout identifies the missing channel");
        tablet.connected = NO;
        [link connect];
        [link cancelConnection];
        [tablet.basebandDelegate connectionComplete:(id)tablet status:0];
        expect(!link.connecting, @"a late connection callback cannot undo cancellation");
        tablet.unpaired = YES;
        [link incoming:nil channel:(id)ctl];
        expect(!link.connecting, @"a target that is no longer paired cannot reconnect");
        puts("PASS: paired host selection, simultaneous incoming connection, Cmd editing, mouse buttons, movement, wheel, boot protocol, disconnect");
    }
}
