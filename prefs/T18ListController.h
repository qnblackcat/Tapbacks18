#import <Preferences/PSListController.h>

// Settings pages that keep their values in the jbroot plist (ETSettings) instead of cfprefsd.
@interface T18ListController : PSListController
- (void)presentAlertWithTitle:(NSString *)title message:(NSString *)message confirmTitle:(NSString *)confirmTitle confirm:(void (^)(void))confirm cancel:(void (^)(void))cancel;
@end
