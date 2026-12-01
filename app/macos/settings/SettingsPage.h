#import <AppKit/AppKit.h>

// Hosts the bundled settings page. Input capture and HID reports stay in the native controller.
@interface SettingsPage : NSObject
@property(nonatomic,readonly) NSView *view;
- (instancetype)initWithAction:(void (^)(NSString *action, id value, NSString *key))action;
- (void)invalidate;
- (void)localize;
- (void)displayState:(NSDictionary *)state;
@end
