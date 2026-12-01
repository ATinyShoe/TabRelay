#import <IOBluetooth/IOBluetooth.h>
#import "../App/Sources/Keyboard.h"
#import "../App/Sources/DeviceLink.h"

// These tests run locally without connecting to a device.
static void check(BOOL ok, NSString *message) {
    if (!ok) { fprintf(stderr,"FAIL: %s\n", message.UTF8String); exit(1); }
}
static BOOL matches(NSData *report, const uint8_t expected[8]) {
    return report.length == 8 && memcmp(report.bytes, expected, 8) == 0;
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--probe-service")) {
            DeviceLink *link = [DeviceLink new];
            BOOL ok = [link publish]; puts(link.status.UTF8String); [link stop]; return ok ? 0 : 2;
        }
        Keyboard *k = [Keyboard new];
        [k setKey:0 pressed:YES]; [k setKey:0 pressed:YES];
        check(matches(k.report, (uint8_t[8]){0,0,4}), @"A and duplicate key-down");
        k.modifiers = 2; [k setKey:123 pressed:YES];
        check(matches(k.report, (uint8_t[8]){2,0,4,80}), @"Shift+A+Left");
        [k setKey:0 pressed:NO];
        check(matches(k.report, (uint8_t[8]){2,0,80}), @"release only A");
        [k reset];
        for (int i=0;i<7;i++) [k setKey:i pressed:YES];
        check(matches(k.report,(uint8_t[8]){0,0,1,1,1,1,1,1}), @"rollover");
        [k setKey:6 pressed:NO];
        check(!matches(k.report,(uint8_t[8]){0,0,1,1,1,1,1,1}), @"recover from rollover");
        [k reset]; [k setKey:500 pressed:YES];
        check(matches(k.report,(uint8_t[8]){0}), @"release all and ignore unknown keys");

        NSDictionary *dict = KeyboardServiceDictionary();
        // withServiceDictionary: expects decoded attributes, whereas the publish API takes plist keys.
        NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
        for (NSString *key in dict) {
            NSNumber *attributeID = @(strtoul(key.UTF8String, NULL, 16));
            IOBluetoothSDPDataElement *element = [IOBluetoothSDPDataElement withElementValue:dict[key]];
            check(element != nil, key);
            attributes[attributeID] = element;
        }
        IOBluetoothSDPServiceRecord *r = [IOBluetoothSDPServiceRecord withServiceDictionary:attributes device:nil];
        BluetoothL2CAPPSM psm = 0;
        check(r && ![r getL2CAPPSM:&psm] && psm == 0x11, @"control PSM");
        IOBluetoothSDPDataElement *protocolList = [r getAttributeDataElement:0x000d].getArrayValue.firstObject;
        IOBluetoothSDPDataElement *transport = protocolList.getArrayValue.firstObject;
        check([transport.getArrayValue[1] getNumberValue].intValue == 0x13, @"interrupt PSM");
        IOBluetoothSDPDataElement *descList = [r getAttributeDataElement:0x0206].getArrayValue.firstObject;
        check(descList.getArrayValue.count == 2, @"HID descriptor list");
        IOBluetoothSDPDataElement *raw = descList.getArrayValue[1];
        NSData *map = dict[@"0206"][0][1][@"DataElementValue"];
        check(raw.getTypeDescriptor == 4 && raw.getSize == map.length && map.length >= 60, @"binary descriptor type and size");
        check([((IOBluetoothSDPDataElement *)[r getAttributeDataElement:0x020e]).getNumberValue boolValue], @"boot keyboard");
        DeviceLink *link = [DeviceLink new];
        check(!link.ready && ![link sendReport:k.report], @"never send without a selected, connected device");
        puts("PASS: key mapping, modifiers, release, rollover, SDP record, report descriptor, disconnected input");
    }
    return 0;
}
