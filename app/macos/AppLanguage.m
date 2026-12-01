#import "AppLanguage.h"

static NSString *selectedLanguage;
static NSBundle *selectedBundle;

NSString *AppLanguageCode(void) {
    if (selectedLanguage) return selectedLanguage;
    NSString *preferred = NSBundle.mainBundle.preferredLocalizations.firstObject;
    return [preferred hasPrefix:@"zh"] ? @"zh-Hans" : @"en";
}
void SelectAppLanguage(NSString *code) {
    if (![@[@"en",@"zh-Hans"] containsObject:code]) return;
    selectedLanguage = [code copy];
    NSURL *url = [NSBundle.mainBundle URLForResource:code withExtension:@"lproj"];
    selectedBundle = url ? [NSBundle bundleWithURL:url] : nil;
}
NSString *AppText(NSString *key) {
    return [(selectedBundle ?: NSBundle.mainBundle) localizedStringForKey:key value:key table:nil];
}
