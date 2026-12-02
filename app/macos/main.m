#import "AppLanguage.h"
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#import "settings/MappingEditor.h"
#import "settings/SettingsPage.h"
#import "input/Shortcut.h"
#import "input/PointerCapture.h"
#import "input/GestureSurface.h"
#import "bluetooth/DeviceLink.h"

static const UInt32 hotkeySignature = 'KRly';
static NSString *const normalIntervalKey = @"MouseReportIntervalMS";
static NSString *const fastIntervalKey = @"FastMouseReportIntervalMS";
static NSString *const mouseFormatsKey = @"MouseReportBitsByDevice";
static BOOL legacyMouseForAddress(NSUserDefaults *defaults, NSString *address) {
    NSNumber *bits = address.length ? [defaults dictionaryForKey:mouseFormatsKey][address] : nil;
    if ([bits isEqual:@8]) return YES;
    if ([bits isEqual:@16]) return NO;
    // Honor explicit choices made before the setting became per-device.
    NSNumber *previous = [defaults objectForKey:@"LegacyMouseReports"];
    if ([previous isKindOfClass:NSNumber.class]) return previous.boolValue;
    // A pre-existing bond may still have report 2 cached. A fresh pairing
    // records its advertised format before the new address becomes a target.
    return address.length != 0;
}
static void saveMouseFormat(NSUserDefaults *defaults, NSString *address, BOOL legacy) {
    if (!address.length) {
        [defaults setBool:legacy forKey:@"LegacyMouseReports"];
        return;
    }
    NSDictionary *saved = [defaults dictionaryForKey:mouseFormatsKey];
    NSNumber *bits = legacy ? @8 : @16;
    if ([saved[address] isEqual:bits]) return;
    NSMutableDictionary *formats = [saved mutableCopy] ?: [NSMutableDictionary new];
    formats[address] = bits;
    [defaults setObject:formats forKey:mouseFormatsKey];
}
static void registerInputDefaults(NSUserDefaults *defaults) {
    // Before the split one preference enabled both devices and one enum selected the preferred source.
    BOOL shared = [defaults boolForKey:@"ShareTrackpad"];
    NSNumber *source = [defaults objectForKey:@"PointerInputSource"];
    [defaults registerDefaults:@{@"ShareExternalMouse":@(shared), @"ShareTouchpad":@(shared),
        @"RawMouseMovement":@(!source || source.integerValue == PointerSourceMouse),
        @"TrackpadContacts":@(!source || source.integerValue == PointerSourceTrackpad),
        @"MapCommandToControl":@YES, @"CommandMHome":@YES,
        @"MiddleClickBack":@YES, @"ThreeFingerNavigation":@NO,
        @"SmoothPointerMovement":@YES, @"LowLatencyPointer":@YES}];
}
static NSString *twoFingerBackMode(NSUserDefaults *defaults) {
    NSString *mode = [defaults stringForKey:@"TwoFingerBackMode"];
    if (mode && [@[@"single",@"double",@"off"] containsObject:mode]) return mode;
    NSNumber *old = [defaults objectForKey:@"TwoFingerTapBack"];
    return !old || old.boolValue ? @"single" : @"off";
}
static NSInteger mouseIntervalValue(id value) {
    if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
    if (![value isKindOfClass:NSString.class]) return 0;
    NSString *text = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) return 0;
    NSInteger ms = text.integerValue;
    return ms >= 1 && ms <= 1000 ? ms : 0;
}
static uint8_t modifiersForFlags(NSUInteger flags) {
    const NSUInteger masks[] = {NX_DEVICELCTLKEYMASK, NX_DEVICELSHIFTKEYMASK, NX_DEVICELALTKEYMASK, NX_DEVICELCMDKEYMASK,
        NX_DEVICERCTLKEYMASK, NX_DEVICERSHIFTKEYMASK, NX_DEVICERALTKEYMASK, NX_DEVICERCMDKEYMASK};
    uint8_t result = 0;
    for (NSInteger i = 0; i < 8; i++) if (flags & masks[i]) result |= 1 << i;
    const NSUInteger generic[] = {NSEventModifierFlagControl, NSEventModifierFlagShift,
        NSEventModifierFlagOption, NSEventModifierFlagCommand};
    for (unsigned i = 0; i < 4; i++) {
        if ((flags & generic[i]) && !(result & (0x11 << i))) result |= 1 << i;
    }
    return result;
}
static NSWindow *windowWithSize(CGFloat w, CGFloat h, NSString *title) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,w,h)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO; window.title = title;
    window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    [window center]; return window;
}
static NSColor *accent(void) { return NSColor.systemIndigoColor; }
static NSTextField *label(NSView *parent, NSRect frame, NSString *text, CGFloat size,
                          NSFontWeight weight, NSColor *color) {
    NSTextField *field = [NSTextField wrappingLabelWithString:text];
    field.frame = frame; field.font = [NSFont systemFontOfSize:size weight:weight];
    field.textColor = color; [parent addSubview:field]; return field;
}
static NSBox *panel(NSView *parent, NSRect frame, NSColor *fill) {
    NSBox *box = [[NSBox alloc] initWithFrame:frame];
    box.boxType = NSBoxCustom; box.titlePosition = NSNoTitle;
    box.contentViewMargins = NSZeroSize; box.fillColor = fill;
    box.borderColor = [NSColor.separatorColor colorWithAlphaComponent:0.36];
    box.borderWidth = 1; box.cornerRadius = 12; [parent addSubview:box]; return box;
}
static NSImage *symbol(NSString *name, CGFloat size) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
}
static NSButton *button(NSView *parent, NSRect frame, NSString *title, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.frame = frame; b.bezelStyle = NSBezelStyleRounded; [parent addSubview:b]; return b;
}
static NSButton *textButton(NSView *parent, NSRect frame, NSString *title, id target, SEL action) {
    NSButton *b = button(parent,frame,title,target,action);
    b.bordered = NO; b.contentTintColor = accent(); b.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    return b;
}
static void headerIcon(NSView *parent, NSRect frame, NSString *name) {
    NSBox *tile = panel(parent,frame,[accent() colorWithAlphaComponent:0.12]);
    tile.borderWidth = 0;
    NSImageView *icon = [NSImageView imageViewWithImage:symbol(name,24)];
    icon.frame = tile.contentView.bounds; icon.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    icon.contentTintColor = accent(); [tile.contentView addSubview:icon];
}

