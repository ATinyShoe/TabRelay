#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>

@interface Shortcut : NSObject
@property(nonatomic, readonly) UInt32 code;
@property(nonatomic, readonly) UInt32 modifiers;
@property(nonatomic, readonly) NSString *display;
@property(nonatomic, readonly) NSDictionary *settings;
- (BOOL)matchesEvent:(NSEvent *)event;
+ (instancetype)standard;
+ (instancetype)loadFromDefaults:(NSUserDefaults *)defaults;
+ (instancetype)fromSettings:(id)settings;
+ (instancetype)fromEvent:(NSEvent *)event;
@end
