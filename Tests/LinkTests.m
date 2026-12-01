#import "../App/Sources/DeviceLink.h"
#import "../App/Sources/Keyboard.h"

// Exercise the actual HIDP handlers without radio hardware.
@interface DeviceLink (TestCallbacks)
- (void)l2capChannelWriteComplete:(IOBluetoothL2CAPChannel *)ch refcon:(void *)ref status:(IOReturn)err;
- (void)l2capChannelQueueSpaceAvailable:(IOBluetoothL2CAPChannel *)channel;
- (void)incoming:(id)notification channel:(IOBluetoothL2CAPChannel *)channel;
- (void)l2capChannelData:(IOBluetoothL2CAPChannel *)channel data:(void *)data length:(size_t)length;
@end
@interface TestDevice : NSObject
@property(nonatomic,copy) NSString *addressString;
@end
@implementation TestDevice
- (BOOL)isPaired { return YES; }
- (NSString *)nameOrAddress { return @"Test tablet"; }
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
int main(void) {
    @autoreleasepool {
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
        NSData *mouse = PointerReport(1,200,-200,2,-3);
        expect([link sendPointer:mouse] && bytes(input.lastPacket,(uint8_t[]){0xa1,2,1,127,129,2,253},7), @"report-mode pointer, buttons, wheel and pan");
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
        uint8_t getMouse[] = {0x41,2};
        [link l2capChannelData:(id)ctl data:getMouse length:2];
        expect(bytes(ctl.lastPacket,(uint8_t[]){0xa1,2,1,0,0,0,0},7), @"GET_REPORT mouse does not repeat movement");
        uint8_t boot = 0x70;
        [link l2capChannelData:(id)ctl data:&boot length:1];
        expect([link sendPointer:mouse] && bytes(input.lastPacket,(uint8_t[]){0xa1,2,1,127,129},5), @"boot mouse wire format");
        [link disconnect]; expect(!link.ready && ![link sendPointer:mouse], @"disconnect stops pointer forwarding");
        puts("PASS: paired host selection, simultaneous incoming connection, Cmd editing, mouse buttons, movement, wheel, boot protocol, disconnect");
    }
}
