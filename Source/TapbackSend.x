// TapbackSend: send, change and remove emoji tapbacks.
// - A round smiley button beside the six classic tapbacks opens the emoji keyboard; the emoji goes through Apple's heart
//   path and the IMMessage factory swaps the content for the plain-text form. imagent then sends amt 2006 + ame.
// - When your own tapback is an emoji the button shows it (blue) and a ✕ badge sends the heart removal (3000 → 3006 + ame).
// Verified on iOS 17.1.1 (21B91) and 16.3 (20D47); the iOS 15 picker init follows the 19A346 headers, untested.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "ETEmojiSheet.h"
#import "ETLog.h"
#import "ETTapbackParser.h"
#import "ETUtil.h"
#import "ETSettings.h"
#import "ETAcknowledgment.h"

@interface CKMessageAcknowledgmentPickerBarItemView : UIView
@property (readonly, nonatomic) long long messageAcknowledgmentType;
@property (readonly, nonatomic) BOOL displaySelected;
@property (readonly, nonatomic) UIView *acknowledgmentGlyphView;
@property (weak, nonatomic) id delegate; // the CKMessageAcknowledgmentPickerBarViewController
@end

@interface CKMessageAcknowledgmentPickerBarView : UIView
@property (copy, nonatomic) NSArray<CKMessageAcknowledgmentPickerBarItemView *> *acknowledgmentViews;
- (CGSize)_ackViewsBoundsWidth;
@end

@interface CKMessageAcknowledgmentPickerBarView (Tapbacks18)
- (void)et_plusTapped:(UIButton *)button;
- (void)et_removeTapped:(UIButton *)button;
@end

@interface CKChatItem : NSObject
@property (retain, nonatomic) id IMChatItem;
@property (readonly, copy, nonatomic) NSArray *messageAcknowledgments; // CKMessagePartChatItem
@end

@protocol ETAcknowledgmentPickerDelegate <NSObject>
- (void)messageAcknowledgmentPickerViewController:(id)controller didPickAcknowledgment:(long long)acknowledgment;
@end

@interface CKMessageAcknowledgmentPickerBarViewController : UIViewController
@property (weak, nonatomic) id<ETAcknowledgmentPickerDelegate> delegate;
@property (retain, nonatomic) CKChatItem *chatItem;
@end

static const void *ETPlusButtonKey = &ETPlusButtonKey, *ETRemoveBadgeKey = &ETRemoveBadgeKey;

// The emoji tapback the next tapback IMMessage carries: set when an emoji is picked (add) or the ✕ badge is tapped (remove).
@interface ETPendingTapback : NSObject
@property (nonatomic, copy) NSString *emoji, *quote, *kind;
@property (nonatomic) BOOL removal;
@end
@implementation ETPendingTapback
@end

static ETPendingTapback *ETPending;

static void ETTargetOfPicker(CKMessageAcknowledgmentPickerBarViewController *picker, NSString **quote, NSString **kind) {
	id imChatItem = picker.chatItem.IMChatItem;
	NSAttributedString *attributed = [imChatItem respondsToSelector:@selector(text)] ? [imChatItem valueForKey:@"text"] : nil;
	NSString *text = [[attributed string] stringByReplacingOccurrencesOfString:@"￼" withString:@""];
	*quote = text.length ? text : nil;
	if (text.length) { *kind = @"text"; return; }
	NSString *name = NSStringFromClass([imChatItem class]);
	if ([name containsString:@"Image"] || [name containsString:@"Photo"]) *kind = @"image";
	else if ([name containsString:@"Movie"] || [name containsString:@"Video"]) *kind = @"movie";
	else if ([name containsString:@"Audio"]) *kind = @"audio";
	else *kind = @"attachment";
}

static id ETFromMeAcknowledgment(id aggregate) {
	return ETValue(ETIMAggregate(aggregate), @"fromMeAcknowledgement");
}

