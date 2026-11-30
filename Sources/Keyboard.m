#import "Keyboard.h"

// Indexed by Apple's virtual key code. Zero marks unsupported positions.
static const uint8_t usage[128] = {
    [0]=4, [1]=22, [2]=7, [3]=9, [4]=11, [5]=10, [6]=29, [7]=27,
    [8]=6, [9]=25, [10]=100, [11]=5, [12]=20, [13]=26, [14]=8, [15]=21,
    [16]=28, [17]=23, [18]=30, [19]=31, [20]=32, [21]=33, [22]=35, [23]=34,
    [24]=46, [25]=38, [26]=36, [27]=45, [28]=37, [29]=39, [30]=48, [31]=18,
    [32]=24, [33]=47, [34]=12, [35]=19, [36]=40, [37]=15, [38]=13, [39]=52,
    [40]=14, [41]=51, [42]=49, [43]=54, [44]=56, [45]=17, [46]=16, [47]=55,
    [48]=43, [49]=44, [50]=53, [51]=42, [53]=41, [57]=57, [65]=99, [67]=85, [69]=87,
    [71]=83, [75]=84, [76]=88, [78]=86, [81]=103, [82]=98, [83]=89,
    [84]=90, [85]=91, [86]=92, [87]=93, [88]=94, [89]=95, [91]=96, [92]=97,
    [96]=62, [97]=63, [98]=64, [99]=60, [100]=65, [101]=66, [103]=68, [109]=67,
    [111]=69, [114]=73, [115]=74, [116]=75, [117]=76, [118]=61, [119]=77,
    [120]=59, [121]=78, [122]=58, [123]=80, [124]=79, [125]=81, [126]=82
};

@implementation Keyboard {
    NSMutableIndexSet *_held;
}
- (instancetype)init {
    if ((self = [super init])) _held = [NSMutableIndexSet indexSet];
    return self;
}
- (void)setKey:(unsigned short)code pressed:(BOOL)pressed {
    if (code >= sizeof(usage) || !usage[code]) return;
    if (pressed) [_held addIndex:usage[code]];
    else [_held removeIndex:usage[code]];
}
- (void)reset { [_held removeAllIndexes]; _modifiers = 0; }
- (NSData *)report {
    uint8_t bytes[8] = {_modifiers, 0};
    if (_held.count > 6) memset(bytes + 2, 1, 6); // HID ErrorRollOver
    else {
        NSUInteger pos = 2;
        for (NSUInteger i = _held.firstIndex; i != NSNotFound; i = [_held indexGreaterThanIndex:i])
            bytes[pos++] = (uint8_t)i;
    }
    return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}
@end

uint8_t DeviceModifiers(uint8_t physical, BOOL commandAsControl) {
    // In HID, each GUI (Command) bit is three positions above its matching Ctrl bit.
    return commandAsControl ? (physical & ~0x88) | ((physical & 0x88) >> 3) : physical;
}
static int8_t axis(int value) { return (int8_t)MAX(-127, MIN(127,value)); }
NSData *PointerReport(uint8_t buttons, int dx, int dy, int wheel, int pan) {
    const int8_t bytes[] = {(int8_t)(buttons & 7), axis(dx), axis(dy), axis(wheel), axis(pan)};
    return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}
static NSDictionary *unsignedElement(unsigned value, unsigned width) {
    return @{@"DataElementType": @1, @"DataElementSize": @(width), @"DataElementValue": @(value)};
}
static NSDictionary *booleanElement(BOOL value) {
    return @{@"DataElementType": @5, @"DataElementValue": @(value)};
}
static NSData *uuid16(uint16_t value) {
    uint8_t bytes[] = {value >> 8, value & 0xff};
    return [NSData dataWithBytes:bytes length:2];
}
static NSArray *protocols(uint16_t psm) {
    return @[@[uuid16(0x0100), unsignedElement(psm, 2)], @[uuid16(0x0011)]];
}
NSDictionary *KeyboardServiceDictionary(void) {
    static const uint8_t descriptor[] = {
        0x05,0x01, 0x09,0x06, 0xa1,0x01, 0x85,0x01,  // keyboard report ID 1 in both protocols
        0x05,0x07, 0x19,0xe0, 0x29,0xe7, 0x15,0x00, 0x25,0x01,
        0x75,0x01, 0x95,0x08, 0x81,0x02,             // eight modifiers
        0x95,0x01, 0x75,0x08, 0x81,0x01,             // reserved input byte
        0x95,0x05, 0x75,0x01, 0x05,0x08, 0x19,0x01, 0x29,0x05, 0x91,0x02,
        0x95,0x01, 0x75,0x03, 0x91,0x01,             // LED output + padding
        0x95,0x06, 0x75,0x08, 0x15,0x00, 0x25,0x67, 0x05,0x07,
        0x19,0x00, 0x29,0x67, 0x81,0x00, 0xc0,
        0x05,0x01, 0x09,0x02, 0xa1,0x01, 0x85,0x02, // Mouse, report ID 2
        0x09,0x01, 0xa1,0x00, 0x05,0x09, 0x19,0x01, 0x29,0x03,
        0x15,0x00, 0x25,0x01, 0x75,0x01, 0x95,0x03, 0x81,0x02,
        0x75,0x05, 0x95,0x01, 0x81,0x01,             // three buttons, five padding bits
        0x05,0x01, 0x09,0x30, 0x09,0x31, 0x09,0x38, // relative X, Y, wheel
        0x15,0x81, 0x25,0x7f, 0x75,0x08, 0x95,0x03, 0x81,0x06,
        0x05,0x0c, 0x0a,0x38,0x02, 0x95,0x01, 0x81,0x06, 0xc0,0xc0 // horizontal pan
    };
    NSData *map = [NSData dataWithBytes:descriptor length:sizeof(descriptor)];
    // The descriptor is an SDP text string containing *binary* HID descriptor bytes.
    NSDictionary *binaryString = @{@"DataElementType": @4, @"DataElementValue": map};
    return @{
        @"0001": @[uuid16(0x1124)], @"0004": protocols(0x11),
        @"0005": @[uuid16(0x1002)],
        @"0006": @[unsignedElement(0x656e,2), unsignedElement(106,2), unsignedElement(0x100,2)],
        @"0009": @[@[uuid16(0x1124), unsignedElement(0x0101,2)]], @"000d": @[protocols(0x13)],
        @"0100": @"TabRelay", @"0101": @"Bluetooth keyboard and mouse", @"0102": @"TabRelay",
        @"0200": unsignedElement(0x0100,2), @"0201": unsignedElement(0x0111,2),
        @"0202": unsignedElement(0xc0,1), @"0203": unsignedElement(0,1),
        @"0204": booleanElement(YES), @"0205": booleanElement(YES),
        @"0206": @[@[unsignedElement(0x22,1), binaryString]],
        @"0207": @[@[unsignedElement(0x0409,2), unsignedElement(0x0100,2)]],
        @"0208": booleanElement(NO), @"0209": booleanElement(NO),
        @"020a": booleanElement(NO), @"020b": unsignedElement(0x0100,2),
        @"020c": unsignedElement(0x0c80,2), @"020d": booleanElement(YES),
        @"020e": booleanElement(YES)
    };
}
