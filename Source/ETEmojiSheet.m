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

// ChatKit moves the message list and the text entry bar on every keyboard event (chat keyboard back, hidden again, emoji
// keyboard, chat keyboard back…), several steps within a fraction of a second; on iOS 17 the bar even animates from the top
// down (UIKit's keyboard layout guide animates it, and the keyboard goes away and comes back). While that goes on snapshots
// of the list and of the bar stand in for them (the real bar is made invisible: it flies outside its snapshot's rectangle).
// The snapshots slide to where the real views ended up, like the stock keyboard switch, then are swapped for them.
static NSArray<UIView *> *ETTranscriptCovers;
static __weak UIScrollView *ETCoveredList; // the list under the first cover and its offset when it was snapshotted: the cover
static CGFloat ETCoveredOffsetY;           // slides by the difference so the list seems to scroll, not to jump
static BOOL ETCoveredWasAtBottom;          // the list was scrolled to its end: it has to follow a taller keyboard
static CGFloat ETCoveredBarY;              // same for the entry bar: its cover slides to where the real bar ended up
static __weak UIView *ETBarCover;
static NSUInteger ETTranscriptCoverGeneration;

static NSArray<UIView *> *ETLeavingCovers;   // covers whose slide is over, waiting for the real bar to settle
static __weak UIView *ETHiddenBar;         // the real entry bar is invisible while its cover stands in for it
static CGFloat ETHiddenBarAlpha;

static void ETShowBarAgain(void) {
	UIView *bar = ETHiddenBar;
	if (bar) bar.alpha = ETHiddenBarAlpha;
	ETHiddenBar = nil;
}

static UIScrollView *ETFindTranscript(UIView *root) {
	NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
	while (queue.count) {
		UIView *view = queue.firstObject;
		[queue removeObjectAtIndex:0];
		if ([view isKindOfClass:[UIScrollView class]] && [NSStringFromClass([view class]) isEqualToString:@"CKTranscriptCollectionView"]) return (UIScrollView *)view;
		[queue addObjectsFromArray:view.subviews];
	}
	return nil;
}

// The entry bar (CKMessageEntryView) on iOS 17, where it is a view of the chat pinned above the keyboard by a constraint (and
// animated by UIKit as the keyboard comes and goes). Before iOS 17 it is the keyboard's input accessory and moves with it:
// nothing to do there, so nil.
static UIView *ETEntryBar(UIViewController *chat) {
	if (![chat respondsToSelector:NSSelectorFromString(@"entryViewKeyboardLayoutConstraint")]) return nil;
	id bar = [chat respondsToSelector:NSSelectorFromString(@"entryView")] ? [chat valueForKey:@"entryView"] : nil;
	return [bar isKindOfClass:[UIView class]] && ((UIView *)bar).window ? bar : nil;
}

static void ETAddCover(UIView *target, NSMutableArray<UIView *> *covers) {
	if (!target.superview || target.hidden) return;
	UIView *cover = [target snapshotViewAfterScreenUpdates:NO];
	if (!cover) return;
	cover.frame = target.frame;
	cover.userInteractionEnabled = NO;
	[target.superview insertSubview:cover aboveSubview:target];
	[covers addObject:cover];
}

