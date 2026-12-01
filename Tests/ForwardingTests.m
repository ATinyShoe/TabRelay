// Exercise the same foreground event monitor that receives real Command-key equivalents.
#define main TabRelayAppMain
#import "main.m"
#undef main

@interface TestForegroundWindow : NSObject
@property BOOL key;
@end
@implementation TestForegroundWindow
- (BOOL)isKeyWindow { return _key; }
@end

@interface TestActivation : NSObject
@property(getter=isActive) BOOL active;
@end
@implementation TestActivation
@end

@interface TestPointerCapture : PointerCapture
@property(nonatomic) BOOL active;
@property NSUInteger starts;

@end
@implementation TestPointerCapture
@synthesize active = _active;
- (BOOL)startInWindow:(id)window { self.starts++; self.active = YES; return YES; }
@end

@interface TestInputLink : NSObject
@property(nonatomic,copy) NSData *last;
@property(nonatomic,strong) NSMutableArray<NSData *> *sent;
@end
@implementation TestInputLink
- (BOOL)ready { return YES; }
- (BOOL)sendReport:(NSData *)data { self.last = data; [self.sent addObject:data]; return YES; }
@end

@interface TestApp : App
@property BOOL handledLocally;
@end
@implementation TestApp
- (void)returnToMac:(id)sender { self.handledLocally = YES; }
- (void)quit:(id)sender { self.handledLocally = YES; }
- (void)renderShortcut {}
- (void)buildMenus {}
@end

@interface PointerCapture (RawMouseReplay)
- (void)moveDirectByX:(double)x y:(double)y;
@end
@interface ReplayPointer : PointerCapture
@end
@implementation ReplayPointer
- (BOOL)hasPointerFocus { return self.active; }
@end

// Model a paired host whose saved HID descriptor only defines mouse report 2.
@interface CachedMouseChannel : NSObject
@property NSInteger receivedX;
@property NSUInteger writes;
@end
@implementation CachedMouseChannel
- (IOReturn)writeAsync:(void *)data length:(UInt16)size refcon:(void *)ref {
    const uint8_t *p = data;
    self.writes++;
    if (size == 7 && p[0] == 0xa1 && p[1] == 2) self.receivedX += (int8_t)p[3];
    return kIOReturnSuccess;
}
@end

static BOOL checkCachedPointer(BOOL legacy, BOOL expectMotion) {
    DeviceLink *link = [DeviceLink new];
    link.legacyMouseReports = legacy;
    CachedMouseChannel *host = [CachedMouseChannel new];
    [link setValue:host forKey:@"interrupt"]; [link setValue:@YES forKey:@"interruptOpen"];
    [link setValue:@YES forKey:@"controlOpen"]; [link setValue:[NSObject new] forKey:@"target"];
    for (NSNumber *source in @[@(PointerSourceMouse), @(PointerSourceTrackpad)]) {
        ReplayPointer *pointer = [ReplayPointer new];
        [pointer setValue:@YES forKey:@"active"];
        pointer.usesWideMouseReports = ^BOOL{ return link.wideMouseReports; };
        pointer.tryMotion = ^BOOL(NSData *report){ return [link tryPointerMotion:report]; };
        pointer.trackpadContacts = source.integerValue == PointerSourceTrackpad;
        if (source.integerValue == PointerSourceMouse) {
            [pointer setValue:source forKey:@"activeSource"];
            [pointer moveDirectByX:5 y:0];
        } else {
            pointer.trackpadSensitivity = 1;
            [pointer moveTrackpadByX:7 y:0];
        }
        NSInteger cumulativeX = source.integerValue == PointerSourceMouse ? 5 : 12;
        if (host.receivedX != (expectMotion ? cumulativeX : 0)) return NO;
    }
    return host.writes == 2;
}

