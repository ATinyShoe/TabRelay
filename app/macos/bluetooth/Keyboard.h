#import <Foundation/Foundation.h>

// Standard 8-byte boot-keyboard report; usages are physical key positions.
@interface Keyboard : NSObject
@property(nonatomic) uint8_t modifiers;
- (void)setKey:(unsigned short)macCode pressed:(BOOL)pressed;
- (void)reset;
- (NSData *)report;
@end
NSDictionary *KeyboardServiceDictionary(BOOL legacyMouse);
uint8_t DeviceModifiers(uint8_t physical, BOOL commandAsControl);
NSData *PointerReport(uint8_t buttons, int dx, int dy, int wheel, int pan);
NSData *WidePointerReport(uint8_t buttons, int dx, int dy, int wheel, int pan);
