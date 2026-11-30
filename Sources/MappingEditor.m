#import "MappingEditor.h"
#import "Shortcut.h"

static NSTextField *caption(NSView *view, NSString *text, NSRect frame, NSFont *font) {
    NSTextField *field = [NSTextField wrappingLabelWithString:text];
    field.frame = frame; field.font = font; [view addSubview:field]; return field;
}
static NSButton *actionButton(NSView *view, NSString *title, NSRect frame, id target, SEL action) {
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.frame = frame; [view addSubview:button]; return button;
}
static UInt32 carbonMask(uint8_t mods) {
    return (mods & 1 ? controlKey : 0) | (mods & 2 ? shiftKey : 0) |
        (mods & 4 ? optionKey : 0) | (mods & 8 ? cmdKey : 0);
}

@implementation MappingEditor {
    NSWindow *_sheet;
    NSTableView *_table;
    NSPopUpButton *_sourceKey, *_targetKey;
    NSArray<NSButton *> *_sourceMods, *_targetMods;
    NSButton *_remove, *_save;
    NSTextField *_hint;
    Shortcut *_shortcut;
}
- (instancetype)init {
    if ((self = [super init])) {
        NSMutableArray *rules = [NSMutableArray array];
        for (id value in [NSUserDefaults.standardUserDefaults arrayForKey:@"CustomKeyMappings"]) {
            KeyMapping *rule = [KeyMapping fromSettings:value];
            if (rule) [rules addObject:rule];
        }
        _rules = [rules copy];
    }
    return self;
}
- (NSArray *)controlsForTarget:(BOOL)target inView:(NSView *)view atY:(CGFloat)y {
    caption(view,target ? NSLocalizedString(@"Device output", nil) : NSLocalizedString(@"Mac input", nil),NSMakeRect(22,y+2,80,24),[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold]);
    NSPopUpButton *keys = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(110,y,139,30) pullsDown:NO];
    [keys setAccessibilityLabel:target ? NSLocalizedString(@"Device output key", nil) : NSLocalizedString(@"Mac input key", nil)];
    for (NSNumber *code in MappingKeyCodes()) {
        if (!target && code.integerValue == kVK_Escape) continue;
        [keys addItemWithTitle:MappingKeyLabel(code.integerValue)]; keys.lastItem.tag = code.integerValue;
    }
    [view addSubview:keys];
    if (target) _targetKey = keys; else _sourceKey = keys;
    NSArray *titles = target ? @[@"Ctrl",@"Shift",@"Alt",@"Meta"] : @[@"⌃ Ctrl",@"⇧ Shift",@"⌥ Opt",@"⌘ Cmd"];
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSUInteger i=0; i<titles.count; i++) {
        NSButton *check = [NSButton checkboxWithTitle:titles[i] target:nil action:nil];
        check.frame = NSMakeRect(265+70*i,y+2,71,25);
        [check setAccessibilityLabel:[NSString stringWithFormat:@"%@ %@",target ? NSLocalizedString(@"Device", nil) : @"Mac",titles[i]]];
        [view addSubview:check]; [buttons addObject:check];
    }
    return buttons;
}
- (void)build {
    _sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,564,415) styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:NO]; _sheet.releasedWhenClosed = NO; _sheet.title = NSLocalizedString(@"Key mappings", nil);
    NSView *view = _sheet.contentView;
    caption(view,NSLocalizedString(@"Key mappings", nil),NSMakeRect(22,370,490,30),[NSFont systemFontOfSize:21 weight:NSFontWeightSemibold]);
    caption(view,NSLocalizedString(@"Rules apply on the device. Use ⌘Esc for Android Back.", nil),NSMakeRect(23,342,510,22),
        [NSFont systemFontOfSize:13]).textColor = NSColor.secondaryLabelColor;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(22,220,520,117)];
    scroll.borderType = NSBezelBorder; scroll.hasVerticalScroller = YES;
    _table = [[NSTableView alloc] initWithFrame:scroll.bounds];
    _table.usesAlternatingRowBackgroundColors = YES; _table.rowHeight = 22;
    _table.allowsEmptySelection = YES; _table.allowsColumnReordering = NO;
    for (NSString *title in @[NSLocalizedString(@"Mac input", nil),NSLocalizedString(@"Device output", nil)]) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:title];
        col.title = title; col.width = 242; col.editable = NO; [_table addTableColumn:col];
    }
    _table.dataSource = (id<NSTableViewDataSource>)self; _table.delegate = (id<NSTableViewDelegate>)self;
    scroll.documentView = _table; [view addSubview:scroll];
    actionButton(view,NSLocalizedString(@"New rule", nil),NSMakeRect(19,183,98,31),self,@selector(newRule:));
    _remove = actionButton(view,NSLocalizedString(@"Delete", nil),NSMakeRect(117,183,98,31),self,@selector(removeRule:));
    _sourceMods = [self controlsForTarget:NO inView:view atY:140];
    _targetMods = [self controlsForTarget:YES inView:view atY:100];
    _hint = caption(view,@"",NSMakeRect(23,53,515,39),[NSFont systemFontOfSize:12]);
    _save = actionButton(view,NSLocalizedString(@"Add rule", nil),NSMakeRect(335,14,103,33),self,@selector(saveRule:)); _save.bezelColor = NSColor.systemIndigoColor;
    actionButton(view,NSLocalizedString(@"Done", nil),NSMakeRect(444,14,101,33),self,@selector(close));
}
- (void)showForWindow:(NSWindow *)parent shortcut:(Shortcut *)shortcut {
    if (!_sheet) [self build]; if (_sheet.sheetParent) return;
    _shortcut = shortcut; [_table reloadData]; [self newRule:nil];
    [parent beginSheet:_sheet completionHandler:nil];
}
- (void)close { if (_sheet.sheetParent) [_sheet.sheetParent endSheet:_sheet]; }
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return _rules.count; }
- (id)tableView:(NSTableView *)view objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    KeyMapping *rule = _rules[row];
    BOOL target = [column.identifier isEqual:NSLocalizedString(@"Device output", nil)];
    return MappingChordLabel(target ? rule.target : rule.source,target ? rule.targetMods : rule.sourceMods,target);
}
- (void)tableViewSelectionDidChange:(NSNotification *)note { [self displaySelection]; }
- (void)displaySelection {
    NSInteger row = _table.selectedRow;
    KeyMapping *rule = row >= 0 && (NSUInteger)row < _rules.count ? _rules[row] : nil;
    [_sourceKey selectItemWithTag:rule ? rule.source : kVK_ANSI_C];
    [_targetKey selectItemWithTag:rule ? rule.target : kVK_ANSI_C];
    for (NSUInteger i=0; i<4; i++) {
        _sourceMods[i].state = ((rule ? rule.sourceMods : 8) & (1 << i)) != 0;
        _targetMods[i].state = ((rule ? rule.targetMods : 1) & (1 << i)) != 0;
    }
    _remove.enabled = rule != nil;
    _save.title = rule ? NSLocalizedString(@"Save changes", nil) : NSLocalizedString(@"Add rule", nil);
    _hint.textColor = NSColor.secondaryLabelColor;
    _hint.stringValue = rule ? NSLocalizedString(@"Edit the selected rule, then click Save changes.", nil) : NSLocalizedString(@"Choose the keys and modifiers, then click Add rule.", nil);
}
- (void)newRule:(id)sender { [_table deselectAll:nil]; [self displaySelection]; }
- (uint8_t)maskFor:(NSArray<NSButton *> *)controls {
    uint8_t result = 0;
    for (NSUInteger i=0; i<controls.count; i++) if (controls[i].state == NSControlStateValueOn) result |= 1 << i;
    return result;
}
- (void)persist:(NSArray *)rules {
    _rules = [rules copy];
    [NSUserDefaults.standardUserDefaults setObject:[_rules valueForKey:@"settings"] forKey:@"CustomKeyMappings"];
    [_table reloadData];
}
- (void)error:(NSString *)text { _hint.textColor = NSColor.systemOrangeColor; _hint.stringValue = text; }
- (void)saveRule:(id)sender {
    NSInteger key = _sourceKey.selectedTag, row = _table.selectedRow;
    uint8_t mods = [self maskFor:_sourceMods];
    if (key == _shortcut.code && carbonMask(mods) == _shortcut.modifiers) {
        [self error:NSLocalizedString(@"This combination switches input targets. Choose another input.", nil)]; return;
    }
    KeyMapping *rule = [KeyMapping fromSettings:@{@"source":@(key),@"sourceMods":@(mods),
        @"target":@(_targetKey.selectedTag),@"targetMods":@([self maskFor:_targetMods])}];
    if (!rule) { [self error:NSLocalizedString(@"Choose a supported input and output key.", nil)]; return; }
    for (NSInteger i = 0; i < (NSInteger)_rules.count; i++) {
        KeyMapping *other = _rules[i];
        if (i != row && other.source == key && other.sourceMods == mods) {
            [self error:NSLocalizedString(@"A rule already uses this input. Select it to make changes.", nil)]; return;
        }
    }
    NSMutableArray *rules = [_rules mutableCopy];
    if (row < 0) { row = rules.count; [rules addObject:rule]; } else rules[row] = rule;
    [self persist:rules]; [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [_table scrollRowToVisible:row]; [self displaySelection]; _hint.stringValue = NSLocalizedString(@"Rule saved. It applies the next time you switch to the device.", nil);
}
- (void)removeRule:(id)sender {
    NSInteger row = _table.selectedRow; if (row < 0) return;
    NSMutableArray *rules = [_rules mutableCopy]; [rules removeObjectAtIndex:row]; [self persist:rules]; [self newRule:nil];
}
@end
