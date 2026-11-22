// ChatPrivacyUI (Messages): per-conversation privacy switches. A "Tapbacks18 Privacy" row in the conversation
// details screen (CKDetailsController, the "i" screen), in its own row just above Hide Alerts, opens a page where each of Hide Read / Hide Delivered / Hide Typing /
// Keep Unsent messages can follow the general switch (Settings → Tapbacks18 → Privacy), or be forced On or Off for this conversation.
// The choice is stored by ETChatPrefs (hash of chat.chatIdentifier) and read by imagent (IMPrivacyHook.xm).
// Not verified on iOS 15 / 17 yet; turn on Debug and look for "ChatPrivacyUI" lines.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "ETLog.h"
#import "ETSettings.h"
#import "ETChatPrefs.h"
#import "ETChatPrivacyPage.h"
#import "ETChatDebug.h"

// The conversation's chat identifier, the same string imagent sees (chat.chatIdentifier).
static NSString *ETDetailsChatIdentifier(id controller) {
	id identifier = ETSafeValue(ETSafeValue(ETSafeValue(controller, @"conversation"), @"chat"), @"chatIdentifier");
	return [identifier isKindOfClass:[NSString class]] ? identifier : nil;
}

// ---- The row in the details table ----
// The table is a fixed list of sections, most of them empty for a given chat. The "Tapbacks18 Privacy" row goes into the nearest EMPTY
// section above the one with the Hide Alerts / Send Read Receipts switches (cells of class CKDetailsChatOptionsCell), so it shows up
// just above them. The section is found from the visible cells once the table has loaded, then the table reloads. Only a section
// that is empty gets a row: if the original code ever fills it, ours disappears instead of replacing a native row.
static const void *ETSectionKey = &ETSectionKey;
static const void *ETActiveKey = &ETActiveKey;
static const void *ETTriesKey = &ETTriesKey;

static NSInteger ETOurSection(id controller) {
	NSNumber *value = objc_getAssociatedObject(controller, ETSectionKey);
	return value ? value.integerValue : -1;
}

static BOOL ETIsOurRow(id controller, NSInteger section) {
	return section == ETOurSection(controller) && [objc_getAssociatedObject(controller, ETActiveKey) boolValue];
}