int main(void) {
    @autoreleasepool {
        NSUserDefaults *oldInputs = [[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
        [oldInputs setBool:YES forKey:@"ShareTrackpad"];
        [oldInputs setInteger:PointerSourceMouse forKey:@"PointerInputSource"];
        registerInputDefaults(oldInputs);
        if (![oldInputs boolForKey:@"ShareExternalMouse"] || ![oldInputs boolForKey:@"ShareTouchpad"] ||
            ![oldInputs boolForKey:@"RawMouseMovement"] || [oldInputs boolForKey:@"TrackpadContacts"]) return 1;
        [oldInputs setBool:NO forKey:@"ShareExternalMouse"]; [oldInputs setBool:NO forKey:@"MiddleClickBack"];
        registerInputDefaults(oldInputs);
        if ([oldInputs boolForKey:@"ShareExternalMouse"] || ![oldInputs boolForKey:@"ShareTouchpad"] ||
            [oldInputs boolForKey:@"MiddleClickBack"] || ![twoFingerBackMode(oldInputs) isEqual:@"single"] ||
            [oldInputs boolForKey:@"ThreeFingerNavigation"]) return 1;
        [oldInputs setBool:NO forKey:@"TwoFingerTapBack"];
        [oldInputs setBool:YES forKey:@"ThreeFingerNavigation"];
        registerInputDefaults(oldInputs);
        if (![twoFingerBackMode(oldInputs) isEqual:@"off"] || ![oldInputs boolForKey:@"ThreeFingerNavigation"]) return 1;
        puts("PASS: previous sharing choice migrates to two independent device and shortcut preferences");
        NSUserDefaults *formatPrefs = [[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
        [formatPrefs setObject:@"paired-pad" forKey:@"SelectedTablet"];
        BOOL restored = legacyMouseForAddress(formatPrefs,[formatPrefs stringForKey:@"SelectedTablet"]);
        if (!checkCachedPointer(NO,NO) || !restored || !checkCachedPointer(restored,YES)) return 1;
        if (legacyMouseForAddress(formatPrefs,nil)) return 1;
        saveMouseFormat(formatPrefs,@"new-pad",NO);
        if (legacyMouseForAddress(formatPrefs,@"new-pad") || !legacyMouseForAddress(formatPrefs,@"paired-pad")) return 1;
        saveMouseFormat(formatPrefs,@"paired-pad",NO);
        if (legacyMouseForAddress(formatPrefs,@"paired-pad")) return 1;
        saveMouseFormat(formatPrefs,@"paired-pad",YES);
        [formatPrefs setBool:NO forKey:@"LegacyMouseReports"]; // Prior version's explicit preference.
        if (legacyMouseForAddress(formatPrefs,@"another-pad") || !legacyMouseForAddress(formatPrefs,@"paired-pad") ||
            legacyMouseForAddress(formatPrefs,@"new-pad")) return 1;
        puts("PASS: cached HID host ignores both wide inputs, receives mouse and trackpad after upgrade, and remembers each device's format");
        TestApp *app = [TestApp new]; TestInputLink *link = [TestInputLink new];
        PointerCapture *mouse = [PointerCapture new];
        [app setValue:mouse forKey:@"pointer"];
        NSUserDefaults *legacy = [[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
        [legacy setInteger:8 forKey:normalIntervalKey];
        [app loadMouseIntervals:legacy];
        [legacy removeObjectForKey:normalIntervalKey];
        if (mouse.mouseReportIntervalMS != 8 || mouse.fastMouseReportIntervalMS != 2) {
            NSLog(@"FAIL: legacy interval read as %ld/%ld",(long)mouse.mouseReportIntervalMS,(long)mouse.fastMouseReportIntervalMS);
            return 1;
        }
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
        [app setValue:defaults forKey:@"prefs"];
        DeviceLink *languageLink = [DeviceLink new];
        [languageLink cancelConnection];
        [app setValue:languageLink forKey:@"link"];
        [app setValue:@YES forKey:@"requested"];
        for (NSString *code in @[@"zh-Hans",@"en"]) {
            [app settingsAction:@"language" value:code key:nil];
            NSString *expected = [code isEqual:@"en"] ? @"Connection cancelled. You can reconnect at any time." : @"连接已取消，可随时重新连接。";
            if (![languageLink.status isEqual:expected] || ![[defaults arrayForKey:@"AppleLanguages"] isEqual:@[code]] ||
                ![[app valueForKey:@"requested"] boolValue] || [app valueForKey:@"link"] != languageLink) return 1;
        }
        [app setValue:@NO forKey:@"requested"];
        puts("PASS: language buttons persist selection and translate existing status in-place without replacing the link");

        [app settingsAction:@"interval" value:@"3" key:@"fast"];
        [app settingsAction:@"interval" value:@"11" key:@"normal"];
        [app settingsAction:@"interval" value:@"1.3" key:@"normal"];
        PointerCapture *reloaded = [PointerCapture new];
        [app setValue:reloaded forKey:@"pointer"];
        [app loadMouseIntervals:defaults];
        BOOL saved = reloaded.mouseReportIntervalMS == 11 && reloaded.fastMouseReportIntervalMS == 3;
        if (!saved || mouseIntervalValue(@"2ms") || mouseIntervalValue(@"") || mouseIntervalValue(@0) ||
            mouseIntervalValue(@1001) || mouseIntervalValue(@"1.5") || mouseIntervalValue(@" 1000 ") != 1000) {
            NSLog(@"FAIL: saved intervals or validation (reloaded %ld/%ld)",(long)reloaded.mouseReportIntervalMS,(long)reloaded.fastMouseReportIntervalMS);
            return 1;
        }
        puts("PASS: custom normal/fast interval persistence, migration, default 2 ms and input validation");
        MappedKeyboard *keyboard = [MappedKeyboard new]; keyboard.commandAsControl = YES;
        [app setValue:keyboard forKey:@"keyboard"]; [app setValue:link forKey:@"link"];
        TestForegroundWindow *window = [TestForegroundWindow new]; window.key = YES;
        [app setValue:window forKey:@"capture"]; [app setValue:@YES forKey:@"active"];
        for (NSNumber *key in @[@(kVK_ANSI_W),@(kVK_ANSI_Q)]) {
            unsigned code=key.unsignedIntValue;
            for (NSNumber *down in @[@YES,@NO]) {
                CGEventRef cg = CGEventCreateKeyboardEvent(NULL,code,down.boolValue);
                CGEventSetFlags(cg,kCGEventFlagMaskCommand|NX_DEVICELCMDKEYMASK);
                NSEvent *result=[app handle:[NSEvent eventWithCGEvent:cg]]; CFRelease(cg);
                uint8_t expected[8] = {1,0,down.boolValue ? (code==kVK_ANSI_W ? 26 : 20) : 0};
                if (result || app.handledLocally || ![link.last isEqual:[NSData dataWithBytes:expected length:8]]) return 1;
            }
        }
        puts("PASS: foreground Command+W/Q key-down and key-up reach the device without closing or quitting");
        if (modifiersForFlags(NSEventModifierFlagOption) != 4 ||
            modifiersForFlags(NSEventModifierFlagOption|NX_DEVICERALTKEYMASK) != 0x40) return 1;
        [keyboard reset];
        for (NSNumber *down in @[@YES,@NO]) {
            CGEventRef cg = CGEventCreateKeyboardEvent(NULL,kVK_Space,down.boolValue);
            CGEventSetFlags(cg,down.boolValue ? kCGEventFlagMaskAlternate : 0);
            NSEvent *result = [app handle:[NSEvent eventWithCGEvent:cg]]; CFRelease(cg);
            uint8_t packet[8] = {down.boolValue ? 4 : 0,0,down.boolValue ? 44 : 0};
            if (result || ![link.last isEqual:[NSData dataWithBytes:packet length:8]]) return 1;
        }
        for (NSNumber *down in @[@YES,@NO]) {
            CGEventRef cg = CGEventCreateKeyboardEvent(NULL,kVK_ANSI_M,down.boolValue);
            CGEventSetFlags(cg,down.boolValue ? kCGEventFlagMaskCommand : 0);
            NSEvent *result = [app handle:[NSEvent eventWithCGEvent:cg]]; CFRelease(cg);
            uint8_t packet[8] = {down.boolValue ? 8 : 0,0,down.boolValue ? 11 : 0};
            if (result || app.handledLocally || ![link.last isEqual:[NSData dataWithBytes:packet length:8]]) return 1;
        }
        for (NSNumber *navKey in @[@(kVK_Tab),@(kVK_ANSI_H),@(kVK_Escape)]) {
            link.sent = [NSMutableArray array];
            if (![app sendNavigationKey:navKey.unsignedShortValue] || link.sent.count != 4) return 1;
            uint8_t key = navKey.integerValue == kVK_Tab ? 43 : (navKey.integerValue == kVK_Escape ? 41 : 11);
            uint8_t expected[4][8] = {{8},{8,0,key},{8},{0}};
            for (int i=0; i<4; i++) if (![link.sent[i] isEqual:[NSData dataWithBytes:expected[i] length:8]]) return 1;
        }
        [keyboard setKey:kVK_ANSI_A pressed:YES];
        [link.sent removeAllObjects];
        if ([app sendNavigationKey:kVK_Tab] || link.sent.count) return 1;
        puts("PASS: Option+Space passes through, Command+M sends Home, and swipes preserve held keys");
        for (NSString *key in @[@"ShareExternalMouse",@"MiddleClickBack",@"ShareTouchpad"]) {
            [app settingsAction:@"option" value:@YES key:key];
        }
        [app settingsAction:@"twoFingerBack" value:@"double" key:nil];
        [app settingsAction:@"twoFingerBack" value:@"bad" key:nil];
        if (![twoFingerBackMode(defaults) isEqual:@"double"]) return 1;
        NSApplication *original = NSApp;
        TestActivation *activation = [TestActivation new]; NSApp = (id)activation;
        NSNotification *focus = [NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:window];
        NSNotification *activated = [NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:activation];
        for (NSNumber *appFirst in @[@NO,@YES]) {
            TestPointerCapture *ptr = [TestPointerCapture new]; [app setValue:ptr forKey:@"pointer"];
            GestureSurface *gestures = [[GestureSurface alloc] initWithFrame:NSZeroRect]; [app setValue:gestures forKey:@"gestures"];
            activation.active = appFirst.boolValue; window.key = !appFirst.boolValue;
            if (appFirst.boolValue) [app applicationDidBecomeActive:activated]; else [app windowDidBecomeKey:focus];
            if (ptr.starts || gestures.onTwoFingerTap) return 1;
            activation.active = YES; window.key = YES;
            if (appFirst.boolValue) [app windowDidBecomeKey:focus]; else [app applicationDidBecomeActive:activated];
            [app applicationDidBecomeActive:activated];
            if (ptr.starts != 1 || !ptr.onMiddleClick || !gestures.onTwoFingerTap || !gestures.requiresDoubleTap || gestures.onVerticalSwipe || gestures.hidden) return 1;
            [keyboard reset]; [link.sent removeAllObjects]; ptr.onMiddleClick(); gestures.onTwoFingerTap();
            const uint8_t back[8] = {8,0,41};
            if (link.sent.count != 8 || ![link.sent[1] isEqual:[NSData dataWithBytes:back length:8]] ||
                ![link.sent[5] isEqual:link.sent[1]]) return 1;
        }
        NSApp = original;
        puts("PASS: either activation order starts pointer and gesture capture exactly once");
    }
}
