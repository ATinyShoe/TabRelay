#import <Foundation/Foundation.h>
#import "Keyboard.h"

// Modifier bits use the order Ctrl, Shift, Option/Alt, Command/Meta.
NSArray<NSNumber *> *MappingKeyCodes(void);
NSString *MappingKeyLabel(NSInteger code);
NSString *MappingChordLabel(NSInteger code, uint8_t modifiers, BOOL target);

@interface KeyMapping : NSObject
@property(nonatomic,readonly) unsigned short source, target;
@property(nonatomic,readonly) uint8_t sourceMods, targetMods;
@property(nonatomic,readonly) NSDictionary *settings;
+ (instancetype)fromSettings:(id)value;
@end

typedef NS_ENUM(NSInteger, DeviceLanguageShortcut) {
    DeviceLanguageUnchanged, DeviceLanguageControlSpace, DeviceLanguageShiftSpace, DeviceLanguageShift
};

@interface MappedKeyboard : Keyboard
@property(nonatomic,copy) NSArray<KeyMapping *> *rules;
@property(nonatomic) uint8_t physicalModifiers;
@property(nonatomic) BOOL commandAsControl, escapeAsBack;
@property(nonatomic) DeviceLanguageShortcut languageShortcut;
@end
