#import "KeyMapping.h"
#import <Carbon/Carbon.h>

static NSDictionary *keyNames(void) {
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{
            @0:@"A",@1:@"S",@2:@"D",@3:@"F",@4:@"H",@5:@"G",@6:@"Z",@7:@"X",@8:@"C",@9:@"V",
            @10:@"§",@11:@"B",@12:@"Q",@13:@"W",@14:@"E",@15:@"R",@16:@"Y",@17:@"T",@18:@"1",@19:@"2",
            @20:@"3",@21:@"4",@22:@"6",@23:@"5",@24:@"=",@25:@"9",@26:@"7",@27:@"-",@28:@"8",@29:@"0",
            @30:@"]",@31:@"O",@32:@"U",@33:@"[",@34:@"I",@35:@"P",@36:@"Enter",@37:@"L",@38:@"J",@39:@"'",
            @40:@"K",@41:@";",@42:@"\\",@43:@",",@44:@"/",@45:@"N",@46:@"M",@47:@".",@48:@"Tab",@49:@"Space",
            @50:@"`",@51:@"Backspace",@53:@"Esc",@96:@"F5",@97:@"F6",@98:@"F7",@99:@"F3",@100:@"F8",
            @101:@"F9",@103:@"F11",@109:@"F10",@111:@"F12",@114:@"Insert",@115:@"Home",@116:@"Page Up",
            @117:@"Delete",@118:@"F4",@119:@"End",@120:@"F2",@121:@"Page Down",@122:@"F1",@123:@"←",@124:@"→",@125:@"↓",@126:@"↑"
        };
    });
    return names;
}
NSArray<NSNumber *> *MappingKeyCodes(void) {
    return [keyNames() keysSortedByValueUsingSelector:@selector(localizedStandardCompare:)];
}
NSString *MappingKeyLabel(NSInteger code) { return keyNames()[@(code)]; }
NSString *MappingChordLabel(NSInteger code, uint8_t mods, BOOL target) {
    NSMutableString *label = [NSMutableString string];
    if (mods & 1) [label appendString:target ? @"Ctrl + " : @"⌃"];
    if (mods & 4) [label appendString:target ? @"Alt + " : @"⌥"];
    if (mods & 2) [label appendString:target ? @"Shift + " : @"⇧"];
    if (mods & 8) [label appendString:target ? @"Meta + " : @"⌘"];
    [label appendString:MappingKeyLabel(code)]; return label;
}

@implementation KeyMapping
+ (instancetype)fromSettings:(id)value {
    if (![value isKindOfClass:NSDictionary.class]) return nil;
    for (NSString *key in @[@"source", @"sourceMods", @"target", @"targetMods"]) {
        if (![value[key] isKindOfClass:NSNumber.class]) return nil;
    }
    NSInteger source = [value[@"source"] integerValue], target = [value[@"target"] integerValue];
    NSInteger from = [value[@"sourceMods"] integerValue], to = [value[@"targetMods"] integerValue];
    if (!MappingKeyLabel(source) || !MappingKeyLabel(target) || source == kVK_Escape ||
        from < 0 || from > 15 || to < 0 || to > 15) return nil;
    KeyMapping *rule = [self new]; rule->_source = source; rule->_target = target;
    rule->_sourceMods = from; rule->_targetMods = to;
    return rule;
}
- (NSDictionary *)settings {
    return @{@"source":@(_source), @"sourceMods":@(_sourceMods), @"target":@(_target), @"targetMods":@(_targetMods)};
}
@end

@implementation MappedKeyboard {
    NSMutableIndexSet *_pressed;
    BOOL _backHeld;
    DeviceLanguageShortcut _heldLanguageShortcut;
    NSMutableDictionary<NSNumber *,KeyMapping *> *_matched;
}
- (instancetype)init {
    if ((self = [super init])) {
        _pressed = [NSMutableIndexSet indexSet];
        _matched = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)setKey:(unsigned short)code pressed:(BOOL)pressed {
    if (!pressed) {
        if (code == kVK_Escape) _backHeld = NO;
        if (code == kVK_Space) _heldLanguageShortcut = DeviceLanguageUnchanged;
        [_pressed removeIndex:code]; [_matched removeObjectForKey:@(code)]; return; }
    if ([_pressed containsIndex:code]) return;
    [_pressed addIndex:code];
    NSUInteger mask = (_physicalModifiers | (_physicalModifiers >> 4)) & 15;
    // Android Back is Meta+Escape even when editing shortcuts translate Command to Ctrl.
    if (code == kVK_Escape) _backHeld = mask == 8 || (mask == 0 && _escapeAsBack);
    for (KeyMapping *rule in _rules) {
        if (rule.source == code && rule.sourceMods == mask) { _matched[@(code)] = rule; break; }
    }
    if (code == kVK_Space && mask == 4 && !_matched[@(code)]) _heldLanguageShortcut = _languageShortcut;
}
- (NSData *)report {
    // Keep the selected target until the physical key is released, even if modifiers change first.
    // Rebuilding also keeps a shared target down until its last source is released.
    [super reset];
    uint8_t consumed = _backHeld ? 8 : 0, added = _backHeld ? 8 : 0;
    if (_heldLanguageShortcut != DeviceLanguageUnchanged) {
        consumed |= 4;
        added |= _heldLanguageShortcut == DeviceLanguageControlSpace ? 1 : 2;
    }
    for (NSUInteger key = _pressed.firstIndex; key != NSNotFound; key = [_pressed indexGreaterThanIndex:key]) {
        if (key == kVK_Space && _heldLanguageShortcut == DeviceLanguageShift) continue;
        KeyMapping *rule = _matched[@(key)];
        if (rule) { consumed |= rule.sourceMods; added |= rule.targetMods; }
        [super setKey:rule ? rule.target : (unsigned short)key pressed:YES];
    }
    uint8_t remaining = _physicalModifiers & ~(consumed | (consumed << 4));
    super.modifiers = DeviceModifiers(remaining, _commandAsControl) | added;
    return [super report];
}
- (void)reset {
    _heldLanguageShortcut = DeviceLanguageUnchanged;
    _backHeld = NO; [_pressed removeAllIndexes]; [_matched removeAllObjects]; _physicalModifiers = 0; [super reset];
}
@end