void ETCoverTranscript(UIViewController *chat) {
	if (![chat isKindOfClass:[UIViewController class]] || !chat.isViewLoaded) return;
	ETShowBarAgain(); // the bar must be visible to be snapshotted
	for (UIView *old in ETTranscriptCovers) [old removeFromSuperview];
	for (UIView *old in ETLeavingCovers) [old removeFromSuperview];
	ETTranscriptCovers = nil;
	ETLeavingCovers = nil;
	UIScrollView *list = ETFindTranscript(chat.view);
	NSMutableArray<UIView *> *covers = [NSMutableArray array];
	ETAddCover(list, covers);
	ETCoveredList = covers.count ? list : nil;
	ETCoveredOffsetY = list.contentOffset.y;
	// The last content is (nearly) at the visible bottom edge; the inset differs with the keyboard state at this moment.
	UIView *bar = ETEntryBar(chat);
	ETCoveredWasAtBottom = bar && list && list.contentSize.height - (list.contentOffset.y + list.bounds.size.height - list.adjustedContentInset.bottom) <= 80;
	NSUInteger listCovers = covers.count;
	if (bar) ETAddCover(bar, covers);
	ETBarCover = covers.count > listCovers ? covers.lastObject : nil;
	ETCoveredBarY = bar.frame.origin.y;
	if (ETBarCover) {
		ETHiddenBar = bar;
		ETHiddenBarAlpha = bar.alpha;
		bar.alpha = 0;
	}
	if (!covers.count) return;
	ETTranscriptCovers = covers;
	NSUInteger generation = ++ETTranscriptCoverGeneration;
	// Safety net: never leave a stale snapshot on screen.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (generation == ETTranscriptCoverGeneration) ETUncoverTranscript(0, 0.2);
	});
}

static void ETFinishUncover(NSArray<UIView *> *covers, int attempt) {
	if (ETLeavingCovers != covers) return; // replaced by a newer cover, which cleaned these up
	UIView *bar = ETHiddenBar;
	CALayer *shown = bar.layer.presentationLayer;
	BOOL settled = !bar || (shown && fabs(shown.frame.origin.y - bar.frame.origin.y) < 1 && !bar.layer.animationKeys.count);
	if (!settled && attempt < 20) { // UIKit's own animation of the bar (about half a second) is still running
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ ETFinishUncover(covers, attempt + 1); });
		return;
	}
	ETShowBarAgain();
	[UIView animateWithDuration:0.1 animations:^{ for (UIView *c in covers) c.alpha = 0; } completion:^(BOOL finished) {
		for (UIView *c in covers) [c removeFromSuperview];
		if (ETLeavingCovers == covers) ETLeavingCovers = nil;
	}];
}

void ETUncoverTranscript(NSTimeInterval delay, NSTimeInterval duration) {
	NSArray<UIView *> *covers = ETTranscriptCovers;
	if (!covers.count) return;
	ETTranscriptCovers = nil;
	ETLeavingCovers = covers;
	// Measured when the slide starts: by then the list and the bar have reached their final positions under the covers.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		UIScrollView *list = ETCoveredList;
		CGFloat dy = list ? ETCoveredOffsetY - list.contentOffset.y : 0; // the list scrolled by this much on screen
		if (fabs(dy) > 200) dy = 0;
		UIView *bar = ETHiddenBar, *barCover = ETBarCover;
		CGFloat barDy = bar ? bar.frame.origin.y - ETCoveredBarY : 0;
		[UIView animateWithDuration:duration delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
			if (fabs(dy) > 0.5) covers.firstObject.transform = CGAffineTransformMakeTranslation(0, dy); // the list's cover, added first
			if (barCover && fabs(barDy) > 0.5) barCover.transform = CGAffineTransformMakeTranslation(0, barDy);
		} completion:^(BOOL finished) { ETFinishUncover(covers, 0); }];
	});
}

// Presented after the tapback overlay is dismissed: while it is up ChatKit only shows a keyboard snapshot.
@interface ETEmojiSheetController : UIViewController
@property (nonatomic, strong) UITextField *field;
@property (nonatomic, strong) UIView *dim;
@property (nonatomic, weak) UIViewController *chat;
@property (nonatomic, weak) UIScrollView *transcript; // the chat's message list, shifted while the taller emoji keyboard is up
@property (nonatomic, assign) CGFloat appliedBottom;   // the list's inset.bottom right after we changed it (ChatKit may reset it later)
@property (nonatomic, assign) CGFloat shift;           // extra bottom inset (and offset) currently applied to it
@property (nonatomic, strong) id keyboardObserver;
@property (nonatomic, copy) void (^onPick)(NSString *emoji);
@end