static NSArray<NSString *> *inputOptionKeys(void) {
    return @[@"MapCommandToControl", @"EscapeAsBack", @"CommandMHome", @"ShareExternalMouse",
             @"RawMouseMovement", @"MiddleClickBack", @"ShareTouchpad", @"TrackpadContacts",
             @"ThreeFingerNavigation"];
}

@interface App : NSObject <NSApplicationDelegate,NSWindowDelegate>
- (void)systemShortcut:(UInt32)identifier pressed:(BOOL)pressed;
@end
static OSStatus hotkey(EventHandlerCallRef next, EventRef event, void *context) {
    EventHotKeyID key = {0};
    GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL, &key);
    if (key.signature != hotkeySignature) return eventNotHandledErr;
    [(__bridge App *)context systemShortcut:key.id pressed:GetEventKind(event) == kEventHotKeyPressed]; return noErr;
}

@implementation App {
    NSWindow *_setup, *_capture;
    SettingsPage *_settings;
    NSUserDefaults *_prefs;
    NSArray<IOBluetoothDevice *> *_pairedDevices;
    NSString *_selectedAddress;
    NSMenu *_pointerSettingsMenu;
    NSButton *_quitCapture, *_backToMac;
    NSTextField *_sendingLabel, *_destination, *_captureHint, *_deviceFeedback;
    NSMenuItem *_menuToggle, *_menuClose, *_menuQuit, *_menuSettings, *_menuLegacyMouse, *_menuSmooth, *_menuLowLatency, *_menuRateCap;
    Shortcut *_binding;
    PointerCapture *_pointer;
    NSTimer *_feedbackTimer;
    NSSet<NSString *> *_beforePairing;
    NSString *_pairingMacName;
    NSString *_shortcutMessage;
    UInt32 _bindingID;
    BOOL _systemShortcutHeld, _consumeShortcutUp;
    NSTimeInterval _lastShortcut;
    NSString *_lastShortcutAction;
    BOOL _shortcutWaitingForConnection;
    GestureSurface *_gestures;
    BOOL _recording;
    NSStatusItem *_item;
    NSRunningApplication *_previous;
    DeviceLink *_link;
    MappedKeyboard *_keyboard;
    MappingEditor *_mappingEditor;
    id _monitor, _sleepObserver;
    EventHotKeyRef _hotkey;
    EventHandlerRef _handler;
    BOOL _active, _requested, _exiting;
    uint8_t _heldAtEntry;
}
- (instancetype)init {
    if ((self = [super init])) _prefs = NSUserDefaults.standardUserDefaults;
    return self;
}
- (void)buildWindows {
    NSSize visible = NSScreen.mainScreen.visibleFrame.size;
    _setup = windowWithSize(MIN(740,visible.width),MIN(540,visible.height-32),@"TabRelay");
    _setup.styleMask |= NSWindowStyleMaskResizable;
    _setup.contentMinSize = NSMakeSize(560,320);
    _setup.delegate = self;
    __weak App *weakSelf = self;
    _settings = [[SettingsPage alloc] initWithAction:^(NSString *action, id value, NSString *key) {
        [weakSelf settingsAction:action value:value key:key];
    }];
    _setup.contentView = _settings.view;

    _capture = windowWithSize(435,187,@"TabRelay"); _capture.delegate = self; _capture.acceptsMouseMovedEvents = YES;
    NSView *c = _capture.contentView;
    headerIcon(c,NSMakeRect(22,113,50,50),@"keyboard.fill");
    _sendingLabel = label(c,NSMakeRect(85,143,326,22),AppText(@"Sending input to"),13,NSFontWeightMedium,NSColor.secondaryLabelColor);
    _destination = label(c,NSMakeRect(84,111,330,31),@"",22,NSFontWeightSemibold,NSColor.labelColor);
    _destination.lineBreakMode = NSLineBreakByTruncatingTail; _destination.maximumNumberOfLines = 1;
    _captureHint = label(c,NSMakeRect(23,68,391,38),@"",12,NSFontWeightRegular,NSColor.secondaryLabelColor);
    _deviceFeedback = label(c,NSMakeRect(23,44,391,20),@"",12,NSFontWeightMedium,NSColor.secondaryLabelColor);
    _quitCapture = textButton(c,NSMakeRect(17,12,105,30),AppText(@"Quit TabRelay"),self,@selector(quit:));
    _quitCapture.contentTintColor = NSColor.secondaryLabelColor;
    _backToMac = button(c,NSMakeRect(283,11,132,33),AppText(@"Back to Mac"),self,@selector(returnToMac:));
    _backToMac.bezelColor = accent();
    _gestures = [[GestureSurface alloc] initWithFrame:c.bounds];
    _gestures.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _gestures.hidden = YES; [c addSubview:_gestures];
}
- (NSMenuItem *)add:(NSString *)name action:(SEL)action key:(NSString *)key to:(NSMenu *)menu {
    NSMenuItem *item = [menu addItemWithTitle:name action:action keyEquivalent:key]; item.target = self; return item;
}
- (void)buildMenus {
    NSMenu *main = [NSMenu new], *appMenu = [NSMenu new];
    NSMenuItem *root = [main addItemWithTitle:@"TabRelay" action:nil keyEquivalent:@""];
    root.submenu = appMenu; NSApp.mainMenu = main;
    _menuSettings = [self add:AppText(@"Connection settings…") action:@selector(show:) key:@"," to:appMenu];
    _menuClose = [self add:AppText(@"Close window") action:@selector(closeFront:) key:@"w" to:appMenu];
    [appMenu addItem:NSMenuItem.separatorItem];
    _menuQuit = [self add:AppText(@"Quit TabRelay") action:@selector(quit:) key:@"q" to:appMenu];

    if (!_item) _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.button.image = symbol(@"keyboard",13); _item.button.imagePosition = NSImageLeading;
    NSMenu *menu = [NSMenu new];
    _menuToggle = [self add:AppText(@"Switch input target") action:@selector(toggle:) key:@"" to:menu];
    [self add:AppText(@"Connection settings…") action:@selector(show:) key:@"" to:menu];
    NSMenuItem *options = [menu addItemWithTitle:AppText(@"More pointer settings…") action:nil keyEquivalent:@""];
    _pointerSettingsMenu = [NSMenu new];
    options.submenu = _pointerSettingsMenu;
    _menuSmooth = [self add:AppText(@"Smooth pointer movement") action:@selector(toggleSmoothing:) key:@"" to:_pointerSettingsMenu];
    _menuSmooth.state = _pointer.smoothMovement ? NSControlStateValueOn : NSControlStateValueOff;
    _menuLowLatency = [self add:AppText(@"Low latency pointer") action:@selector(toggleLowLatency:) key:@"" to:_pointerSettingsMenu];
    _menuLowLatency.state = _pointer.lowLatency ? NSControlStateValueOn : NSControlStateValueOff;
    _menuRateCap = [self add:AppText(@"Limit pointer to 60 Hz") action:@selector(toggleRateCap:) key:@"" to:_pointerSettingsMenu];
    _menuRateCap.state = _pointer.pointerRateCap > 0 ? NSControlStateValueOn : NSControlStateValueOff;
    _menuLegacyMouse = [self add:AppText(@"8-bit mouse compatibility") action:@selector(toggleLegacyMouse:) key:@"" to:_pointerSettingsMenu];
    _menuLegacyMouse.state = _link.legacyMouseReports ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:NSMenuItem.separatorItem];
    [self add:AppText(@"Quit TabRelay") action:@selector(quit:) key:@"" to:menu];
    _item.menu = menu;
}
- (void)settingsAction:(NSString *)action value:(id)value key:(NSString *)key {
    if ([action isEqualToString:@"option"]) {
        if (![inputOptionKeys() containsObject:key] || ![value isKindOfClass:NSNumber.class]) return;
        [_prefs setBool:[value boolValue] forKey:key];
    } else if ([action isEqualToString:@"twoFingerBack"]) {
        if (![@[@"single",@"double",@"off"] containsObject:value]) return;
        [_prefs setObject:value forKey:@"TwoFingerBackMode"];
    } else if ([action isEqualToString:@"interval"]) {
        NSInteger ms = mouseIntervalValue(value);
        if (!ms) return;
        if ([key isEqualToString:@"fast"]) {
            _pointer.fastMouseReportIntervalMS = ms;
            [_prefs setInteger:ms forKey:fastIntervalKey];
        } else if ([key isEqualToString:@"normal"]) {
            _pointer.mouseReportIntervalMS = ms;
            [_prefs setInteger:ms forKey:normalIntervalKey];
        }
    } else if ([action isEqualToString:@"sensitivity"]) {
        if (![@[@"1",@"2",@"3"] containsObject:value]) return;
        _pointer.trackpadSensitivity = [value integerValue];
        [_prefs setInteger:_pointer.trackpadSensitivity forKey:@"TrackpadSensitivity"];
    } else if ([action isEqualToString:@"device"]) {
        if (![value isKindOfClass:NSString.class]) return;
        IOBluetoothDevice *device = nil;
        for (IOBluetoothDevice *paired in _pairedDevices) {
            if ([paired.addressString isEqual:value]) { device = paired; break; }
        }
        if (device || ![value length]) [self chooseDevice:device];
        return;
    } else if ([action isEqualToString:@"language"]) {
        if ([@[@"en",@"zh-Hans"] containsObject:value]) [self changeLanguage:value];
        return;
    } else if ([action isEqualToString:@"smooth"]) {
        if ([value boolValue] != _pointer.smoothMovement) [self toggleSmoothing:_menuSmooth];
    } else if ([action isEqualToString:@"legacy"]) {
        if ([value boolValue] != _link.legacyMouseReports) [self toggleLegacyMouse:_menuLegacyMouse];
    } else if ([action isEqualToString:@"cancelRecording"]) {
        [self cancelRecording];
    } else {
        // Only these named UI actions are exposed to the bundled page.
        NSDictionary *actions = @{@"primary":@"primary:", @"pair":@"pair:", @"refresh":@"refresh:",
            @"disconnect":@"disconnectDevice:", @"record":@"recordShortcut:", @"reset":@"resetShortcut:",
            @"mappings":@"editMappings:", @"close":@"closeSettings:", @"quit":@"quit:"};
        NSString *selector = actions[action];
        if (selector) [NSApp sendAction:NSSelectorFromString(selector) to:self from:nil];
        return;
    }
    [self renderSettings];
}
- (void)renderSettings {
    if (!_settings || _exiting) return;
    NSMutableArray *devices = [NSMutableArray arrayWithObject:@{@"name":AppText(@"Choose a paired device"), @"address":@""}];
    for (IOBluetoothDevice *device in _pairedDevices) {
        NSString *address = device.addressString;
        NSString *suffix = [address substringFromIndex:address.length > 5 ? address.length-5 : 0];
        [devices addObject:@{@"address":address, @"name":[NSString stringWithFormat:@"%@ (%@)",device.nameOrAddress,suffix]}];
    }
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    for (NSString *key in inputOptionKeys()) options[key] = @([_prefs boolForKey:key]);
    NSString *hint = _shortcutMessage ? AppText(_shortcutMessage) : (_recording ? AppText(@"Press a new shortcut, or Esc to cancel.")
        : AppText(_lastShortcutAction ?: @"Click the shortcut to change it."));
    NSString *primary = _requested ? AppText(@"Cancel") : (_link.ready ? AppText(@"Switch to device")
        : (_link.target.isPaired ? AppText(@"Connect") : AppText(@"Pair device")));
    [_settings displayState:@{
        @"devices": devices, @"selected": _selectedAddress ?: @"", @"options": options,
        @"twoFingerBack": twoFingerBackMode(_prefs),
        @"status": _pairingMacName ? [NSString stringWithFormat:AppText(@"Choose “%@” in the device’s Bluetooth settings, confirm the pairing code, then return here."),_pairingMacName] : (_link.status ?: @""), @"primary": primary, @"route": [self currentInputTarget],
        @"paired": @(_link.target.isPaired), @"ready": @(_link.ready), @"pending": @(_requested || _link.connecting),
        @"shortcut": _recording ? AppText(@"Press shortcut…") : (_binding.display ?: @""),
        @"recording": @(_recording), @"shortcutError": @(_shortcutMessage != nil), @"hint": hint,
        @"language": AppLanguageCode(),
        @"normal": @(_pointer.mouseReportIntervalMS), @"fast": @(_pointer.fastMouseReportIntervalMS),
        @"sensitivity": @(_pointer.trackpadSensitivity), @"legacy": @(_link.legacyMouseReports), @"smooth": @(_pointer.smoothMovement)
    }];
}
- (void)loadMouseIntervals:(NSUserDefaults *)defaults {
    NSInteger normal = mouseIntervalValue([defaults objectForKey:normalIntervalKey]);
    NSInteger fast = mouseIntervalValue([defaults objectForKey:fastIntervalKey]);
    if (normal) _pointer.mouseReportIntervalMS = normal;
    if (fast) _pointer.fastMouseReportIntervalMS = fast;
}
- (void)updatePointerFeedback {
    if (!_active || !_deviceFeedback) return;
    if (_pointer.activeSource == PointerSourceMouse)
        _deviceFeedback.stringValue = [NSString stringWithFormat:AppText(@"Raw mouse · Normal %ld ms · Fast %ld ms"),
            (long)_pointer.mouseReportIntervalMS,(long)_pointer.fastMouseReportIntervalMS];
    else if (_pointer.activeSource == PointerSourceTrackpad) _deviceFeedback.stringValue = AppText(@"Trackpad contact input");
    else if (_pointer.shareTrackpad && _pointer.trackpadContacts && !_pointer.shareMouse) _deviceFeedback.stringValue = AppText(@"Waiting for trackpad contact · Using system pointer");
    else if (_pointer.shareMouse && _pointer.rawMouseMovement) _deviceFeedback.stringValue = AppText(@"Using system pointer · Waiting for raw mouse movement");
    else _deviceFeedback.stringValue = AppText(@"System pointer");
    _deviceFeedback.stringValue = [NSString stringWithFormat:AppText(@"%@ · %d-bit"),
        _deviceFeedback.stringValue, _link.wideMouseReports ? 16 : 8];
}
- (void)toggleRateCap:(NSMenuItem *)sender {
    _pointer.pointerRateCap = _pointer.pointerRateCap > 0 ? 0 : 60;
    sender.state = _pointer.pointerRateCap > 0 ? NSControlStateValueOn : NSControlStateValueOff;
    [_prefs setInteger:_pointer.pointerRateCap forKey:@"PointerRateCap"];
}
- (void)toggleLowLatency:(NSMenuItem *)sender {
    _pointer.lowLatency = !_pointer.lowLatency;
    sender.state = _pointer.lowLatency ? NSControlStateValueOn : NSControlStateValueOff;
    [_prefs setBool:_pointer.lowLatency forKey:@"LowLatencyPointer"];
}
- (void)toggleSmoothing:(NSMenuItem *)sender {
    _pointer.smoothMovement = !_pointer.smoothMovement;
    sender.state = _pointer.smoothMovement ? NSControlStateValueOn : NSControlStateValueOff;
    [_prefs setBool:_pointer.smoothMovement forKey:@"SmoothPointerMovement"];
    [self renderSettings];
}
- (void)useLegacyMouseReports:(BOOL)legacy {
    if (_link.legacyMouseReports == legacy) return;
    BOOL published = _link.published;
    [self leave:NO]; // Release held buttons under the old descriptor.
    if (published) [_link endSession];
    _link.legacyMouseReports = legacy;
    _menuLegacyMouse.state = legacy ? NSControlStateValueOn : NSControlStateValueOff;
    if (published) [_link publish];
}
- (void)selectLinkTarget:(IOBluetoothDevice *)device {
    if (device || _link.target) [_link selectTarget:device];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *address = device.addressString;
    BOOL legacy = legacyMouseForAddress(defaults,address);
    if (address.length) saveMouseFormat(defaults,address,legacy);
    [self useLegacyMouseReports:legacy];
}
- (void)toggleLegacyMouse:(NSMenuItem *)sender {
    BOOL legacy = !_link.legacyMouseReports;
    saveMouseFormat(NSUserDefaults.standardUserDefaults,_beforePairing ? nil : _link.target.addressString,legacy);
    [self useLegacyMouseReports:legacy];
    [self update];
}
- (void)renderShortcut {
    NSString *show = _binding.display;
    _menuToggle.title = _hotkey ? [NSString stringWithFormat:AppText(@"Switch input target  %@"),show] : AppText(@"Switch input target");
    [self renderSettings];
    if (_pointer.active) return;
    _captureHint.stringValue = _hotkey ? [NSString stringWithFormat:AppText(@"Press %@ or click Back to Mac to finish."),show] : AppText(@"Click Back to Mac to finish.");
}
- (void)applyShortcut:(Shortcut *)shortcut save:(BOOL)save {
    BOOL same = _hotkey && _binding.code == shortcut.code && _binding.modifiers == shortcut.modifiers;
    if (!same) {
        EventHotKeyRef next = NULL;
        EventHotKeyID identifier = {hotkeySignature, _bindingID + 1};
        OSStatus err = _handler ? RegisterEventHotKey(shortcut.code,shortcut.modifiers,identifier,
            GetEventDispatcherTarget(),kEventHotKeyExclusive,&next) : eventNotHandledErr;
        if (err || !next) {
            _shortcutMessage = _hotkey ? @"That combination is unavailable. Your previous shortcut still works." : @"That shortcut is unavailable. Click to record another one.";
            [self renderShortcut]; return;
        }
        if (_hotkey) UnregisterEventHotKey(_hotkey);
        _hotkey = next; _bindingID = identifier.id;
    }
    _binding = shortcut; _recording = NO; _shortcutMessage = nil;
    if (save) [NSUserDefaults.standardUserDefaults setObject:shortcut.settings forKey:@"ToggleShortcut"];
    [self renderShortcut];
}
- (void)systemShortcut:(UInt32)identifier pressed:(BOOL)pressed {
    if (identifier != _bindingID || !_hotkey) return;
    if (!pressed) { _systemShortcutHeld = NO; return; }
    if (_systemShortcutHeld) return;
    _systemShortcutHeld = YES;
    [self performShortcut];
}
- (void)performShortcut {
    // A single physical press can reach both Carbon and a focused AppKit window.
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now - _lastShortcut < 0.12) return;
    _lastShortcut = now;
    if (_recording) { [self applyShortcut:_binding save:YES]; return; }
    BOOL returning = _active || _requested;
    [self toggle:nil];
    if (returning) _lastShortcutAction = @"Shortcut received · Back on Mac";
    else if (_active) _lastShortcutAction = @"Shortcut received · Switched to device";
    else if (_requested) _lastShortcutAction = @"Shortcut received · Connecting";
    else _lastShortcutAction = @"Shortcut received · Check the device and connection";
    _shortcutWaitingForConnection = _requested;
    [self renderShortcut];
}
- (void)recordShortcut:(id)sender {
    _recording = !_recording; _shortcutMessage = nil; [self renderShortcut];
}
- (void)cancelRecording {
    if (!_recording) return;
    _recording = NO; _shortcutMessage = _hotkey ? nil : @"The current shortcut is unavailable. Click to record another one.";
    [self renderShortcut];
}
- (void)resetShortcut:(id)sender { [self applyShortcut:Shortcut.standard save:YES]; }
- (void)closeSettings:(id)sender {
    [self cancelRecording]; [self leave:NO]; [_setup close];
}
- (void)returnToMac:(id)sender { [self leave:YES]; }
- (void)disconnectDevice:(id)sender {
    [self leave:NO]; [_link endSession]; [self update];
}
- (void)closeFront:(id)sender {
    if (_setup.attachedSheet) [_setup endSheet:_setup.attachedSheet];
    else if (_active) [self returnToMac:sender]; else [self closeSettings:sender];
}
- (void)editMappings:(id)sender {
    [self cancelRecording]; [_mappingEditor showForWindow:_setup shortcut:_binding];
}
- (void)changeLanguage:(NSString *)language {
    [_prefs setObject:@[language] forKey:@"AppleLanguages"];
    if ([AppLanguageCode() isEqual:language]) return;
    SelectAppLanguage(language);
    [_settings localize];
    _mappingEditor = [MappingEditor new];
    _sendingLabel.stringValue = AppText(@"Sending input to");
    _quitCapture.title = AppText(@"Quit TabRelay");
    _backToMac.title = AppText(@"Back to Mac");
    [self buildMenus];
    [self updateMenuShortcuts];
    [self updateRoutingLabel];
    [self updatePointerFeedback];
    [self renderShortcut];
}
- (void)primary:(id)sender {
    if (_link.target.isPaired || _requested) [self toggle:sender]; else [self pair:sender];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *savedLanguage = [[defaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier][@"AppleLanguages"] firstObject];
    SelectAppLanguage(savedLanguage ?: AppLanguageCode());
    registerInputDefaults(defaults);
    _link = [DeviceLink new]; _keyboard = [MappedKeyboard new]; _mappingEditor = [MappingEditor new]; _pointer = [PointerCapture new];
    _link.legacyMouseReports = legacyMouseForAddress(defaults,[defaults stringForKey:@"SelectedTablet"]);
    _pointer.smoothMovement = [NSUserDefaults.standardUserDefaults boolForKey:@"SmoothPointerMovement"];
    _pointer.lowLatency = [NSUserDefaults.standardUserDefaults boolForKey:@"LowLatencyPointer"];
    _pointer.pointerRateCap = [NSUserDefaults.standardUserDefaults integerForKey:@"PointerRateCap"];
    NSInteger sensitivity = [NSUserDefaults.standardUserDefaults integerForKey:@"TrackpadSensitivity"];
    if (sensitivity >= 1 && sensitivity <= 3) _pointer.trackpadSensitivity = sensitivity;
    [self loadMouseIntervals:NSUserDefaults.standardUserDefaults];
    NSRunningApplication *current = NSRunningApplication.currentApplication;
    for (NSRunningApplication *other in [NSRunningApplication runningApplicationsWithBundleIdentifier:current.bundleIdentifier]) {
        if (other.processIdentifier == current.processIdentifier || other.isTerminated) continue;
        if ([other.launchDate compare:current.launchDate] == NSOrderedAscending) {
            [other activateWithOptions:0]; [NSApp terminate:nil]; return;
        }
    }
    [self buildWindows]; [self buildMenus];
    EventTypeSpec specs[] = {{kEventClassKeyboard,kEventHotKeyPressed},{kEventClassKeyboard,kEventHotKeyReleased}};
    InstallEventHandler(GetEventDispatcherTarget(),hotkey,2,specs,(__bridge void *)self,&_handler);
    _binding = [Shortcut loadFromDefaults:NSUserDefaults.standardUserDefaults];
    [self applyShortcut:_binding save:NO];
    __weak App *weakSelf = self;
    _link.acceptNewPair = ^BOOL(IOBluetoothDevice *device) {
        App *app = weakSelf;
        NSString *address = device.addressString;
        if (!app || !address || !app->_beforePairing || [app->_beforePairing containsObject:address]) return NO;
        app->_beforePairing = nil; app->_pairingMacName = nil;
        saveMouseFormat(NSUserDefaults.standardUserDefaults,address,app->_link.legacyMouseReports);
        [NSUserDefaults.standardUserDefaults setObject:address forKey:@"SelectedTablet"];
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refresh:nil]; });
        return YES;
    };
    // The raw-mouse and system-pointer sources can trade the pointer many times a second while
    // the trackpad drives the system pointer, so only display a source that has settled.
    _pointer.sourceChanged = ^{
        App *app = weakSelf;
        if (!app) return;
        [app->_feedbackTimer invalidate];
        app->_feedbackTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:NO block:^(NSTimer *timer) {
            App *owner = weakSelf;
            if (owner && timer == owner->_feedbackTimer) {
                owner->_feedbackTimer = nil;
                [owner updatePointerFeedback];
            }
        }];
    };
    _pointer.usesWideMouseReports = ^BOOL{ App *app = weakSelf; return app && app->_link.wideMouseReports; };
    _pointer.tryMotion = ^BOOL(NSData *report){ App *app = weakSelf; return app && [app->_link tryPointerMotion:report]; };
    _link.motionWritable = ^{ App *app = weakSelf; if (app) [app->_pointer flushMotion]; };
    _pointer.send = ^(NSData *report){ App *app = weakSelf; if (app) [app->_link sendPointer:report]; };
    _link.changed = ^{ dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf update]; }); };
    NSEventMask events = NSEventMaskKeyDown | NSEventMaskKeyUp | NSEventMaskFlagsChanged | NSEventMaskMouseMoved |
        NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged |
        NSEventMaskRightMouseDown | NSEventMaskRightMouseUp | NSEventMaskRightMouseDragged |
        NSEventMaskOtherMouseDown | NSEventMaskOtherMouseUp | NSEventMaskOtherMouseDragged | NSEventMaskScrollWheel;
    _monitor = [NSEvent addLocalMonitorForEventsMatchingMask:events
        handler:^NSEvent *(NSEvent *e) { return [weakSelf handle:e]; }];
    _sleepObserver = [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceWillSleepNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){ [weakSelf sleeping]; }];
    [self refresh:nil];
    // Publish unconditionally: a host that pairs while the keyboard service is absent caches an
    // SDP record without it and will never open the HID channels.
    [_link publish];
    [self update]; [self show:nil];
}
- (void)show:(id)sender {
    [self leave:NO]; [NSApp activateIgnoringOtherApps:YES]; [_setup makeKeyAndOrderFront:nil];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (!_active && !_requested) [self show:nil]; return YES;
}
- (void)enable:(id)sender {
    if (!_link.target) {
        NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"SelectedTablet"];
        IOBluetoothDevice *device = saved.length ? [IOBluetoothDevice deviceWithAddressString:saved] : nil;
        if (device.isPaired) [self selectLinkTarget:device];
    }
    if ([_link publish]) [self refresh:nil];
    [self update];
}
- (void)pair:(id)sender {
    _pairingMacName = nil; [self leave:NO];
    NSMutableSet *existing = [NSMutableSet set];
    for (IOBluetoothDevice *d in IOBluetoothDevice.pairedDevices) if (d.addressString) [existing addObject:d.addressString];
    _beforePairing = existing;
    // Publish the new-device format before the new host can fetch the descriptor.
    [self useLegacyMouseReports:legacyMouseForAddress(NSUserDefaults.standardUserDefaults,nil)];
    if (![_link publish]) {
        _beforePairing = nil;
        [self refresh:nil];
        return;
    }
    IOBluetoothHostController *controller = IOBluetoothHostController.defaultController;
    [controller setClassOfDevice:(controller.classOfDevice & 0xffe000) | 0x05c0 forTimeInterval:90];
    _pairingMacName = [controller.nameAsString copy] ?: @"Mac";
    [self update];
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.BluetoothSettings"]];
}
- (void)refresh:(id)sender {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"SelectedTablet"];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableArray *devices = [NSMutableArray array], *newDevices = [NSMutableArray array];
    IOBluetoothDevice *selected = nil;
    for (IOBluetoothDevice *device in IOBluetoothDevice.pairedDevices) {
        NSString *address = device.addressString;
        if (!address.length || [seen containsObject:address]) continue;
        [seen addObject:address]; [devices addObject:device];
        if ([address isEqual:saved]) selected = device;
        if (_beforePairing && ![_beforePairing containsObject:address]) [newDevices addObject:device];
    }
    _pairedDevices = [devices copy];
    if (newDevices.count == 1) { [self chooseDevice:newDevices.firstObject]; return; }
    _selectedAddress = [selected.addressString copy];
    if (!_beforePairing) [self selectLinkTarget:selected];
    [self update];
}
- (void)chooseDevice:(IOBluetoothDevice *)device {
    [self leave:NO];
    _selectedAddress = [device.addressString copy];
    if (_beforePairing && device.addressString && ![_beforePairing containsObject:device.addressString])
        saveMouseFormat(NSUserDefaults.standardUserDefaults,device.addressString,_link.legacyMouseReports);
    _beforePairing = nil; _pairingMacName = nil;
    if (device) [NSUserDefaults.standardUserDefaults setObject:device.addressString forKey:@"SelectedTablet"];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:@"SelectedTablet"];
    [self selectLinkTarget:device]; [self update];
}
- (void)toggle:(id)sender {
    if (_active || _requested) { [self leave:YES]; return; }
    if (_setup.attachedSheet) [_setup endSheet:_setup.attachedSheet];
    if (_beforePairing) {
        _beforePairing = nil;
        [self refresh:nil]; // Restore the selected host's format if pairing was cancelled.
    }
    _pairingMacName = nil;
    if (!_link.published) [self enable:nil];
    if (!_link.target.isPaired || !_link.published) { [self show:nil]; return; }
    _previous = NSWorkspace.sharedWorkspace.frontmostApplication;
    _requested = YES;
    if (!_link.ready) [_link connect];
    [self update];
}
- (void)update {
    if (_exiting) return;
    if (_active && !_link.ready) [self leave:YES];
    if (_requested && _link.ready) {
        _requested = NO; _active = YES; [_keyboard reset];
        _keyboard.commandMAsHome = [_prefs boolForKey:@"CommandMHome"];
        _keyboard.rules = _mappingEditor.rules;
        _deviceFeedback.stringValue = @"";
        _keyboard.escapeAsBack = [_prefs boolForKey:@"EscapeAsBack"];
        [self updateMenuShortcuts];
        _keyboard.commandAsControl = [_prefs boolForKey:@"MapCommandToControl"];
        _heldAtEntry = modifiersForFlags(NSEvent.modifierFlags);
        _destination.stringValue = _link.target.nameOrAddress;
        [NSApp activateIgnoringOtherApps:YES]; [_capture makeKeyAndOrderFront:nil];
    }
    if (_requested && !_link.ready && !_link.connecting) _requested = NO;
    if (_shortcutWaitingForConnection && !_requested) {
        _shortcutWaitingForConnection = NO;
        _lastShortcutAction = _active ? @"Shortcut received · Switched to device"
            : @"Shortcut received · Check the device and connection";
        [self renderShortcut];
    }
    [self updateRoutingLabel];
    [self renderSettings];
}
- (NSString *)currentInputTarget {
    return (_active ? _link.target.nameOrAddress : nil) ?: AppText(@"This Mac");
}
- (void)updateRoutingLabel {
    _item.button.title = _requested ? AppText(@" Connecting") : (_active ? AppText(@" Device") : @" Mac");
    _item.button.toolTip = [AppText(@"Input target · ") stringByAppendingString:[self currentInputTarget]];
}
- (void)updateMenuShortcuts {
    _menuClose.keyEquivalent = _active ? @"" : @"w";
    _menuQuit.keyEquivalent = _active ? @"" : @"q";
    _menuSettings.keyEquivalent = _active ? @"" : @",";
}
- (void)leave:(BOOL)restore {
    BOOL wasActive = _active, wasRequested = _requested;
    _active = NO; _requested = NO;
    [self updateMenuShortcuts];
    [_gestures reset];
    _gestures.onTwoFingerTap = nil; _gestures.onVerticalSwipe = nil;
    _pointer.onMiddleClick = nil;
    _gestures.onSingleFingerMove = nil;
    _gestures.onSingleFingerEnd = nil;
    _gestures.hidden = YES; [_pointer stop];
    if (wasActive) { [_keyboard reset]; [_link sendReport:_keyboard.report]; [_capture orderOut:nil]; }
    if (wasRequested && _link.connecting) [_link cancelConnection];
    if (restore && wasActive && _previous && !_previous.isTerminated &&
        _previous.processIdentifier != NSProcessInfo.processInfo.processIdentifier) {
        [_previous activateWithOptions:0];
    }
    _previous = nil;
    [self updateRoutingLabel];
    if (wasActive || wasRequested) [self update];
}
- (void)applicationDidBecomeActive:(NSNotification *)note {
    if (_beforePairing && _settings) [self refresh:nil];
    [self startSharedPointerIfReady];
}
- (void)applicationDidResignActive:(NSNotification *)note { if (_active) [self leave:NO]; }
- (void)windowDidBecomeKey:(NSNotification *)note {
    if (note.object != _capture || !_active) return;
    [self renderShortcut];
    [self startSharedPointerIfReady];
}
- (void)startSharedPointerIfReady {
    // App activation and key-window notification can arrive in either order.
    if (!_active || !_capture.isKeyWindow || !NSApp.isActive || _pointer.active) return;
    _pointer.shareMouse = [_prefs boolForKey:@"ShareExternalMouse"];
    _pointer.shareTrackpad = [_prefs boolForKey:@"ShareTouchpad"];
    if (!_pointer.shareMouse && !_pointer.shareTrackpad) {
        _captureHint.stringValue = [NSString stringWithFormat:AppText(@"Keyboard only. Press %@ to return."),_binding.display];
        return;
    }
    _pointer.rawMouseMovement = [_prefs boolForKey:@"RawMouseMovement"];
    _pointer.trackpadContacts = [_prefs boolForKey:@"TrackpadContacts"];
    if (![_pointer startInWindow:_capture]) {
        _captureHint.stringValue = AppText(@"Keyboard connected. Trackpad unavailable. Click Back to Mac to return.");
        return;
    }
    __weak App *weakSelf = self;
    void (^back)(void) = ^{ [weakSelf sendNavigationKey:kVK_Escape]; };
    if (_pointer.shareMouse && [_prefs boolForKey:@"MiddleClickBack"]) _pointer.onMiddleClick = back;
    if (_pointer.shareTrackpad) {
        if (_pointer.trackpadContacts) {
            __weak PointerCapture *pointer = _pointer;
            _gestures.onSingleFingerMove = ^(double x,double y){ [pointer moveTrackpadByX:x y:y]; };
            _gestures.onSingleFingerEnd = ^(NSTimeInterval time){ [pointer endTrackpadContactAtTime:time]; };
        }
        NSString *tapMode = twoFingerBackMode(_prefs);
        _gestures.requiresDoubleTap = [tapMode isEqual:@"double"];
        if (![tapMode isEqual:@"off"]) _gestures.onTwoFingerTap = back;
        if ([_prefs boolForKey:@"ThreeFingerNavigation"]) {
            _gestures.onVerticalSwipe = ^(BOOL up){ [weakSelf sendNavigationKey:up ? kVK_Tab : kVK_ANSI_H]; };
        }
        _gestures.hidden = !(_gestures.onSingleFingerMove || _gestures.onTwoFingerTap || _gestures.onVerticalSwipe);
    }
    [self updatePointerFeedback];
}
- (BOOL)sendNavigationKey:(unsigned short)key {
    if (!_active || !_capture.isKeyWindow || !_link.ready) return NO;
    NSData *held = _keyboard.report;
    const uint8_t *bytes = held.bytes;
    // A navigation shortcut must not release and then retype a physical key.
    for (NSUInteger i = 2; i < held.length; i++) if (bytes[i]) return NO;
    Keyboard *navigation = [Keyboard new];
    navigation.modifiers = 8;
    NSData *meta = navigation.report;
    [navigation setKey:key pressed:YES];
    return [_link sendReport:meta] && [_link sendReport:navigation.report] &&
        [_link sendReport:meta] && [_link sendReport:held];
}
- (void)windowDidResignKey:(NSNotification *)note {
    if (note.object == _setup) { [self cancelRecording]; }
    if (note.object == _capture && _active) [self leave:NO];
}
- (void)windowWillClose:(NSNotification *)note {
    if (note.object == _setup) { [self cancelRecording]; if (_requested) [self leave:NO]; }
    if (note.object == _capture && _active) [self leave:YES];
}
- (void)sleeping { [self leave:NO]; [_link disconnect]; [self update]; }
- (NSEvent *)handle:(NSEvent *)e {
    if (e.type != NSEventTypeKeyDown && e.type != NSEventTypeKeyUp && e.type != NSEventTypeFlagsChanged) {
        if (_active && !_gestures.hidden) {
            if ([_gestures consumeSecondaryClick:e]) return nil;
            if (e.type == NSEventTypeScrollWheel && e.phase != NSEventPhaseNone) {
                if (e.scrollingDeltaX || e.scrollingDeltaY) [_gestures noteScroll];
                if (_gestures.trackingThree) return nil;
            }
        }
        return [_pointer consume:e] ? nil : e;
    }
    if (_recording && _setup.isKeyWindow && e.type == NSEventTypeKeyDown) {
        if (e.isARepeat) return nil;
        if (e.keyCode == kVK_Escape) { [self cancelRecording]; return nil; }
        Shortcut *candidate = [Shortcut fromEvent:e];
        if (candidate) [self applyShortcut:candidate save:YES];
        else {
            _shortcutMessage = @"Choose a key with ⌘, ⌃ or ⌥. ⌘Q and ⌘W are unavailable as global switches.";
            [self renderShortcut];
        }
        return nil;
    }
    if (e.type == NSEventTypeKeyUp && e.keyCode == _binding.code && _consumeShortcutUp) {
        _consumeShortcutUp = NO; return nil;
    }
    if (_hotkey && e.type == NSEventTypeKeyDown && [_binding matchesEvent:e]) {
        _consumeShortcutUp = YES;
        if (!e.isARepeat) [self performShortcut];
        return nil;
    }
    if (!_active || !_capture.isKeyWindow || !_link.ready) return e;
    if (e.type == NSEventTypeKeyDown && e.isARepeat) return nil;
    uint8_t physical = modifiersForFlags(e.modifierFlags);
    _heldAtEntry &= physical;
    _keyboard.physicalModifiers = physical & ~_heldAtEntry;
    if (e.type == NSEventTypeFlagsChanged && e.keyCode == kVK_CapsLock) {
        // macOS reports Caps Lock as a latched flag. Pulse it once per transition.
        NSData *held = _keyboard.report;
        [_keyboard setKey:kVK_CapsLock pressed:YES];
        if ([_link sendReport:_keyboard.report]) [_link sendReport:held];
        [_keyboard setKey:kVK_CapsLock pressed:NO];
    } else {
        if (e.type != NSEventTypeFlagsChanged) [_keyboard setKey:e.keyCode pressed:e.type == NSEventTypeKeyDown];
        [_link sendReport:_keyboard.report];
    }
    return nil;
}
- (void)quit:(id)sender { [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)note {
    _exiting = YES; [_settings invalidate]; [_feedbackTimer invalidate]; [self leave:NO]; [_link stop];
    if (_hotkey) UnregisterEventHotKey(_hotkey);
    if (_handler) RemoveEventHandler(_handler);
    if (_monitor) [NSEvent removeMonitor:_monitor];
    if (_sleepObserver) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:_sleepObserver];
    if (_item) [NSStatusBar.systemStatusBar removeStatusItem:_item];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) App *delegate = [App new]; application.delegate = delegate;
        [application run];
        (void)delegate;
    }
    return 0;
}
