#import "../App/Sources/KeyMapping.h"
#import <Carbon/Carbon.h>
static void check(BOOL ok, NSString *name) { if (!ok) { NSLog(@"FAIL: %@",name); exit(1); } }
static KeyMapping *rule(int key, int mods, int target, int output) {
    return [KeyMapping fromSettings:@{@"source":@(key),@"sourceMods":@(mods),@"target":@(target),@"targetMods":@(output)}];
}
static BOOL report(MappedKeyboard *k, uint8_t mods, uint8_t first, uint8_t second) {
    uint8_t bytes[8] = {mods,0,first,second};
    return [k.report isEqual:[NSData dataWithBytes:bytes length:8]];
}
int main(void) {
    @autoreleasepool {
        MappedKeyboard *k = [MappedKeyboard new]; k.commandAsControl = YES;
        KeyMapping *custom = rule(kVK_ANSI_C,8,kVK_ANSI_X,4);
        check([[KeyMapping fromSettings:custom.settings].settings isEqual:custom.settings],@"rule persisted");
        check(!rule(kVK_Escape,0,kVK_ANSI_X,0) && !rule(kVK_Escape,8,kVK_ANSI_X,0),@"Escape always preserved");
        check(rule(kVK_ANSI_W,8,kVK_ANSI_X,0) && rule(kVK_ANSI_Q,8,kVK_ANSI_A,0) && !rule(1000,0,0,0),@"custom app combinations allowed; invalid keys rejected");
        k.rules = @[custom,rule(kVK_ANSI_A,0,kVK_ANSI_X,0)];
        k.physicalModifiers = 0x80; [k setKey:kVK_ANSI_C pressed:YES];
        check(report(k,4,27,0),@"custom overrides Command-to-Ctrl for either side");
        k.physicalModifiers = 0; [k setKey:kVK_ANSI_A pressed:YES]; [k setKey:kVK_ANSI_C pressed:NO];
        check(report(k,0,27,0),@"shared target survives overlapped release");
        [k setKey:kVK_ANSI_A pressed:NO]; check(report(k,0,0,0),@"release all keys");
        k.physicalModifiers = 8; [k setKey:kVK_ANSI_A pressed:YES];
        check(report(k,1,4,0),@"unmatched combination uses default");
        [k reset]; [k setKey:kVK_Escape pressed:YES]; check(report(k,0,41,0),@"native Escape after reset");
        [k reset]; k.physicalModifiers=8; [k setKey:kVK_ANSI_C pressed:YES]; k.physicalModifiers=0;
        check(report(k,4,27,0),@"modifier-first release preserves active mapping");
        [k setKey:kVK_ANSI_C pressed:NO]; check(report(k,0,0,0),@"custom modifiers released");
        [k reset]; k.escapeAsBack=YES; [k setKey:kVK_Escape pressed:YES];
        check(report(k,8,41,0),@"opt-in plain Escape sends Android Back");
        [k setKey:kVK_Escape pressed:NO]; check(report(k,0,0,0),@"release Back");
        [k reset]; k.escapeAsBack=NO; k.physicalModifiers=0x80; [k setKey:kVK_Escape pressed:YES];
        check(report(k,8,41,0),@"right Command+Escape sends Android Meta+Escape despite editing preference");
        [k reset]; k.physicalModifiers=2; [k setKey:kVK_Escape pressed:YES];
        check(report(k,2,41,0),@"unrelated modified Escape passes through");
        for (NSNumber *side in @[@4,@0x40]) {
            for (NSNumber *choice in @[@(DeviceLanguageControlSpace),@(DeviceLanguageShiftSpace),@(DeviceLanguageShift),@(DeviceLanguageUnchanged)]) {
                [k reset]; k.languageShortcut = choice.integerValue;
                k.physicalModifiers = side.unsignedCharValue;
                [k setKey:kVK_Space pressed:YES];
                BOOL plain = k.languageShortcut == DeviceLanguageUnchanged;
                uint8_t expected = plain ? side.unsignedCharValue : (k.languageShortcut == DeviceLanguageControlSpace ? 1 : 2);
                uint8_t space = k.languageShortcut == DeviceLanguageShift ? 0 : 44;
                check(report(k,expected,space,0),@"language shortcut reports the selected keys");
                k.physicalModifiers = 0;
                if (!plain) check(report(k,expected,space,0),@"language action survives modifier-first release");
                [k setKey:kVK_Space pressed:NO];
                check(report(k,0,0,0),@"language shortcut releases cleanly");
            }
        }
        [k reset]; k.languageShortcut = DeviceLanguageShift;
        k.rules = @[rule(kVK_Space,4,kVK_ANSI_A,1)];
        k.physicalModifiers = 4; [k setKey:kVK_Space pressed:YES];
        check(report(k,1,4,0),@"user mapping takes precedence over input language");
        [k reset]; [k setKey:kVK_Space pressed:YES];
        check(report(k,0,44,0),@"ordinary space types normally");
        puts("PASS: custom key mappings, overlaps, release order, persistence, defaults, Escape passthrough");
    }
}
