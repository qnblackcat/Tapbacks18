#import "T18ChatListController.h"
#import <Preferences/PSSpecifier.h>
#import "../Source/ETSettings.h"
#import "../Source/ETChatPrefs.h"
#import "../Source/ETChatPrivacyPage.h"

static NSArray<NSString *> *T18PrivacyKeys(void) {
	return @[ ETPrefsHideReadKey, ETPrefsHideDeliveredKey, ETPrefsHideTypingKey, ETPrefsBlockUnsendKey ];
}

@implementation T18ChatListController

- (NSArray *)specifiers {
	if (!_specifiers) {
		NSMutableArray *specifiers = [NSMutableArray array];
		NSArray<NSDictionary *> *entries = ETChatPrefEntries();
		PSSpecifier *group = [PSSpecifier groupSpecifierWithName:@"Overridden conversations"];
		[group setProperty:(entries.count
			? @"Swipe left to remove a conversation's overrides."
			: @"No conversation has its own settings yet. Open a chat in Messages, tap the contact name at the top, then choose Tapbacks18 Privacy.")
			forKey:@"footerText"];
		[specifiers addObject:group];
		for (NSDictionary *entry in entries) {
			PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:entry[@"name"] target:self set:nil get:@selector(summaryForSpecifier:) detail:[T18ChatDetailController class] cell:PSLinkCell edit:nil];
			[row setProperty:entry[@"key"] forKey:@"chatKey"];
			[row setProperty:entry[@"name"] forKey:@"chatName"];
			[specifiers addObject:row];
		}
		_specifiers = specifiers;
	}
	return _specifiers;
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[self reloadSpecifiers]; // overrides may have changed in Messages or in the detail page
}

// Right side of a row: how many of the four switches this conversation overrides.
- (id)summaryForSpecifier:(PSSpecifier *)specifier {
	NSString *key = specifier.properties[@"chatKey"];
	NSUInteger count = 0;
	for (NSString *feature in T18PrivacyKeys()) if (ETChatPrefGetByKey(key, feature) != ETChatOverrideInherit) count++;
	return [NSString stringWithFormat:@"%lu custom", (unsigned long)count];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
	return [self specifierAtIndexPath:indexPath].properties[@"chatKey"] != nil;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
	return [self specifierAtIndexPath:indexPath].properties[@"chatKey"] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
	NSString *key = [self specifierAtIndexPath:indexPath].properties[@"chatKey"];
	if (style != UITableViewCellEditingStyleDelete || !key) return;
	ETChatPrefRemoveByKey(key);
	[self reloadSpecifiers];
}

@end

@implementation T18ChatDetailController

// No Preferences rows of its own: the shared page (ETChatPrivacyController, the same one Messages shows) fills the screen.
- (NSArray *)specifiers {
	if (!_specifiers) _specifiers = [NSMutableArray array];
	return _specifiers;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	ETChatPrivacyController *page = [ETChatPrivacyController new];
	page.chatKey = self.specifier.properties[@"chatKey"];
	page.chatName = self.specifier.properties[@"chatName"];
	[self addChildViewController:page];
	page.view.frame = self.view.bounds;
	page.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[self.view addSubview:page.view];
	[page didMoveToParentViewController:self];
}

@end
