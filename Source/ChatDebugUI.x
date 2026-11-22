// ChatDebugUI (Messages, log only): what the conversation looks like from the Messages side, for the per-conversation privacy
// research. Logs, with Debug on, the open chat (same tags as ChatDebugHook.xm prints in imagent, so the two logs can be
// matched) and a dump of the conversation details screen (CKDetailsController): section sizes and the visible cells with
// their class, reuse identifier and whether they hold a switch. Cell texts are not logged (they can be names).
// Look for "[Tapbacks18Log] ChatUI" lines in the MobileSMS log.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "ETLog.h"
#import "ETSettings.h"
#import "ETChatDebug.h"

static BOOL ETHasSwitch(UIView *view) {
	if ([view isKindOfClass:[UISwitch class]]) return YES;
	for (UIView *subview in view.subviews) if (ETHasSwitch(subview)) return YES;
	return NO;
}

static void ETDumpDetails(UIViewController *controller) {
	if (!ETDebugEnabled()) return;
	UITableView *table = ETSafeValue(controller, @"tableView");
	if (![table isKindOfClass:[UITableView class]]) {
		ETLog(@"ChatUI", @"details: no tableView");
		return;
	}
	id conversation = ETSafeValue(controller, @"conversation");
	id chat = ETSafeValue(conversation, @"chat");
	NSMutableString *out = [NSMutableString stringWithFormat:@"details %@ chat[%@] nativeSendReadReceipts=%@ sections=%ld contentHeight=%.0f\n",
		NSStringFromClass([controller class]), ETChatDescribe(conversation), ETSafeValue(chat, @"__ck_sendReadReceipts"), (long)table.numberOfSections, table.contentSize.height];
	for (NSInteger section = 0; section < table.numberOfSections; section++) [out appendFormat:@"  section %ld: %ld rows\n", (long)section, (long)[table numberOfRowsInSection:section]];
	NSArray *cells = [table.visibleCells sortedArrayUsingComparator:^NSComparisonResult(UITableViewCell *a, UITableViewCell *b) {
		return [[table indexPathForCell:a] compare:[table indexPathForCell:b]];
	}];
	for (UITableViewCell *cell in cells) {
		NSIndexPath *path = [table indexPathForCell:cell];
		[out appendFormat:@"  visible [%ld.%ld] %@ id=%@ switch=%d height=%.0f\n", (long)path.section, (long)path.row, NSStringFromClass([cell class]), cell.reuseIdentifier, ETHasSwitch(cell), cell.frame.size.height];
	}
	ETLog(@"ChatUI", out);
}

%group ChatDebugUI
%hook CKChatController
- (void)viewDidAppear:(BOOL)animated {
	%orig;
	if (ETDebugEnabled()) ETLog(@"ChatUI", [NSString stringWithFormat:@"chat opened %@", ETChatDescribe(ETSafeValue(self, @"conversation"))]);
}
%end

%hook CKDetailsController
- (void)viewDidAppear:(BOOL)animated {
	%orig;
	// The table fills in after the screen appears, and a second dump catches rows that load late.
	for (NSNumber *delay in @[ @0.6, @2.0 ]) {
		__weak UIViewController *weakSelf = (UIViewController *)self;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			UIViewController *strongSelf = weakSelf;
			if (strongSelf) ETDumpDetails(strongSelf);
		});
	}
}

// The native per-conversation Send Read Receipts switch: which chat, and the value after the change.
- (void)readReceiptsSwitchValueChanged:(id)sender {
	%orig;
	if (ETDebugEnabled()) ETLog(@"ChatUI", [NSString stringWithFormat:@"native read receipts switch changed: chat[%@] now=%@", ETChatDescribe(ETSafeValue(self, @"conversation")), ETSafeValue(ETSafeValue(ETSafeValue(self, @"conversation"), @"chat"), @"__ck_sendReadReceipts")]);
}
%end
%end

%ctor {
	if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"MobileSMS"]) return;
	if (!objc_getClass("CKChatController") || !objc_getClass("CKDetailsController")) {
		ETLog(@"ChatUI", @"CKChatController / CKDetailsController not found, chat debug disabled");
		return;
	}
	%init(ChatDebugUI);
	ETLog(@"ChatUI", @"chat debug hooks installed");
}
