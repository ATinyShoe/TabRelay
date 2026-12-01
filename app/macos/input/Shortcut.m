#import "Shortcut.h"

static UInt32 carbonModifiers(NSUInteger flags) {
    UInt32 mods = 0;
    if (flags & NSEventModifierFlagCommand) mods |= cmdKey;
    if (flags & NSEventModifierFlagControl) mods |= controlKey;
    if (flags & NSEventModifierFlagOption) mods |= optionKey;
    if (flags & NSEventModifierFlagShift) mods |= shiftKey;
    return mods;
}

@implementation Shortcut {
    NSString *_keyLabel;
}
+ (instancetype)standard {
    return [self fromSettings:@{@"code":@(kVK_ANSI_P), @"modifiers":@(optionKey | cmdKey), @"label":@"P"}];
}
+ (instancetype)loadFromDefaults:(NSUserDefaults *)defaults {
    Shortcut *saved = [self fromSettings:[defaults objectForKey:@"ToggleShortcut"]];
    if (![defaults boolForKey:@"OptionShortcutDefaultMigrated"]) {
        if (saved.code == kVK_ANSI_P && saved.modifiers == (controlKey | cmdKey)) {
            [defaults removeObjectForKey:@"ToggleShortcut"];
            saved = nil;
        }
        [defaults setBool:YES forKey:@"OptionShortcutDefaultMigrated"];
    }
    return saved ?: self.standard;
}
+ (instancetype)fromSettings:(id)settings {
    if (![settings isKindOfClass:NSDictionary.class]) return nil;
    NSNumber *code = settings[@"code"], *mods = settings[@"modifiers"];
    NSString *label = settings[@"label"];
    if (![code isKindOfClass:NSNumber.class] || ![mods isKindOfClass:NSNumber.class] ||
        ![label isKindOfClass:NSString.class] || !label.length || label.length > 12) return nil;
    NSInteger key = code.integerValue, mask = mods.integerValue;
    if (key == kVK_Escape || key < 0 || key > 127 || !(mask & (cmdKey | controlKey | optionKey)) ||
        (mask & ~(cmdKey | controlKey | optionKey | shiftKey))) return nil;
    if (mask == cmdKey && (key == kVK_ANSI_Q || key == kVK_ANSI_W)) return nil;
    Shortcut *shortcut = [self new];
    shortcut->_code = (UInt32)key; shortcut->_modifiers = (UInt32)mask; shortcut->_keyLabel = [label copy];
    return shortcut;
}
+ (instancetype)fromEvent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown) return nil;
    UInt32 mods = carbonModifiers(event.modifierFlags);
    NSString *label = [[event charactersByApplyingModifiers:0] uppercaseString];
    switch (event.keyCode) {
        case kVK_Space: label = @"Space"; break;
        case kVK_LeftArrow: label = @"←"; break;
        case kVK_RightArrow: label = @"→"; break;
        case kVK_UpArrow: label = @"↑"; break;
        case kVK_DownArrow: label = @"↓"; break;
        default: {
            if (!label.length) return nil;
            unichar ch = [label characterAtIndex:0];
            if (ch >= NSF1FunctionKey && ch <= NSF20FunctionKey) label = [NSString stringWithFormat:@"F%d", ch - NSF1FunctionKey + 1];
            else if (ch < 0x21 || (ch >= 0x7f && ch < 0xa0) || (ch >= 0xf700 && ch <= 0xf8ff)) return nil;
        }
    }
    return [self fromSettings:@{@"code":@(event.keyCode), @"modifiers":@(mods), @"label":label}];
}
- (BOOL)matchesEvent:(NSEvent *)event {
    return event.keyCode == self.code && carbonModifiers(event.modifierFlags) == self.modifiers;
}
- (NSString *)display {
    NSMutableString *s = [NSMutableString string];
    if (_modifiers & controlKey) [s appendString:@"⌃"];
    if (_modifiers & optionKey) [s appendString:@"⌥"];
    if (_modifiers & shiftKey) [s appendString:@"⇧"];
    if (_modifiers & cmdKey) [s appendString:@"⌘"];
    [s appendString:_keyLabel]; return s;
}
- (NSDictionary *)settings { return @{@"code":@(_code), @"modifiers":@(_modifiers), @"label":_keyLabel}; }
@end