static void ETDetectPrivacySection(id controller) {
	if (ETOurSection(controller) >= 0) return;
	NSInteger tries = [objc_getAssociatedObject(controller, ETTriesKey) integerValue];
	if (tries > 40) return;
	UITableView *table = ETSafeValue(controller, @"tableView");
	if (![table isKindOfClass:[UITableView class]] || !table.visibleCells.count) return; // not loaded yet: the next layout pass tries again
	objc_setAssociatedObject(controller, ETTriesKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

	NSInteger options = NSNotFound;
	for (UITableViewCell *cell in table.visibleCells) {
		if (![NSStringFromClass([cell class]) containsString:@"ChatOptions"]) continue;
		NSIndexPath *path = [table indexPathForCell:cell];
		if (path && path.section < options) options = path.section;
	}
	if (options == NSNotFound) return; // the Hide Alerts group is not on screen yet
	NSInteger target = -1;
	for (NSInteger section = options - 1; section >= 0; section--) {
		if ([table numberOfRowsInSection:section] == 0) { target = section; break; }
	}
	if (ETDebugEnabled()) ETLog(@"ChatPrivacyUI", [NSString stringWithFormat:@"options group in section %ld, privacy row goes in section %ld (of %ld)", (long)options, (long)target, (long)table.numberOfSections]);
	if (target < 0) return;
	objc_setAssociatedObject(controller, ETSectionKey, @(target), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	dispatch_async(dispatch_get_main_queue(), ^{ [table reloadData]; });
}

// The cell: a native-looking row; a transparent button over it opens the page (no need for the table's own selection callbacks,
// which this class may refuse for sections it does not know).
@interface ETPrivacyRowButton : UIButton
@end
@implementation ETPrivacyRowButton
- (void)setHighlighted:(BOOL)highlighted {
	[super setHighlighted:highlighted];
	self.backgroundColor = highlighted ? [UIColor colorWithWhite:0.5 alpha:0.2] : [UIColor clearColor];
}
@end

// Methods added to CKDetailsController with %new below; declared so ARC accepts the calls.
@interface NSObject (ETChatPrivacyUI)
- (void)et_openPrivacy;
- (double)tableView:(id)tableView heightForHeaderInSection:(long long)section;
- (long long)tableView:(id)tableView numberOfRowsInSection:(long long)section;
- (long long)numberOfSectionsInTableView:(id)tableView;
- (double)tableView:(id)tableView heightForFooterInSection:(long long)section;
@end

%group ChatPrivacyUI
%hook CKDetailsController

%new
- (void)et_openPrivacy {
	NSString *identifier = ETDetailsChatIdentifier(self);
	if (!identifier) {
		ETLog(@"ChatPrivacyUI", @"no chat identifier, not opening");
		return;
	}
	ETChatPrivacyController *page = [ETChatPrivacyController new];
	page.chatKey = ETChatPrefsKey(identifier);
	// The name Messages shows for the conversation: `name`, else `displayName` (group name), else the chat's own.
	id conversation = ETSafeValue(self, @"conversation");
	NSString *name = nil;
	for (id candidate in @[ ETSafeValue(conversation, @"name") ?: [NSNull null], ETSafeValue(conversation, @"displayName") ?: [NSNull null], ETSafeValue(ETSafeValue(conversation, @"chat"), @"displayName") ?: [NSNull null] ]) {
		if ([candidate isKindOfClass:[NSString class]] && [candidate length]) { name = candidate; break; }
	}
	page.chatName = name;
	// A conversation set up before names were kept (or whose name changed) gets its name saved the next time the page opens.
	ETChatPrefRememberName(page.chatKey, name);
	if (ETDebugEnabled()) ETLog(@"ChatPrivacyUI", [NSString stringWithFormat:@"conversation name found: %d", name != nil]);
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:page];
	[(UIViewController *)self presentViewController:navigation animated:YES completion:nil];
	if (ETDebugEnabled()) ETLog(@"ChatPrivacyUI", [NSString stringWithFormat:@"opened for chat key %@", ETChatPrefsKey(identifier)]);
}

- (void)viewDidLayoutSubviews {
	%orig;
	ETDetectPrivacySection(self);
}

- (long long)tableView:(id)tableView numberOfRowsInSection:(long long)section {
	long long rows = %orig;
	if (section == ETOurSection(self)) {
		BOOL active = rows == 0;
		objc_setAssociatedObject(self, ETActiveKey, @(active), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		return active ? 1 : rows;
	}
	return rows;
}

- (id)tableView:(id)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (!ETIsOurRow(self, indexPath.section)) return %orig;
	UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
	UIListContentConfiguration *content = [cell defaultContentConfiguration];
	content.text = @"Tapbacks18 Privacy";
	cell.contentConfiguration = content;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	ETPrivacyRowButton *button = [ETPrivacyRowButton buttonWithType:UIButtonTypeCustom];
	button.frame = cell.bounds;
	button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[button addTarget:self action:@selector(et_openPrivacy) forControlEvents:UIControlEventTouchUpInside];
	[cell addSubview:button];
	return cell;
}

- (double)tableView:(id)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
	return ETIsOurRow(self, indexPath.section) ? 48.0 : %orig;
}

// An empty section normally has no header; give ours a little room above the card, unless the group above already ends with a
// footer (the location group does), which would leave a double gap.
- (double)tableView:(id)tableView heightForHeaderInSection:(long long)section {
	if (!ETIsOurRow(self, section)) return %orig;
	for (long long previous = section - 1; previous >= 0; previous--) {
		if ([(id)self tableView:tableView numberOfRowsInSection:previous] == 0) continue;
		return [(id)self tableView:tableView heightForFooterInSection:previous] > 1.0 ? %orig : 20.0;
	}
	return 20.0;
}

// Room below the row, but only when nothing else provides it: the next group on screen (e.g. Hide Alerts when there is no
// "Shared with You" group in between) has no header of its own, so without this the two cards touch.
- (double)tableView:(id)tableView heightForFooterInSection:(long long)section {
	if (!ETIsOurRow(self, section)) return %orig;
	// Ask the controller, not the table: this runs while the table computes its own row data, and UITableView's
	// numberOfRowsInSection: would re-enter that computation (endless recursion, crashed on iOS 17).
	long long sections = [(id)self numberOfSectionsInTableView:tableView];
	for (long long next = section + 1; next < sections; next++) {
		if ([(id)self tableView:tableView numberOfRowsInSection:next] == 0) continue;
		return [(id)self tableView:tableView heightForHeaderInSection:next] > 1.0 ? %orig : 20.0;
	}
	return %orig;
}
%end
%end

%ctor {
	if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"MobileSMS"]) return;
	if (!objc_getClass("CKDetailsController")) {
		ETLog(@"ChatPrivacyUI", @"CKDetailsController not found, per-conversation privacy UI disabled");
		return;
	}
	%init(ChatPrivacyUI);
	ETLog(@"ChatPrivacyUI", @"hooked CKDetailsController (privacy button)");
}
