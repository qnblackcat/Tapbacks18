// Emoji keyboard sheet: opens the system keyboard on the emoji input mode over the chat and returns the first emoji typed.

#import <UIKit/UIKit.h>
#import "ETEmojiSheet.h"
#import "ETLog.h"
#import "ETTapbackParser.h"

@interface ETEmojiTextField : UITextField
@end

@implementation ETEmojiTextField

// Opens the system keyboard directly on the emoji input mode. UIKit asks for this often: look it up once.
- (UITextInputMode *)textInputMode {
	static UITextInputMode *emojiMode;
	if (!emojiMode) {
		for (UITextInputMode *mode in [UITextInputMode activeInputModes]) {
			if ([mode.primaryLanguage isEqualToString:@"emoji"]) {
				emojiMode = mode;
				break;
			}
		}
	}
	return emojiMode ?: [super textInputMode];
}
@end

// Presented after the tapback overlay is dismissed: while it is up ChatKit only shows a keyboard snapshot.
@interface ETEmojiSheetController : UIViewController
@property (nonatomic, strong) UITextField *field;
@property (nonatomic, copy) void (^onPick)(NSString *emoji);
@end

@implementation ETEmojiSheetController

// Only the emoji keyboard is visible: a light dimming over the chat and an invisible 1×1 field driving the keyboard.
// Tapping outside or lowering the keyboard closes it without sending.
- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.15];
	UITextField *field = [[ETEmojiTextField alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
	field.alpha = 0.02; // hidden views cannot become first responder
	field.autocorrectionType = UITextAutocorrectionTypeNo;
	field.tintColor = [UIColor clearColor];
	[field addTarget:self action:@selector(textChanged:) forControlEvents:UIControlEventEditingChanged];
	[field addTarget:self action:@selector(close) forControlEvents:UIControlEventEditingDidEnd];
	[self.view addSubview:field];
	self.field = field;
	[self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
}

- (void)close {
	if (!self.onPick || self.isBeingDismissed || !self.presentingViewController) return;
	self.onPick = nil;
	[self.field resignFirstResponder];
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewDidAppear:(BOOL)animated {
	[super viewDidAppear:animated];
	[self.field becomeFirstResponder];
}

- (void)textChanged:(UITextField *)field {
	NSString *text = field.text;
	if (!text.length) return;
	NSString *emoji = [text substringWithRange:[text rangeOfComposedCharacterSequenceAtIndex:0]];
	field.text = nil;
	if (![ETTapbackParser isSingleEmoji:emoji]) return;
	void (^onPick)(NSString *) = self.onPick;
	self.onPick = nil;
	[field resignFirstResponder];
	[self dismissViewControllerAnimated:YES completion:^{
		if (onPick) onPick(emoji);
	}];
}

@end

// On iOS 17 iPhone the tapback picker is an accessory of a context menu (Reply / Copy / …). Holding a message uses the
// transcript's interaction; tapping an existing tapback uses another one, so dismiss every context menu interaction.
void ETDismissTranscriptContextMenu(CKChatController *chat) {
	if ([chat respondsToSelector:@selector(transcriptContextMenuInteraction)]) [chat.transcriptContextMenuInteraction dismissMenu];
	NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:chat.view];
	while (queue.count) {
		UIView *view = queue.firstObject;
		[queue removeObjectAtIndex:0];
		for (id<UIInteraction> interaction in view.interactions) {
			if (![interaction isKindOfClass:[UIContextMenuInteraction class]]) continue;
			ETLog(@"Send", [NSString stringWithFormat:@"dismissing context menu interaction on %@", NSStringFromClass([view class])]);
			[(UIContextMenuInteraction *)interaction dismissMenu];
		}
		[queue addObjectsFromArray:view.subviews];
	}
}

void ETPresentEmojiSheet(UIViewController *presenter, void (^onPick)(NSString *emoji)) {
	while (presenter.presentedViewController) presenter = presenter.presentedViewController;
	ETEmojiSheetController *sheet = [ETEmojiSheetController new];
	sheet.onPick = onPick;
	sheet.modalPresentationStyle = UIModalPresentationOverFullScreen;
	sheet.modalTransitionStyle = UIModalTransitionStyleCrossDissolve; // used when the sheet is dismissed
	ETLog(@"Send", [NSString stringWithFormat:@"presenting emoji sheet from %@", NSStringFromClass([presenter class])]);
	// Not animated: the keyboard can only start once the sheet is on screen, so a dissolve only delays it.
	[presenter presentViewController:sheet animated:NO completion:^{
		BOOL opened = [sheet.field becomeFirstResponder];
		ETLog(@"Send", [NSString stringWithFormat:@"emoji sheet presented, keyboard %@", opened ? @"opened" : @"failed to open"]);
	}];
}
