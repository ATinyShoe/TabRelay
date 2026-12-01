#import "input/KeyMapping.h"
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
        for (NSNumber *plainBack in @[@NO,@YES]) {
            k.escapeAsBack = plainBack.boolValue;
            for (NSNumber *translate in @[@NO,@YES]) {
                k.commandAsControl = translate.boolValue;
                for (NSNumber *side in @[@8,@0x80]) {
                    [k reset]; k.physicalModifiers = side.unsignedCharValue;
                    [k setKey:kVK_Escape pressed:YES];
                    uint8_t expected = translate.boolValue ? side.unsignedCharValue >> 3 : side.unsignedCharValue;
                    check(report(k,expected,41,0),@"modified Escape follows ordinary modifier mapping");
                }
            }
        }
        [k reset]; k.physicalModifiers=2; [k setKey:kVK_Escape pressed:YES];
        check(report(k,2,41,0),@"unrelated modified Escape passes through");
        for (NSNumber *translate in @[@NO,@YES]) {
            k.commandAsControl = translate.boolValue;
            for (NSNumber *cmd in @[@8,@0x80]) {
                [k reset]; k.physicalModifiers = cmd.unsignedCharValue;
                [k setKey:kVK_ANSI_M pressed:YES];
                check(report(k,8,11,0),@"either Command+M sends Meta+H for Home");
                k.physicalModifiers = 0;
                check(report(k,8,11,0),@"releasing Command first keeps the selected chord until M is up");
                [k setKey:kVK_ANSI_M pressed:NO]; check(report(k,0,0,0),@"release Home");
            }
        }
        [k reset]; k.rules = @[rule(kVK_ANSI_M,8,kVK_ANSI_X,4)];
        k.physicalModifiers = 8; [k setKey:kVK_ANSI_M pressed:YES];
        check(report(k,4,27,0),@"a user mapping overrides the built-in Home shortcut");
        [k reset]; k.physicalModifiers = 10; [k setKey:kVK_ANSI_M pressed:YES];
        check(report(k,3,16,0),@"Command+Shift+M keeps its editing modifiers");
        [k reset]; [k setKey:kVK_ANSI_M pressed:YES]; check(report(k,0,16,0),@"plain M types normally");
        for (NSNumber *side in @[@4,@0x40]) {
            [k reset]; k.physicalModifiers = side.unsignedCharValue;
            [k setKey:kVK_Space pressed:YES];
            check(report(k,side.unsignedCharValue,44,0),@"Option+Space retains its physical modifiers");
        }
        [k reset]; [k setKey:kVK_Space pressed:YES];
        check(report(k,0,44,0),@"ordinary space types normally");
        [k reset]; k.rules = @[]; k.commandAsControl = YES;
        k.commandMAsHome = NO;
        k.physicalModifiers = 8; [k setKey:kVK_ANSI_M pressed:YES];
        check(report(k,1,16,0),@"disabled Home restores ordinary Command mapping");
        [k setKey:kVK_ANSI_M pressed:NO]; [k setKey:kVK_Escape pressed:YES];
        check(report(k,1,41,0),@"Command+Esc obeys ordinary modifiers");
        puts("PASS: selectable keyboard presets and custom precedence");
        puts("PASS: custom key mappings, overlaps, release order, persistence, defaults, Escape passthrough");
    }
}
