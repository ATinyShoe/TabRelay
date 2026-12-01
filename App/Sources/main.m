#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#import "MappingEditor.h"
#import "Shortcut.h"
#import "PointerCapture.h"
#import "GestureSurface.h"
#import "DeviceLink.h"

static const UInt32 hotkeySignature = 'KRly';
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
    NSPopUpButton *_devices, *_languages, *_deviceLanguage, *_pointerSources;
    NSMenu *_sourceMenu;
    NSTextField *_status, *_destination, *_shortcutHint, *_captureHint, *_routeLabel, *_deviceFeedback;
    NSImageView *_statusIcon;
    NSMenuItem *_menuToggle, *_menuClose, *_menuQuit, *_menuSettings;
    Shortcut *_binding;
    PointerCapture *_pointer;
    NSButton *_mapCommand, *_sharePointer, *_pairOther, *_escapeBack, *_gestureAccess;
    NSSet<NSString *> *_beforePairing;
    NSString *_pairingHint;
    NSString *_shortcutMessage;
    UInt32 _bindingID;
    BOOL _systemShortcutHeld, _consumeShortcutUp;
    NSTimeInterval _lastShortcut;
    NSString *_lastShortcutAction;
    GestureSurface *_gestures;
    NSControlStateValue _gestureTapState;
    BOOL _recording;
    NSStatusItem *_item;
    NSButton *_start, *_record, *_disconnect;
    NSRunningApplication *_previous;
    DeviceLink *_link;
    MappedKeyboard *_keyboard;
    MappingEditor *_mappingEditor;
    id _monitor, _sleepObserver;
    EventHotKeyRef _hotkey;
    EventHandlerRef _handler;
    BOOL _active, _requested, _exiting;
    NSUInteger _inputSession;
    uint8_t _heldAtEntry;
}
- (void)buildWindows {
    _setup = windowWithSize(526,639,@"TabRelay"); _setup.delegate = self;
    NSView *root = _setup.contentView;
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0,38,526,601)];
    [root addSubview:v];
    headerIcon(v,NSMakeRect(25,532,50,50),@"keyboard");
    label(v,NSMakeRect(89,553,274,31),NSLocalizedString(@"Connection settings", nil),25,NSFontWeightBold,NSColor.labelColor);
    _routeLabel = label(v,NSMakeRect(90,532,405,20),NSLocalizedString(@"Input target · This Mac", nil),13,NSFontWeightRegular,NSColor.secondaryLabelColor);

    _languages = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(364,555,140,29) pullsDown:NO];
    for (NSString *choice in @[NSLocalizedString(@"System default",nil), @"简体中文", @"English"]) [_languages addItemWithTitle:choice];
    NSDictionary *domain = [NSUserDefaults.standardUserDefaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
    NSArray *preferred = domain[@"AppleLanguages"];
    NSString *first = [preferred isKindOfClass:NSArray.class] ? preferred.firstObject : nil;
    if ([first hasPrefix:@"zh"]) [_languages selectItemAtIndex:1];
    else if ([first hasPrefix:@"en"]) [_languages selectItemAtIndex:2];
    _languages.target = self; _languages.action = @selector(changeLanguage:);
    [_languages setAccessibilityLabel:@"Language / 语言"]; [v addSubview:_languages];
    NSTextField *languageLabel = label(v,NSMakeRect(369,532,130,19),@"Language / 语言",11,NSFontWeightRegular,NSColor.secondaryLabelColor);
    languageLabel.alignment = NSTextAlignmentRight;

    NSView *device = panel(v,NSMakeRect(24,363,478,152),NSColor.controlBackgroundColor).contentView;
    label(device,NSMakeRect(16,112,190,24),NSLocalizedString(@"Device", nil),15,NSFontWeightSemibold,NSColor.labelColor);
    _pairOther = textButton(device,NSMakeRect(350,111,110,26),NSLocalizedString(@"Pair device ↗", nil),self,@selector(pair:));
    _devices = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(13,72,341,32) pullsDown:NO];
    [_devices addItemWithTitle:NSLocalizedString(@"Choose a paired device", nil)];
    [_devices setAccessibilityLabel:NSLocalizedString(@"Device", nil)]; _devices.target = self; _devices.action = @selector(select:);
    [device addSubview:_devices];
    button(device,NSMakeRect(360,72,100,32),NSLocalizedString(@"Refresh", nil),self,@selector(refresh:));
    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(16,61,442,1)]; line.boxType = NSBoxSeparator; [device addSubview:line];
    _statusIcon = [NSImageView imageViewWithImage:symbol(@"info.circle",15)];
    _statusIcon.frame = NSMakeRect(16,33,17,17); [device addSubview:_statusIcon];
    _status = label(device,NSMakeRect(42,7,413,44),@"",12,NSFontWeightRegular,NSColor.secondaryLabelColor);

    _disconnect = textButton(device,NSMakeRect(365,22,94,27),NSLocalizedString(@"Disconnect", nil),self,@selector(disconnectDevice:));
    _disconnect.hidden = YES;

    NSView *keys = panel(v,NSMakeRect(24,238,478,110),NSColor.controlBackgroundColor).contentView;
    label(keys,NSMakeRect(16,70,205,26),NSLocalizedString(@"Switch shortcut", nil),15,NSFontWeightSemibold,NSColor.labelColor);
    _record = button(keys,NSMakeRect(299,62,162,35),@"",self,@selector(recordShortcut:));
    _record.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    _record.toolTip = NSLocalizedString(@"Click, then press your new shortcut", nil); [_record setAccessibilityLabel:NSLocalizedString(@"Record switch shortcut", nil)];
    _shortcutHint = label(keys,NSMakeRect(16,10,343,43),@"",12,NSFontWeightRegular,NSColor.secondaryLabelColor);
    textButton(keys,NSMakeRect(364,15,94,25),NSLocalizedString(@"Use default", nil),self,@selector(resetShortcut:));

    NSView *input = panel(v,NSMakeRect(24,74,478,150),NSColor.controlBackgroundColor).contentView;
    label(input,NSMakeRect(16,115,210,23),NSLocalizedString(@"Device input", nil),15,NSFontWeightSemibold,NSColor.labelColor);
    textButton(input,NSMakeRect(313,112,144,28),NSLocalizedString(@"Key mappings…", nil),self,@selector(editMappings:));
    _mapCommand = [NSButton checkboxWithTitle:NSLocalizedString(@"Map Command to Ctrl", nil) target:self action:@selector(inputOptions:)];
    _mapCommand.frame = NSMakeRect(14,82,224,25); [input addSubview:_mapCommand];
    _sharePointer = [NSButton checkboxWithTitle:NSLocalizedString(@"Share trackpad", nil) target:self action:@selector(inputOptions:)];
    _sharePointer.frame = NSMakeRect(280,82,176,25); [input addSubview:_sharePointer];
    _mapCommand.state = [NSUserDefaults.standardUserDefaults boolForKey:@"MapCommandToControl"];
    _sharePointer.state = [NSUserDefaults.standardUserDefaults boolForKey:@"ShareTrackpad"];
    _escapeBack = [NSButton checkboxWithTitle:NSLocalizedString(@"Esc sends Android Back",nil) target:self action:@selector(inputOptions:)];
    _escapeBack.frame = NSMakeRect(14,48,260,25);
    _escapeBack.toolTip = NSLocalizedString(@"⌘Esc goes back on Android. Enable this to use Esc alone as well.",nil);
    _escapeBack.state = [NSUserDefaults.standardUserDefaults boolForKey:@"EscapeAsBack"];
    [input addSubview:_escapeBack];
    _gestureAccess = textButton(input,NSMakeRect(269,46,191,28),NSLocalizedString(@"Gesture access…",nil),self,@selector(openGestureAccess:));
    NSString *deviceLanguageLabel = NSLocalizedString(@"Device language · ⌥Space sends",nil);
    label(input,NSMakeRect(16,11,245,23),deviceLanguageLabel,13,NSFontWeightRegular,NSColor.labelColor);
    _deviceLanguage = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(268,9,190,29) pullsDown:NO];
    for (NSString *title in @[NSLocalizedString(@"Keep Option + Space",nil), @"Ctrl + Space", @"Shift + Space", @"Shift"]) {
        [_deviceLanguage addItemWithTitle:title];
    }
    [_deviceLanguage setAccessibilityLabel:deviceLanguageLabel];
    _deviceLanguage.target = self; _deviceLanguage.action = @selector(changeDeviceLanguage:);
    [input addSubview:_deviceLanguage];

    NSString *sourceLabel = NSLocalizedString(@"Pointer input",nil);
    label(root,NSMakeRect(26,68,230,22),sourceLabel,13,NSFontWeightMedium,NSColor.labelColor);
    _pointerSources = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(274,66,228,29) pullsDown:NO];
    [_pointerSources addItemsWithTitles:@[NSLocalizedString(@"System pointer",nil),
        NSLocalizedString(@"Trackpad contacts",nil),NSLocalizedString(@"Raw mouse",nil)]];
    [_pointerSources selectItemAtIndex:_pointer.preferredSource];
    [_pointerSources setAccessibilityLabel:sourceLabel];
    _pointerSources.target = self; _pointerSources.action = @selector(changePointerSource:);
    [root addSubview:_pointerSources];
    NSButton *quit = textButton(root,NSMakeRect(19,22,105,30),NSLocalizedString(@"Quit TabRelay", nil),self,@selector(quit:));
    quit.contentTintColor = NSColor.secondaryLabelColor;
    button(root,NSMakeRect(264,18,90,35),NSLocalizedString(@"Close", nil),self,@selector(closeSettings:));
    _start = button(root,NSMakeRect(359,18,146,35),NSLocalizedString(@"Pair device", nil),self,@selector(primary:));
    _start.bezelColor = accent();

    _capture = windowWithSize(435,187,@"TabRelay"); _capture.delegate = self; _capture.acceptsMouseMovedEvents = YES;
    NSView *c = _capture.contentView;
    headerIcon(c,NSMakeRect(22,113,50,50),@"keyboard.fill");
    label(c,NSMakeRect(85,143,326,22),NSLocalizedString(@"Sending input to", nil),13,NSFontWeightMedium,NSColor.secondaryLabelColor);
    _destination = label(c,NSMakeRect(84,111,330,31),@"",22,NSFontWeightSemibold,NSColor.labelColor);
    _destination.lineBreakMode = NSLineBreakByTruncatingTail; _destination.maximumNumberOfLines = 1;
    _captureHint = label(c,NSMakeRect(23,68,391,38),@"",12,NSFontWeightRegular,NSColor.secondaryLabelColor);
    _deviceFeedback = label(c,NSMakeRect(23,44,391,20),@"",12,NSFontWeightMedium,NSColor.secondaryLabelColor);
    NSButton *quitCapture = textButton(c,NSMakeRect(17,12,105,30),NSLocalizedString(@"Quit TabRelay", nil),self,@selector(quit:));
    quitCapture.contentTintColor = NSColor.secondaryLabelColor;
    NSButton *back = button(c,NSMakeRect(283,11,132,33),NSLocalizedString(@"Back to Mac", nil),self,@selector(returnToMac:));
    back.bezelColor = accent();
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
    _menuSettings = [self add:NSLocalizedString(@"Connection settings…", nil) action:@selector(show:) key:@"," to:appMenu];
    _menuClose = [self add:NSLocalizedString(@"Close window", nil) action:@selector(closeFront:) key:@"w" to:appMenu];
    [appMenu addItem:NSMenuItem.separatorItem];
    _menuQuit = [self add:NSLocalizedString(@"Quit TabRelay", nil) action:@selector(quit:) key:@"q" to:appMenu];

    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.button.image = symbol(@"keyboard",13); _item.button.imagePosition = NSImageLeading;
    NSMenu *menu = [NSMenu new];
    _menuToggle = [self add:NSLocalizedString(@"Switch input target", nil) action:@selector(toggle:) key:@"" to:menu];
    [self add:NSLocalizedString(@"Connection settings…", nil) action:@selector(show:) key:@"" to:menu];
    NSMenuItem *source = [menu addItemWithTitle:NSLocalizedString(@"Pointer input",nil) action:nil keyEquivalent:@""];
    _sourceMenu = [NSMenu new]; source.submenu = _sourceMenu;
    NSArray *sources = _pointerSources.itemTitles;
    for (NSInteger i = 0; i < (NSInteger)sources.count; i++) {
        NSMenuItem *choice = [self add:sources[i] action:@selector(changePointerSource:) key:@"" to:source.submenu];
        choice.tag = i;
        choice.state = i == _pointer.preferredSource ? NSControlStateValueOn : NSControlStateValueOff;
    }
    NSMenuItem *smooth = [self add:NSLocalizedString(@"Smooth pointer movement", nil) action:@selector(toggleSmoothing:) key:@"" to:menu];
    smooth.state = _pointer.smoothMovement ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:NSMenuItem.separatorItem];
    [self add:NSLocalizedString(@"Quit TabRelay", nil) action:@selector(quit:) key:@"" to:menu];
    _item.menu = menu;
}
- (void)changePointerSource:(id)sender {
    if (_active) [self leave:YES];
    NSInteger selected = sender == _pointerSources ? _pointerSources.indexOfSelectedItem : [sender tag];
    _pointer.preferredSource = selected;
    [NSUserDefaults.standardUserDefaults setInteger:selected forKey:@"PointerInputSource"];
    [_pointerSources selectItemAtIndex:selected];
    for (NSMenuItem *choice in _sourceMenu.itemArray)
        choice.state = choice.tag == selected ? NSControlStateValueOn : NSControlStateValueOff;
}
- (void)updatePointerFeedback {
    if (!_active || _pointer.preferredSource == PointerSourceSystem) return;
    if (_pointer.activeSource == PointerSourceMouse) _deviceFeedback.stringValue = NSLocalizedString(@"Raw mouse input",nil);
    else if (_pointer.activeSource == PointerSourceTrackpad) _deviceFeedback.stringValue = NSLocalizedString(@"Trackpad contact input",nil);
    else if (_pointer.preferredSource == PointerSourceTrackpad) _deviceFeedback.stringValue = NSLocalizedString(@"Waiting for trackpad contact · Using system pointer",nil);
    else _deviceFeedback.stringValue = NSLocalizedString(@"Raw mouse unavailable · Using system pointer",nil);
}
- (void)toggleSmoothing:(NSMenuItem *)sender {
    _pointer.smoothMovement = !_pointer.smoothMovement;
    sender.state = _pointer.smoothMovement ? NSControlStateValueOn : NSControlStateValueOff;
    [NSUserDefaults.standardUserDefaults setBool:_pointer.smoothMovement forKey:@"SmoothPointerMovement"];
}
- (void)renderShortcut {
    NSString *show = _binding.display;
    _record.title = _recording ? NSLocalizedString(@"Press shortcut…", nil) : show;
    _record.contentTintColor = _recording ? accent() : nil;
    _menuToggle.title = _hotkey ? [NSString stringWithFormat:NSLocalizedString(@"Switch input target  %@", nil),show] : NSLocalizedString(@"Switch input target", nil);
    _shortcutHint.stringValue = _shortcutMessage ?: (_recording ? NSLocalizedString(@"Press a new shortcut, or Esc to cancel.", nil) : (_lastShortcutAction ?: NSLocalizedString(@"Click the shortcut to change it.", nil)));
    _shortcutHint.textColor = _shortcutMessage ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    if (_pointer.active) return;
    _captureHint.stringValue = _hotkey ? [NSString stringWithFormat:NSLocalizedString(@"Press %@ or click Back to Mac to finish.", nil),show] : NSLocalizedString(@"Click Back to Mac to finish.", nil);
}
- (void)applyShortcut:(Shortcut *)shortcut save:(BOOL)save {
    BOOL same = _hotkey && _binding.code == shortcut.code && _binding.modifiers == shortcut.modifiers;
    if (!same) {
        EventHotKeyRef next = NULL;
        EventHotKeyID identifier = {hotkeySignature, _bindingID + 1};
        OSStatus err = _handler ? RegisterEventHotKey(shortcut.code,shortcut.modifiers,identifier,
            GetEventDispatcherTarget(),kEventHotKeyExclusive,&next) : eventNotHandledErr;
        if (err || !next) {
            _shortcutMessage = _hotkey ? NSLocalizedString(@"That combination is unavailable. Your previous shortcut still works.", nil) : NSLocalizedString(@"That shortcut is unavailable. Click to record another one.", nil);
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
    if (returning) _lastShortcutAction = NSLocalizedString(@"Shortcut received · Back on Mac", nil);
    else if (_active) _lastShortcutAction = NSLocalizedString(@"Shortcut received · Switched to device", nil);
    else if (_requested) _lastShortcutAction = NSLocalizedString(@"Shortcut received · Connecting", nil);
    else _lastShortcutAction = NSLocalizedString(@"Shortcut received · Check the device and connection", nil);
    [self renderShortcut];
}
- (void)recordShortcut:(id)sender {
    _recording = !_recording; _shortcutMessage = nil; [self renderShortcut];
}
- (void)cancelRecording {
    if (!_recording) return;
    _recording = NO; _shortcutMessage = _hotkey ? nil : NSLocalizedString(@"The current shortcut is unavailable. Click to record another one.", nil);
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
- (void)changeLanguage:(NSPopUpButton *)sender {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    NSArray *oldValue = [defaults persistentDomainForName:bundleID][@"AppleLanguages"];
    NSInteger choice = sender.indexOfSelectedItem;
    if (choice == 0) [defaults removeObjectForKey:@"AppleLanguages"];
    else [defaults setObject:@[choice == 1 ? @"zh-Hans" : @"en"] forKey:@"AppleLanguages"];
    [defaults synchronize];
    // Reopen after this process releases its hotkey and Bluetooth channels. Bundle localization
    // and AppKit's own menu strings are both selected at process startup.
    NSTask *reopen = [NSTask new]; reopen.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    reopen.arguments = @[@"-c", @"while kill -0 \"$1\" 2>/dev/null; do sleep 0.15; done; exec /usr/bin/open \"$2\"",
        @"TabRelay", @(NSProcessInfo.processInfo.processIdentifier).stringValue, NSBundle.mainBundle.bundlePath];
    NSError *error = nil;
    if ([reopen launchAndReturnError:&error]) { [NSApp terminate:nil]; return; }
    if (oldValue) [defaults setObject:oldValue forKey:@"AppleLanguages"]; else [defaults removeObjectForKey:@"AppleLanguages"];
    [sender selectItemAtIndex:([oldValue.firstObject hasPrefix:@"zh"] ? 1 : ([oldValue.firstObject hasPrefix:@"en"] ? 2 : 0))];
    [NSApp presentError:error];
}
- (void)inputOptions:(id)sender {
    [NSUserDefaults.standardUserDefaults setBool:(_escapeBack.state == NSControlStateValueOn) forKey:@"EscapeAsBack"];
    [NSUserDefaults.standardUserDefaults setBool:(_mapCommand.state == NSControlStateValueOn) forKey:@"MapCommandToControl"];
    [NSUserDefaults.standardUserDefaults setBool:(_sharePointer.state == NSControlStateValueOn) forKey:@"ShareTrackpad"];
    [self updateGestureAccessButton];
}
- (void)updateGestureAccessButton {
    BOOL available = _gestureTapState == NSControlStateValueOn ||
        (_gestureTapState == NSControlStateValueMixed && AXIsProcessTrusted());
    _gestureAccess.hidden = _sharePointer.state != NSControlStateValueOn || available;
}
- (void)openGestureAccess:(id)sender {
    // Only an explicit click opens the system's grant flow.
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES});
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (DeviceLanguageShortcut)languageShortcutForTarget {
    NSString *address = _link.target.addressString;
    NSDictionary *settings = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"DeviceLanguageShortcuts"];
    NSNumber *saved = address ? settings[address] : nil;
    if ([saved isKindOfClass:NSNumber.class] && saved.integerValue >= DeviceLanguageUnchanged && saved.integerValue <= DeviceLanguageShift)
        return saved.integerValue;
    return DeviceLanguageControlSpace;
}
- (void)changeDeviceLanguage:(id)sender {
    NSString *address = _link.target.addressString;
    if (!address.length) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *settings = [[defaults dictionaryForKey:@"DeviceLanguageShortcuts"] mutableCopy] ?: [NSMutableDictionary new];
    settings[address] = @(_deviceLanguage.indexOfSelectedItem);
    [defaults setObject:settings forKey:@"DeviceLanguageShortcuts"];
}
- (void)primary:(id)sender {
    if (_link.target.isPaired || _requested) [self toggle:sender]; else [self pair:sender];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"MapCommandToControl":@YES, @"ShareTrackpad":@NO,
        @"SmoothPointerMovement":@YES}];
    _link = [DeviceLink new]; _keyboard = [MappedKeyboard new]; _mappingEditor = [MappingEditor new]; _pointer = [PointerCapture new];
    _pointer.smoothMovement = [NSUserDefaults.standardUserDefaults boolForKey:@"SmoothPointerMovement"];
    NSInteger source = [NSUserDefaults.standardUserDefaults integerForKey:@"PointerInputSource"];
    if (source >= PointerSourceSystem && source <= PointerSourceMouse) _pointer.preferredSource = source;
    _gestureTapState = NSControlStateValueMixed;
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
        app->_beforePairing = nil; app->_pairingHint = nil;
        [NSUserDefaults.standardUserDefaults setObject:address forKey:@"SelectedTablet"];
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refresh:nil]; });
        return YES;
    };
    _pointer.sourceChanged = ^{ [weakSelf updatePointerFeedback]; };
    _pointer.tryMotion = ^BOOL(NSData *report){ App *app = weakSelf; return app && [app->_link tryPointerMotion:report]; };
    _link.motionWritable = ^{ App *app = weakSelf; if (app) [app->_pointer flushMotion]; };
    _gestures.sharingIsActive = ^BOOL {
        App *app = weakSelf;
        return app && app->_active && app->_pointer.active && app->_link.channelsOpen && NSApp.isActive && app->_capture.isKeyWindow;
    };
    _gestures.onInterceptionLost = ^{ [weakSelf showGestureUnavailable]; };
    _gestures.onVerticalSwipe = ^(BOOL upward) {
        App *app = weakSelf;
        if (!app) return;
        NSUInteger session = app->_inputSession;
        // Return the system gesture event before doing synchronous Bluetooth I/O.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (app->_inputSession != session || app->_gestureTapState != NSControlStateValueOn || app->_gestures.hidden || !app->_gestures.sharingIsActive()) return;
            if ([app sendNavigation:upward]) app->_deviceFeedback.stringValue = upward
                ? NSLocalizedString(@"Swipe up · Sent Recents shortcut",nil) : NSLocalizedString(@"Swipe down · Sent Home shortcut",nil);
        });
    };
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
    if ([NSUserDefaults.standardUserDefaults stringForKey:@"SelectedTablet"]) [self refresh:nil];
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
        if (device.isPaired) [_link selectTarget:device];
    }
    if ([_link publish]) [self refresh:nil];
    [self update];
}
- (void)pair:(id)sender {
    _pairingHint = nil; [self enable:nil];
    if (!_link.published) return;
    NSMutableSet *existing = [NSMutableSet set];
    for (IOBluetoothDevice *d in IOBluetoothDevice.pairedDevices) if (d.addressString) [existing addObject:d.addressString];
    _beforePairing = existing;
    IOBluetoothHostController *controller = IOBluetoothHostController.defaultController;
    [controller setClassOfDevice:(controller.classOfDevice & 0xffe000) | 0x05c0 forTimeInterval:90];
    _pairingHint = [NSString stringWithFormat:NSLocalizedString(@"Choose “%@” in the device’s Bluetooth settings, confirm the pairing code, then return here.", nil),controller.nameAsString ?: @"Mac"];
    [self update];
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.BluetoothSettings"]];
}
- (void)refresh:(id)sender {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"SelectedTablet"];
    [_devices removeAllItems]; [_devices addItemWithTitle:NSLocalizedString(@"Choose a paired device", nil)];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableArray<NSMenuItem *> *newItems = [NSMutableArray array];
    for (IOBluetoothDevice *device in IOBluetoothDevice.pairedDevices) {
        NSString *address = device.addressString;
        if (!address.length || [seen containsObject:address]) continue;
        [seen addObject:address];
        NSString *suffix = [address substringFromIndex:address.length > 5 ? address.length - 5 : 0];
        [_devices.menu addItem:[[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"%@ (%@)",device.nameOrAddress,suffix] action:nil keyEquivalent:@""]];
        _devices.lastItem.representedObject = device;
        if (_beforePairing && ![_beforePairing containsObject:address]) [newItems addObject:_devices.lastItem];
        if ([saved isEqual:address]) [_devices selectItem:_devices.lastItem];
    }
    if (newItems.count) {
        _beforePairing = nil; _pairingHint = nil;
        if (newItems.count == 1) {
            [_devices selectItem:newItems.firstObject]; [self select:nil]; return;
        }
    }
    IOBluetoothDevice *selected = _devices.selectedItem.representedObject;
    if (selected || _link.target) [_link selectTarget:selected];
    [self update];
}
- (void)select:(id)sender {
    [self leave:NO];
    _beforePairing = nil; _pairingHint = nil;
    IOBluetoothDevice *device = _devices.selectedItem.representedObject;
    if (device) [NSUserDefaults.standardUserDefaults setObject:device.addressString forKey:@"SelectedTablet"];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:@"SelectedTablet"];
    [_link selectTarget:device]; [self update];
}
- (void)toggle:(id)sender {
    if (_active || _requested) { [self leave:YES]; return; }
    if (_setup.attachedSheet) [_setup endSheet:_setup.attachedSheet];
    _beforePairing = nil; _pairingHint = nil;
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
        _inputSession++;
        _requested = NO; _active = YES; [_keyboard reset];
        _keyboard.rules = _mappingEditor.rules;
        _keyboard.languageShortcut = [self languageShortcutForTarget];
        _deviceFeedback.stringValue = _keyboard.languageShortcut == DeviceLanguageUnchanged ? @"" : NSLocalizedString(@"⌥Space switches the device input language.",nil);
        _keyboard.escapeAsBack = _escapeBack.state == NSControlStateValueOn;
        [self updateMenuShortcuts];
        _keyboard.commandAsControl = _mapCommand.state == NSControlStateValueOn;
        _heldAtEntry = modifiersForFlags(NSEvent.modifierFlags);
        _destination.stringValue = _link.target.nameOrAddress;
        [NSApp activateIgnoringOtherApps:YES]; [_capture makeKeyAndOrderFront:nil];
    }
    if (_requested && !_link.ready && !_link.connecting) _requested = NO;
    [self updateRoutingLabel];
    _deviceLanguage.enabled = _link.target.addressString.length != 0;
    [_deviceLanguage selectItemAtIndex:[self languageShortcutForTarget]];
    [self updateGestureAccessButton];
    _pairOther.hidden = !_link.target.isPaired;
    _start.enabled = YES;
    if (_requested) _start.title = NSLocalizedString(@"Cancel", nil);
    else if (_link.ready) _start.title = NSLocalizedString(@"Switch to device", nil);
    else _start.title = _link.target.isPaired ? NSLocalizedString(@"Connect", nil) : NSLocalizedString(@"Pair device", nil);
    _statusIcon.contentTintColor = _link.ready ? NSColor.systemGreenColor : NSColor.secondaryLabelColor;
    _statusIcon.image = symbol(_link.ready ? @"checkmark.circle.fill" : @"info.circle",15);
    _disconnect.hidden = !_link.ready;
    NSRect statusFrame = _status.frame;
    statusFrame.size.width = _link.ready ? 312 : 413;
    _status.frame = statusFrame;
    _status.stringValue = _pairingHint ?: _link.status;
}
- (void)updateRoutingLabel {
    NSString *target = _active ? _link.target.nameOrAddress : NSLocalizedString(@"This Mac", nil);
    _routeLabel.stringValue = [NSLocalizedString(@"Input target · ", nil) stringByAppendingString:target ?: @""];
    _item.button.title = _requested ? NSLocalizedString(@" Connecting", nil) : (_active ? NSLocalizedString(@" Device", nil) : @" Mac");
    _item.button.toolTip = _routeLabel.stringValue;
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
    [_gestures stopInterception]; _gestures.onSingleFingerMove = nil; _gestures.hidden = YES; [_pointer stop];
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
    if (_beforePairing && _devices) [self refresh:nil];
    [self updateGestureAccessButton];
    [self startSharedPointerIfReady];
}
- (void)applicationDidResignActive:(NSNotification *)note { if (_active) [self leave:NO]; }
- (void)showGestureUnavailable {
    _gestureTapState = NSControlStateValueOff;
    [self updateGestureAccessButton];
    NSString *hint = AXIsProcessTrusted()
        ? NSLocalizedString(@"Gesture capture paused. Press %@ to return, then reconnect to input.",nil)
        : NSLocalizedString(@"Gestures need permission. Press %@ to return, then choose Gesture access in settings.",nil);
    _captureHint.stringValue = [NSString stringWithFormat:hint,_binding.display];
}
- (void)windowDidBecomeKey:(NSNotification *)note {
    if (note.object != _capture || !_active) return;
    [self renderShortcut];
    [self startSharedPointerIfReady];
}
- (void)startSharedPointerIfReady {
    // App activation and key-window notification can arrive in either order.
    if (!_active || !_capture.isKeyWindow || !NSApp.isActive || _pointer.active) return;
    if (_sharePointer.state == NSControlStateValueOn) {
        if ([_pointer startInWindow:_capture]) {
            BOOL trackpad = _pointer.preferredSource == PointerSourceTrackpad;
            if (trackpad) {
                __weak PointerCapture *pointer = _pointer;
                _gestures.onSingleFingerMove = ^(double x, double y) { [pointer moveTrackpadByX:x y:y]; };
            }
            BOOL intercepting = [_gestures startInterception];
            _gestures.hidden = !trackpad && !intercepting;
            [self updatePointerFeedback];
            if (!intercepting) [self showGestureUnavailable];
            else {
                _gestureTapState = NSControlStateValueOn;
                [self updateGestureAccessButton];
                _captureHint.stringValue = [NSString stringWithFormat:NSLocalizedString(@"Swipe up with three fingers for Recents, down for Home. Press %@ to return.", nil),_binding.display];
            }
        }
        else _captureHint.stringValue = NSLocalizedString(@"Keyboard connected. Trackpad unavailable. Click Back to Mac to return.", nil);
    } else _captureHint.stringValue = [NSString stringWithFormat:NSLocalizedString(@"Keyboard only. Press %@ to return and enable Share trackpad for swipes.",nil),_binding.display];
}
- (BOOL)sendNavigation:(BOOL)upward {
    NSData *held = _keyboard.report;
    const uint8_t *bytes = held.bytes;
    // A navigation shortcut must not release and then retype a physical key.
    for (NSUInteger i = 2; i < held.length; i++) if (bytes[i]) return NO;
    Keyboard *navigation = [Keyboard new];
    navigation.modifiers = 8;
    NSData *meta = navigation.report;
    [navigation setKey:upward ? kVK_Tab : kVK_ANSI_H pressed:YES];
    return [_link sendReport:meta] && [_link sendReport:navigation.report] &&
        [_link sendReport:meta] && [_link sendReport:held];
}
- (void)windowDidResignKey:(NSNotification *)note {
    if (note.object == _setup) [self cancelRecording];
    if (note.object == _capture && _active) [self leave:NO];
}
- (void)windowWillClose:(NSNotification *)note {
    if (note.object == _setup) { [self cancelRecording]; if (_requested) [self leave:NO]; }
    if (note.object == _capture && _active) [self leave:YES];
}
- (void)sleeping { [self leave:NO]; [_link disconnect]; [self update]; }
- (NSEvent *)handle:(NSEvent *)e {
    if (e.type != NSEventTypeKeyDown && e.type != NSEventTypeKeyUp && e.type != NSEventTypeFlagsChanged) {
        if (_gestures.trackingThree && e.type == NSEventTypeScrollWheel) return nil;
        return [_pointer consume:e] ? nil : e;
    }
    if (_recording && _setup.isKeyWindow && e.type == NSEventTypeKeyDown) {
        if (e.isARepeat) return nil;
        if (e.keyCode == kVK_Escape) { [self cancelRecording]; return nil; }
        Shortcut *candidate = [Shortcut fromEvent:e];
        if (candidate) [self applyShortcut:candidate save:YES];
        else {
            _shortcutMessage = NSLocalizedString(@"Choose a key with ⌘, ⌃ or ⌥. ⌘Q and ⌘W are unavailable as global switches.", nil);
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
    _exiting = YES; [self leave:NO]; [_link stop];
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
