// Exercise the same foreground event monitor that receives real Command-key equivalents.
#define main TabRelayAppMain
#import "../App/Sources/main.m"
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

@interface TestPointerCapture : NSObject
@property BOOL active;
@property NSUInteger starts;
@property PointerSource activeSource, preferredSource;
@end
@implementation TestPointerCapture
- (BOOL)startInWindow:(id)window { self.starts++; self.active = YES; return YES; }
@end

@interface TestGestureCapture : NSObject
@property(getter=isHidden) BOOL hidden;
@property NSUInteger starts;
@end
@implementation TestGestureCapture
- (BOOL)startInterception { self.starts++; return YES; }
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
- (void)updateGestureAccessButton {}
- (void)renderShortcut {}
@end

int main(void) {
    @autoreleasepool {
        TestApp *app = [TestApp new]; TestInputLink *link = [TestInputLink new];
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
        [keyboard reset]; keyboard.languageShortcut = DeviceLanguageControlSpace;
        for (NSNumber *down in @[@YES,@NO]) {
            CGEventRef cg = CGEventCreateKeyboardEvent(NULL,kVK_Space,down.boolValue);
            CGEventSetFlags(cg,down.boolValue ? kCGEventFlagMaskAlternate : 0);
            NSEvent *result = [app handle:[NSEvent eventWithCGEvent:cg]]; CFRelease(cg);
            uint8_t packet[8] = {down.boolValue ? 1 : 0,0,down.boolValue ? 44 : 0};
            if (result || ![link.last isEqual:[NSData dataWithBytes:packet length:8]]) return 1;
        }
        for (NSNumber *up in @[@YES,@NO]) {
            link.sent = [NSMutableArray array];
            if (![app sendNavigation:up.boolValue] || link.sent.count != 4) return 1;
            uint8_t key = up.boolValue ? 43 : 11;
            uint8_t expected[4][8] = {{8},{8,0,key},{8},{0}};
            for (int i=0; i<4; i++) if (![link.sent[i] isEqual:[NSData dataWithBytes:expected[i] length:8]]) return 1;
        }
        [keyboard setKey:kVK_ANSI_A pressed:YES];
        [link.sent removeAllObjects];
        if ([app sendNavigation:YES] || link.sent.count) return 1;
        puts("PASS: input-language shortcut reaches the device, swipes send ordered Meta chords without disturbing held keys");
        NSButtonCell *share = [NSButtonCell new]; share.state = NSControlStateValueOn;
        [app setValue:share forKey:@"sharePointer"];
        NSApplication *original = NSApp;
        TestActivation *activation = [TestActivation new]; NSApp = (id)activation;
        NSNotification *focus = [NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:window];
        NSNotification *activated = [NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:activation];
        for (NSNumber *appFirst in @[@NO,@YES]) {
            TestPointerCapture *ptr = [TestPointerCapture new]; [app setValue:ptr forKey:@"pointer"];
            TestGestureCapture *gestures = [TestGestureCapture new]; [app setValue:gestures forKey:@"gestures"];
            activation.active = appFirst.boolValue; window.key = !appFirst.boolValue;
            if (appFirst.boolValue) [app applicationDidBecomeActive:activated]; else [app windowDidBecomeKey:focus];
            if (ptr.starts || gestures.starts) return 1;
            activation.active = YES; window.key = YES;
            if (appFirst.boolValue) [app windowDidBecomeKey:focus]; else [app applicationDidBecomeActive:activated];
            [app applicationDidBecomeActive:activated];
            if (ptr.starts != 1 || gestures.starts != 1) return 1;
        }
        NSApp = original;
        puts("PASS: either activation order starts pointer and gesture capture exactly once");
    }
}
