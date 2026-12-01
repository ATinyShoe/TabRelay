#import <Cocoa/Cocoa.h>
#import "input/KeyMapping.h"
@class Shortcut;

@interface MappingEditor : NSObject
@property(nonatomic,readonly) NSArray<KeyMapping *> *rules;
- (void)showForWindow:(NSWindow *)parent shortcut:(Shortcut *)shortcut;
- (void)close;
@end