@implementation ETEmojiSheetController

// Only the emoji keyboard is visible: a light dimming over the chat (taps close it, fades in once the context menu is gone) and an invisible 1×1 field driving the keyboard.
// Tapping outside or lowering the keyboard closes it without sending.
- (void)viewDidLoad {
	[super viewDidLoad];
	// Transparent root (still receives taps). The dimming is its own view that fades in late: shown at once it stacked on
	// the context menu's own dismiss dimming and flashed.
	self.view.backgroundColor = [UIColor clearColor];
	UIView *dim = [[UIView alloc] initWithFrame:self.view.bounds];
	dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.15];
	dim.userInteractionEnabled = NO;
	dim.alpha = 0;
	[self.view addSubview:dim];
	self.dim = dim;
	UITextField *field = [[ETEmojiTextField alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
	field.alpha = 0.02; // hidden views cannot become first responder
	field.autocorrectionType = UITextAutocorrectionTypeNo;
	field.tintColor = [UIColor clearColor];
	[field addTarget:self action:@selector(textChanged:) forControlEvents:UIControlEventEditingChanged];
	[field addTarget:self action:@selector(close) forControlEvents:UIControlEventEditingDidEnd];
	[self.view addSubview:field];
	self.field = field;
	self.transcript = ETFindTranscript(self.chat.view);
	__weak ETEmojiSheetController *weakSelf = self;
	self.keyboardObserver = [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillShowNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
		NSValue *end = note.userInfo[UIKeyboardFrameEndUserInfoKey];
		if (!end || !weakSelf.onPick) return; // onPick is cleared on pick/close: later keyboard events are the chat keyboard coming back
		ETUncoverTranscript(0.05, 0.25); // the emoji keyboard is coming up: the list slides to its place under the snapshot
		// ChatKit makes the inset taller for the emoji keyboard but does not scroll; a list that was at its end follows.
		CGFloat kbTop = CGRectGetMinY(end.CGRectValue);
		NSTimeInterval kbDuration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
		NSInteger kbCurve = [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
		dispatch_async(dispatch_get_main_queue(), ^{
			UIScrollView *l = weakSelf.transcript;
			if (!l || !ETCoveredWasAtBottom || !weakSelf.onPick) return;
			// The inset ChatKit ends up with for this keyboard: list bottom edge on screen minus (keyboard top - entry bar height).
			// Computed here, as ChatKit may only set the inset later.
			CGRect listFrame = [l.superview convertRect:l.frame toView:nil];
			CGFloat barHeight = ETEntryBar(weakSelf.chat).frame.size.height;
			CGFloat wantedInset = MAX(l.adjustedContentInset.bottom, CGRectGetMaxY(listFrame) - (kbTop - barHeight));
			CGFloat maxY = l.contentSize.height + wantedInset - l.bounds.size.height;
			if (maxY <= l.contentOffset.y + 1) return;
			[UIView animateWithDuration:kbDuration delay:0 options:(UIViewAnimationOptions)(kbCurve << 16) | UIViewAnimationOptionBeginFromCurrentState animations:^{ l.contentOffset = CGPointMake(l.contentOffset.x, maxY); } completion:nil];
		});
		[weakSelf makeRoomAboveKeyboardTop:kbTop duration:kbDuration curve:kbCurve];
	}];
	[self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
}

- (void)close {
	if (!self.onPick || self.isBeingDismissed || !self.presentingViewController) return;
	self.onPick = nil;
	ETCoverTranscript(self.chat); // before the keyboard moves: afterwards the list has already jumped
	[self.field resignFirstResponder];
	[self dismissViewControllerAnimated:YES completion:nil];
}

// Makes the last message end above keyboardTop (screen coordinates); shift is the amount already applied.
- (void)makeRoomAboveKeyboardTop:(CGFloat)keyboardTop duration:(NSTimeInterval)duration curve:(NSInteger)curve {
	UIScrollView *list = self.transcript;
	if (!list.window || !list.superview) return;
	CGRect frame = [list.superview convertRect:list.frame toView:nil];
	CGFloat visibleBottom = CGRectGetMaxY(frame) - (list.adjustedContentInset.bottom - self.shift);
	CGFloat need = MAX(0, visibleBottom - keyboardTop);
	CGFloat change = need - self.shift;
	if (fabs(change) < 0.5) return;
	self.shift = need;
	// The inset has no visible effect by itself (more room below the content): set it at once and animate only the offset,
	// otherwise the list jumps instead of sliding with the keyboard.
	UIEdgeInsets inset = list.contentInset;
	inset.bottom += change;
	list.contentInset = inset;
	self.appliedBottom = inset.bottom;
	CGPoint target = CGPointMake(list.contentOffset.x, list.contentOffset.y + change);
	[UIView animateWithDuration:duration delay:0 options:(UIViewAnimationOptions)(curve << 16) | UIViewAnimationOptionBeginFromCurrentState animations:^{ list.contentOffset = target; } completion:nil];
}

- (void)restoreTranscript {
	UIScrollView *list = self.transcript;
	// ChatKit sets the inset itself when the keyboard changes: if it already did (the inset is no longer the one we left), it
	// is back to its own value and subtracting again would leave the last messages under the keyboard.
	BOOL untouched = list && self.shift && fabs(list.contentInset.bottom - self.appliedBottom) < 0.5;
	if (untouched) {
		// Slide back with the keyboard going down; the inset is lowered afterwards, or UIKit would clamp the offset at once.
		CGFloat shift = self.shift, applied = self.appliedBottom;
		CGPoint target = CGPointMake(list.contentOffset.x, list.contentOffset.y - shift);
		[UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{ list.contentOffset = target; } completion:^(BOOL finished) {
			if (fabs(list.contentInset.bottom - applied) >= 0.5) return; // ChatKit set its own meanwhile
			UIEdgeInsets inset = list.contentInset;
			inset.bottom -= shift;
			list.contentInset = inset;
		}];
	}
	else if (list && self.shift) {
		// ChatKit reset the inset but our offset shift stayed: the list would sit higher than normal. Once the chat keyboard
		// is back (under the snapshot), bring the offset back inside the content.
		__weak UIScrollView *weakList = list;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			UIScrollView *l = weakList;
			if (!l) return;
			CGFloat maxY = l.contentSize.height + l.adjustedContentInset.bottom - l.bounds.size.height;
			CGFloat y = l.contentOffset.y;
			if (y > maxY) l.contentOffset = CGPointMake(l.contentOffset.x, maxY);
		});
	}
	self.shift = 0;
	if (self.keyboardObserver) [[NSNotificationCenter defaultCenter] removeObserver:self.keyboardObserver];
	self.keyboardObserver = nil;
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	ETUncoverTranscript(0.35, 0.2); // covered in close / textChanged:, before the keyboard moved
	[self restoreTranscript];
}

- (void)viewDidAppear:(BOOL)animated {
	[super viewDidAppear:animated];
	[UIView animateWithDuration:0.2 delay:0.15 options:UIViewAnimationOptionCurveEaseOut animations:^{ self.dim.alpha = 1; } completion:nil];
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
	ETCoverTranscript(self.chat); // before the keyboard moves: afterwards the list has already jumped
	[field resignFirstResponder];
	[self dismissViewControllerAnimated:NO completion:^{ // not animated: the dissolve only delays the send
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
	UIViewController *chat = presenter;
	while (presenter.presentedViewController) presenter = presenter.presentedViewController;
	ETEmojiSheetController *sheet = [ETEmojiSheetController new];
	sheet.chat = chat;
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
