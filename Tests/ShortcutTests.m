#import "../App/Sources/Shortcut.h"

static void expect(BOOL value, NSString *name) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", name.UTF8String); exit(1); }
}
int main(void) {
    @autoreleasepool {
        Shortcut *standard = Shortcut.standard;
        expect(standard.code == kVK_ANSI_P && standard.modifiers == (cmdKey | optionKey), @"default combination");
        expect([standard.display isEqual:@"⌥⌘P"], @"default label");
        NSDictionary *custom = @{@"code":@(kVK_ANSI_K), @"modifiers":@(optionKey | controlKey), @"label":@"K"};
        NSUserDefaults *prefs = [[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
        [prefs setObject:[Shortcut fromSettings:custom].settings forKey:@"ToggleShortcut"];
        expect([[Shortcut loadFromDefaults:prefs].settings isEqual:custom], @"retain existing custom shortcut");
        NSUserDefaults *legacy = [[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
        NSDictionary *old = @{@"code":@(kVK_ANSI_P),@"modifiers":@(cmdKey|controlKey),@"label":@"P"};
        [legacy setObject:old forKey:@"ToggleShortcut"];
        expect([[Shortcut loadFromDefaults:legacy].settings isEqual:standard.settings], @"migrate saved former default");
        [legacy setObject:old forKey:@"ToggleShortcut"];
        expect([[Shortcut loadFromDefaults:legacy].settings isEqual:old], @"user may reselect former shortcut");
        expect(![Shortcut fromSettings:@{@"code":@(kVK_Escape),@"modifiers":@(cmdKey),@"label":@"Esc"}], @"Escape reserved for tablet");
        Shortcut *loaded = [Shortcut fromSettings:[prefs dictionaryForKey:@"ToggleShortcut"]];
        expect([loaded.display isEqual:@"⌃⌥K"] && [custom isEqual:loaded.settings], @"saved custom shortcut");
        expect(![Shortcut fromSettings:@{}] && ![Shortcut fromSettings:@1], @"invalid settings");
        for (NSNumber *code in @[@(kVK_ANSI_Q),@(kVK_ANSI_W)]) {
            expect(![Shortcut fromSettings:@{@"code":code,@"modifiers":@(cmdKey),@"label":@"X"}], @"app menu shortcuts stay available");
        }
        expect(![Shortcut fromSettings:@{@"code":@0,@"modifiers":@(shiftKey),@"label":@"A"}], @"ordinary typing cannot be bound");
        expect(![Shortcut fromSettings:@{@"code":@128,@"modifiers":@(cmdKey),@"label":@"A"}], @"invalid code");
        puts("PASS: default shortcut, custom shortcut persistence, invalid bindings, quit and close shortcuts");
    }
}
