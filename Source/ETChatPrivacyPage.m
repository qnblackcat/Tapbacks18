#import "ETChatPrivacyPage.h"
#import "ETSettings.h"
#import "ETChatPrefs.h"

static NSArray<NSDictionary *> *ETPrivacyRows(void) {
	return @[
		@{ @"title": @"Hide Read status", @"key": ETPrefsHideReadKey },
		@{ @"title": @"Hide Delivered status", @"key": ETPrefsHideDeliveredKey },
		@{ @"title": @"Hide Typing indicator", @"key": ETPrefsHideTypingKey },
		@{ @"title": @"Keep Unsend messages", @"key": ETPrefsBlockUnsendKey },
	];
}

@implementation ETChatPrivacyController

- (instancetype)init {
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	if (!self.title) self.title = @"Tapbacks18 Privacy";
	// Presented as the root of its own navigation controller (Messages): needs a way out. Pushed (Settings): the back button does it.
	if (self.navigationController.viewControllers.firstObject == self) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
	self.tableView.allowsSelection = NO;
}

- (void)done {
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return ETPrivacyRows().count; }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
	return @"All conversations with their own settings are listed under Conversation Privacy there\n\nSettings here override the general settings in Settings → Tapbacks18 → Privacy, for this conversation only";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	NSDictionary *row = ETPrivacyRows()[indexPath.row];
	NSString *feature = row[@"key"];
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];

	UILabel *title = [UILabel new];
	title.text = row[@"title"];
	UILabel *general = [UILabel new];
	general.text = [NSString stringWithFormat:@"General switch: %@", ETPrivacyGlobalEnabled(feature) ? @"On" : @"Off"];
	general.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
	general.textColor = [UIColor secondaryLabelColor];
	UISegmentedControl *segments = [[UISegmentedControl alloc] initWithItems:@[ @"General", @"On", @"Off" ]];
	segments.selectedSegmentIndex = ETChatPrefGetByKey(self.chatKey, feature); // ETChatOverride values are the segment indexes
	segments.tag = indexPath.row;
	[segments addTarget:self action:@selector(changed:) forControlEvents:UIControlEventValueChanged];

	UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ title, general, segments ]];
	stack.axis = UILayoutConstraintAxisVertical;
	stack.spacing = 6;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	[cell.contentView addSubview:stack];
	[NSLayoutConstraint activateConstraints:@[
		[stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:10],
		[stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10],
		[stack.leadingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.leadingAnchor],
		[stack.trailingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.trailingAnchor],
	]];
	return cell;
}

- (void)changed:(UISegmentedControl *)sender {
	NSString *feature = ETPrivacyRows()[sender.tag][@"key"];
	ETChatOverride previous = ETChatPrefGetByKey(self.chatKey, feature);
	if (ETChatPrefSetByKey(self.chatKey, feature, (ETChatOverride)sender.selectedSegmentIndex, self.chatName)) return;
	sender.selectedSegmentIndex = previous;
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Couldn't save" message:@"No writable folder for the setting. Turn on Debug and check the log." preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