// Emoji of your own current tapback on the picker's message part, nil if none or classic.
// messageAcknowledgments holds one CKAggregateAcknowledgmentChatItem per part, not single tapbacks.
static NSString *ETComputeMyEmojiForPicker(CKMessageAcknowledgmentPickerBarViewController *picker) {
	CKChatItem *chatItem = ETValue(picker, @"chatItem");
	id mine = nil;
	for (id entry in ETValue(chatItem, @"messageAcknowledgments")) {
		mine = ETFromMeAcknowledgment(entry);
		if (mine) break;
	}
	if (!mine) mine = ETFromMeAcknowledgment(ETValue(chatItem, @"aggregateAcknowledgmentChatItem"));
	NSString *emoji = mine ? ETEmojiOfAcknowledgment(mine) : nil;
	ETLog(@"Send", [NSString stringWithFormat:@"my tapback: %@ emoji=%@", NSStringFromClass([mine class]), emoji]);
	return emoji;
}

// The picker bar lays out many times while it animates in: parse the tapbacks once per message, not on every pass.
static const void *ETMyEmojiCacheKey = &ETMyEmojiCacheKey;

static NSString *ETMyEmojiForPicker(CKMessageAcknowledgmentPickerBarViewController *picker) {
	if (!picker) return nil; // objc_setAssociatedObject(nil) crashes; the item's delegate is not set during loadView
	id chatItem = ETValue(picker, @"chatItem");
	NSArray *cached = objc_getAssociatedObject(picker, ETMyEmojiCacheKey);
	if (cached && cached[0] == (chatItem ?: [NSNull null])) return cached[1] == [NSNull null] ? nil : cached[1];
	NSString *emoji = ETComputeMyEmojiForPicker(picker);
	objc_setAssociatedObject(picker, ETMyEmojiCacheKey, @[chatItem ?: [NSNull null], emoji ?: [NSNull null]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	return emoji;
}

// Dropped when no tapback is built in time (3 s for an add, 5 s for a removal).
static void ETSetPending(NSString *emoji, NSString *quote, NSString *kind, BOOL removal) {
	ETPendingTapback *pending = [ETPendingTapback new];
	pending.emoji = emoji;
	pending.quote = quote;
	pending.kind = kind;
	pending.removal = removal;
	ETPending = pending;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((removal ? 5 : 3) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (ETPending != pending) return;
		ETLog(@"Send", @"pending emoji tapback expired (no tapback was built)");
		ETPending = nil;
	});
	ETLog(@"Send", [NSString stringWithFormat:@"sending %@ %@ kind=%@", removal ? @"remove" : @"add", emoji, kind]);
}

static CKMessageAcknowledgmentPickerBarViewController *ETPickerOfPickerView(CKMessageAcknowledgmentPickerBarView *view) {
	CKMessageAcknowledgmentPickerBarItemView *item = view.acknowledgmentViews.firstObject;
	id picker = [item respondsToSelector:@selector(delegate)] ? item.delegate : nil;
	return [picker respondsToSelector:@selector(chatItem)] ? picker : nil;
}

@interface ETFullScreenBalloonController : UIViewController
- (void)dismissImmediatelyWithNoAnimations;
@end

@interface ETAdaptivePresentationController : NSObject
+ (instancetype)sharedInstance;
- (void)dismissViewControllerAnimated:(BOOL)animated completion:(void (^)(void))completion;
@end

// Tapping an existing tapback shows the picker in a CKFullScreenBalloonViewController (own window, not a context menu).
static UIViewController *ETFullScreenBalloonOfPicker(UIViewController *picker) {
	Class fullScreenClass = objc_getClass("CKFullScreenBalloonViewController");
	for (UIViewController *vc = picker; vc; vc = vc.parentViewController ?: vc.presentingViewController) {
		if (fullScreenClass && [vc isKindOfClass:fullScreenClass]) return vc;
	}
	return nil;
}

static void ETDismissFullScreenBalloon(UIViewController *fullScreen) {
	ETLog(@"Send", [NSString stringWithFormat:@"dismissing %@", NSStringFromClass([fullScreen class])]);
	if ([fullScreen respondsToSelector:@selector(dismissImmediatelyWithNoAnimations)]) [(ETFullScreenBalloonController *)fullScreen dismissImmediatelyWithNoAnimations];
	// Still on screen: close it through the presentation controller that owns its window.
	Class presenterClass = objc_getClass("CKAdaptivePresentationController");
	if (fullScreen.view.window && [presenterClass respondsToSelector:@selector(sharedInstance)]) {
		ETLog(@"Send", @"still presented, dismissing through CKAdaptivePresentationController");
		[[(Class)presenterClass sharedInstance] dismissViewControllerAnimated:NO completion:nil];
	}
}

// How long the context menu needs to disappear: the emoji sheet cannot take the keyboard before that.
// 0.45 was the first safe value; the log shows this wait is ~80% of the time before the keyboard starts. If the keyboard
// shows as a frozen snapshot, raise it again.
static const double ETMenuDismissDelay = 0.3;

static void ETOpenEmojiKeyboard(CKMessageAcknowledgmentPickerBarViewController *picker) {
	// On iOS 17.1.1 the picker's delegate is the CKChatController itself; otherwise try one level up.
	SEL sendSel = @selector(sendMessageAcknowledgment:chatItem:previewController:);
	id delegate = picker.delegate;
	CKChatController *chat = delegate;
	if (![chat respondsToSelector:sendSel] && [delegate respondsToSelector:@selector(delegate)]) chat = [delegate valueForKey:@"delegate"];
	id chatItem = picker.chatItem;
	if (![chat respondsToSelector:sendSel] || ![chat isKindOfClass:[UIViewController class]] || !chatItem) {
		ETLog(@"Send", [NSString stringWithFormat:@"cannot open emoji picker: delegate=%@ chat=%@", NSStringFromClass([delegate class]), NSStringFromClass([chat class])]);
		return;
	}
	NSString *quote, *kind;
	ETTargetOfPicker(picker, &quote, &kind);
	__weak CKChatController *weakChat = chat;
	void (^onPick)(NSString *) = ^(NSString *emoji) {
		CKChatController *strongChat = weakChat;
		if (!strongChat) return;
		@try {
			ETSetPending(emoji, quote, kind, NO);
			[strongChat sendMessageAcknowledgment:ETTapbackHeart chatItem:chatItem previewController:nil];
		} @catch (NSException *e) {
			ETPending = nil;
			ETLog(@"Send", [NSString stringWithFormat:@"send failed: %@", e]);
		}
	};
	UIViewController *fullScreen = ETFullScreenBalloonOfPicker(picker);
	if (fullScreen) {
		// Dismissed without animation: no reason to wait, present on the next run loop turn.
		ETDismissFullScreenBalloon(fullScreen);
		dispatch_async(dispatch_get_main_queue(), ^{
			ETPresentEmojiSheet(weakChat, onPick);
		});
		return;
	}
	ETDismissTranscriptContextMenu(chat);
	// dismissMenu has no completion; present once the menu's dismiss animation is over (tune ETMenuDismissDelay).
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ETMenuDismissDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		ETPresentEmojiSheet(weakChat, onPick);
	});
}

