#import "T18ListController.h"
#import <Preferences/PSSpecifier.h>
#import "../Source/ETSettings.h"

@implementation T18ListController

- (id)readPreferenceValue:(PSSpecifier *)specifier {
	NSString *key = specifier.properties[@"key"];
	return key ? ETPrefsLoad()[key] ?: specifier.properties[@"default"] : [super readPreferenceValue:specifier];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
	NSString *key = specifier.properties[@"key"];
	if (key) ETPrefsSet(value, key);
	else [super setPreferenceValue:value specifier:specifier];
}

// confirm == nil: a single OK button. With cancel, nothing is saved until the user confirms (Cancel puts the switch back).
- (void)presentAlertWithTitle:(NSString *)title message:(NSString *)message confirmTitle:(NSString *)confirmTitle confirm:(void (^)(void))confirm cancel:(void (^)(void))cancel {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	if (cancel) [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) { cancel(); }]];
	[alert addAction:[UIAlertAction actionWithTitle:confirmTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { if (confirm) confirm(); }]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