#pragma mark - Picker bar: emoji button


static UIView *ETOverlayHost(UIView *view) {
	CGSize screen = [UIScreen mainScreen].bounds.size;
	UIView *host = view.superview;
	while (host && !(host.bounds.size.width >= screen.width - 1 && host.bounds.size.height >= screen.height * 0.5)) host = host.superview;
	return host;
}

// The picker button glyph: iOS 18 draws a light grey outlined smiley there. The size follows the button (36pt up to the
// pill height).
static UIImage *ETSmileyImage(CGFloat buttonSide) {
	UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:(buttonSide > 0 ? buttonSide : 36) * 0.45 weight:UIImageSymbolWeightSemibold];
	return [UIImage systemImageNamed:@"face.smiling" withConfiguration:config]
		?: [UIImage systemImageNamed:@"plus" withConfiguration:config];
}

static UIButton *ETPlusButton(UIView *bar, UIView *host) {
	UIButton *plus = objc_getAssociatedObject(bar, ETPlusButtonKey);
	if (!plus) {
		plus = [UIButton buttonWithType:UIButtonTypeSystem];
		plus.tintColor = [UIColor tertiaryLabelColor];
		plus.layer.shadowColor = [UIColor blackColor].CGColor;
		plus.layer.shadowOpacity = 0.12;
		[plus addTarget:bar action:@selector(et_plusTapped:) forControlEvents:UIControlEventTouchUpInside];
		objc_setAssociatedObject(bar, ETPlusButtonKey, plus, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	if (plus.superview != host) [host addSubview:plus];
	return plus;
}

static UIButton *ETRemoveBadge(UIView *bar, UIView *host) {
	UIButton *badge = objc_getAssociatedObject(bar, ETRemoveBadgeKey);
	if (!badge) {
		badge = [UIButton buttonWithType:UIButtonTypeSystem];
		badge.tintColor = [UIColor whiteColor];
		badge.backgroundColor = [UIColor systemGrayColor];
		badge.layer.borderColor = [UIColor systemBackgroundColor].CGColor;
		[badge addTarget:bar action:@selector(et_removeTapped:) forControlEvents:UIControlEventTouchUpInside];
		objc_setAssociatedObject(bar, ETRemoveBadgeKey, badge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	if (badge.superview != host) [host addSubview:badge];
	return badge;
}

// Right of the pill (left when that side has more room), sized to the pill height and never under 36pt: when the room is
// tight the gaps shrink instead, the button only stays on screen. Only when even 36pt does not fit beside the pill
// (Display Zoom: the pill takes the whole width) the button gets its own row above the pill, at its right end (below
// the pill when it is too close to the top).
// Idea for later: a 7th slot inside the pill like iOS 18. ChatKit sizes the pill itself (_ackViewsBoundsWidth) and
// re-lays its six items after us, so that needs hooks into its own width computation, separately for 16 and 17.
static void ETPlaceButton(UIButton *plus, CGRect pillFrame, UIView *host) {
	CGFloat gap = 6, minSide = 36, width = host.bounds.size.width;
	CGFloat rightRoom = width - CGRectGetMaxX(pillFrame) - 2 * gap;
	CGFloat leftRoom = CGRectGetMinX(pillFrame) - 2 * gap;
	BOOL right = rightRoom >= minSide || rightRoom >= leftRoom;
	// Room between the pill and the screen edge, without the gaps.
	CGFloat space = right ? width - CGRectGetMaxX(pillFrame) : CGRectGetMinX(pillFrame);
	CGFloat side, x, y;
	if (space >= minSide + 2) {
		side = MAX(minSide, MIN(pillFrame.size.height, right ? rightRoom : leftRoom));
		x = right ? MIN(CGRectGetMaxX(pillFrame) + gap, width - side) : MAX(0, CGRectGetMinX(pillFrame) - gap - side);
		y = CGRectGetMidY(pillFrame) - side / 2;
	} else {
		side = MAX(minSide, pillFrame.size.height);
		x = CGRectGetMaxX(pillFrame) - side;
		y = CGRectGetMinY(pillFrame) - gap - side;
		// The ✕ badge sticks out above the button: keep both clear of the status bar.
		if (y - side * 0.11 < host.safeAreaInsets.top) y = CGRectGetMaxY(pillFrame) + gap;
	}
	plus.frame = CGRectMake(x, y, side, side);
	plus.layer.cornerRadius = side / 2;
	plus.layer.shadowRadius = side * 0.17;
	plus.layer.shadowOffset = CGSizeMake(0, side * 0.055);
}

// Your current tapback is an emoji: the button shows it, selected (blue); tapping it opens the keyboard to change it.
static void ETStylePlusButton(UIButton *plus, UIView *pill, NSString *emoji) {
	if (emoji) {
		[plus setImage:nil forState:UIControlStateNormal];
		[plus setTitle:emoji forState:UIControlStateNormal];
		plus.titleLabel.font = [UIFont systemFontOfSize:plus.bounds.size.width * 0.55];
		plus.backgroundColor = [UIColor systemBlueColor];
		plus.accessibilityLabel = [NSString stringWithFormat:@"Change %@", emoji];
	} else {
		[plus setTitle:nil forState:UIControlStateNormal];
		[plus setImage:ETSmileyImage(plus.bounds.size.width) forState:UIControlStateNormal];
		plus.tintColor = [UIColor tertiaryLabelColor]; // light grey, like iOS 18
		plus.backgroundColor = pill.backgroundColor ?: [UIColor secondarySystemBackgroundColor];
		plus.accessibilityLabel = @"Emoji";
	}
}

%hook CKMessageAcknowledgmentPickerBarView

// ChatKit re-lays its six items after our layout, so the pill is left untouched and the emoji button is a separate
// round button beside it (right side, or left when there is no room). It is hosted in the full-screen overlay view:
// the picker's own view is only as large as the pill, so a button outside it gets no touches.
- (void)layoutSubviews {
	%orig;
	if (!ETTweakEnabled()) {
		[(UIView *)objc_getAssociatedObject(self, ETPlusButtonKey) setHidden:YES];
		[(UIView *)objc_getAssociatedObject(self, ETRemoveBadgeKey) setHidden:YES];
		return;
	}
	UIView *host = ETOverlayHost(self);
	UIView *pill = nil;
	@try { pill = [self valueForKey:@"_pillBubble"]; } @catch (__unused NSException *e) {}
	if (!host || ![pill isKindOfClass:[UIView class]] || !pill.superview) return;

	UIButton *plus = ETPlusButton(self, host);
	plus.hidden = NO;
	ETPlaceButton(plus, [pill.superview convertRect:pill.frame toView:host], host);
	plus.alpha = pill.alpha;
	NSString *emoji = ETMyEmojiForPicker(ETPickerOfPickerView(self));
	ETStylePlusButton(plus, pill, emoji);
	[host bringSubviewToFront:plus];

	// ✕ badge on the top-right corner of your emoji: removes it (like the ✕ on iOS 18's emoji placeholder).
	UIButton *badge = ETRemoveBadge(self, host);
	// Everything scales with the emoji circle (it is 36pt up to the pill height).
	CGFloat plusSide = plus.frame.size.width;
	CGFloat badgeSide = round(plusSide * 0.42);
	badge.frame = CGRectMake(CGRectGetMaxX(plus.frame) - badgeSide + plusSide * 0.08, CGRectGetMinY(plus.frame) - plusSide * 0.11, badgeSide, badgeSide);
	badge.layer.cornerRadius = badgeSide / 2;
	badge.layer.borderWidth = MAX(1, round(badgeSide * 0.06));
	UIImageSymbolConfiguration *xmarkConfig = [UIImageSymbolConfiguration configurationWithPointSize:badgeSide * 0.4 weight:UIImageSymbolWeightBold];
	[badge setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:xmarkConfig] forState:UIControlStateNormal];
	badge.hidden = emoji == nil;
	badge.alpha = pill.alpha;
	badge.accessibilityLabel = emoji ? [NSString stringWithFormat:@"Remove %@", emoji] : nil;
	[host bringSubviewToFront:badge];
}

%new
- (void)et_removeTapped:(UIButton *)button {
	CKMessageAcknowledgmentPickerBarViewController *picker = ETPickerOfPickerView(self);
	NSString *emoji = ETMyEmojiForPicker(picker);
	ETLog(@"Send", [NSString stringWithFormat:@"remove badge tapped (%@)", emoji]);
	if (!picker || !emoji) return;
	// Same call ChatKit makes when you deselect your tapback; the IMMessage factory adds the emoji.
	NSString *quote, *kind;
	ETTargetOfPicker(picker, &quote, &kind);
	ETSetPending(emoji, quote, kind, YES);
	@try {
		[picker.delegate messageAcknowledgmentPickerViewController:picker didPickAcknowledgment:ETTapbackHeartRemove];
	} @catch (NSException *e) {
		ETPending = nil;
		ETLog(@"Send", [NSString stringWithFormat:@"remove failed: %@", e]);
	}
}

%new
- (void)et_plusTapped:(UIButton *)button {
	CKMessageAcknowledgmentPickerBarViewController *picker = ETPickerOfPickerView(self);
	if (!picker) return;
	ETLog(@"Send", @"emoji button tapped");
	ETOpenEmojiKeyboard(picker);
}

%end

#pragma mark - Picker: no item selected when your tapback is an emoji

// Emoji of your tapback on the picker being built (set in loadView, read when its bar view is created).
static NSString *ETBuildingPickerEmoji;

%hook CKMessageAcknowledgmentPickerBarViewController
- (void)loadView {
	ETBuildingPickerEmoji = ETMyEmojiForPicker(self);
	%orig;
	ETBuildingPickerEmoji = nil;
}
%end

// Locally an emoji tapback is stored as type 2000, so ChatKit would select the heart; select nothing instead.
%group PickerBarInit
%hook CKMessageAcknowledgmentPickerBarView
- (id)initWithGroupCounts:(id)counts selectedType:(long long)selectedType orientation:(signed char)orientation serviceName:(id)serviceName {
	if (ETBuildingPickerEmoji && selectedType == ETTapbackHeart) selectedType = 0;
	return %orig(counts, selectedType, orientation, serviceName);
}
%end
%end

// iOS 15: no serviceName:.
%group PickerBarInit15
%hook CKMessageAcknowledgmentPickerBarView
- (id)initWithGroupCounts:(id)counts selectedType:(long long)selectedType orientation:(signed char)orientation {
	if (ETBuildingPickerEmoji && selectedType == ETTapbackHeart) selectedType = 0;
	return %orig(counts, selectedType, orientation);
}
%end
%end

#pragma mark - Heart item: not selected when your tapback is an emoji (fallback)

// Locally an emoji tapback is stored as type 2000, so ChatKit selects the heart. The heart item knows its picker
// (delegate) once laid out: unselect it and let the bar redraw the emoji button as your emoji.
%hook CKMessageAcknowledgmentPickerBarItemView
- (void)layoutSubviews {
	%orig;
	if (self.messageAcknowledgmentType != ETTapbackHeart || !self.displaySelected) return;
	// The first layout happens inside loadView, before the delegate is set: use the emoji of the picker being built.
	NSString *mine = self.delegate ? ETMyEmojiForPicker(self.delegate) : ETBuildingPickerEmoji;
	if (!mine) return;
	if ([self respondsToSelector:@selector(setSelected:)]) [(id)self setSelected:NO];
	UIView *bar = self.superview;
	Class barClass = objc_getClass("CKMessageAcknowledgmentPickerBarView");
	while (bar && ![bar isKindOfClass:barClass]) bar = bar.superview;
	[bar setNeedsLayout];
}
%end

#pragma mark - Tapback message content

%hook IMMessage

+ (id)instantMessageWithAssociatedMessageContent:(id)content flags:(unsigned long long)flags associatedMessageGUID:(id)guid associatedMessageType:(long long)type associatedMessageRange:(NSRange)range messageSummaryInfo:(id)info threadIdentifier:(id)threadIdentifier {
	ETPendingTapback *pending = ETPending;
	if (!ETTweakEnabled() || !pending) return %orig;
	ETPending = nil;
	NSString *emoji = pending.emoji, *quote = pending.quote, *kind = pending.kind;
	BOOL removal = pending.removal;
	if (type != (removal ? ETTapbackHeartRemove : ETTapbackHeart)) {
		ETLog(@"Send", [NSString stringWithFormat:@"heart path built type %lld, not the expected %@; emoji %@ not sent", type, removal ? @"removal" : @"add", emoji]);
		return %orig;
	}

	NSString *summaryKey = ETSymbolString("IMMessageSummaryInfoSummary", @"ams");
	if (!quote && [info isKindOfClass:[NSDictionary class]]) quote = info[summaryKey];
	NSString *text = [ETTapbackParser fallbackTextForEmoji:emoji quote:quote kind:kind removal:removal language:[ETTapbackParser preferredLanguage]];
	if (!text) return %orig;

	NSAttributedString *body = [[NSAttributedString alloc] initWithString:text attributes:@{ @"__kIMMessagePartAttributeName": @0 }];
	// The emoji lives in the body text only, and without the tweak it shows as a heart.
	NSDictionary *summary = [info isKindOfClass:[NSDictionary class]] ? info : nil;
	ETLog(@"Send", [NSString stringWithFormat:@"emoji tapback %@ %@ on %@", removal ? @"remove" : @"add", emoji, guid]);
	ETLog(@"Send", [NSString stringWithFormat:@"content=%@ summaryInfo keys=%@ range=%@", ETRedact(text), [[summary allKeys] componentsJoinedByString:@","], NSStringFromRange(range)]);
	return %orig(body, flags, guid, type, range, summary, threadIdentifier);
}

%end

%ctor {
	%init;
	Class bar = objc_getClass("CKMessageAcknowledgmentPickerBarView");
	if (bar && [bar instancesRespondToSelector:@selector(initWithGroupCounts:selectedType:orientation:serviceName:)]) {
		%init(PickerBarInit);
	} else if (bar && [bar instancesRespondToSelector:@selector(initWithGroupCounts:selectedType:orientation:)]) {
		%init(PickerBarInit15);
	}
}
