// UnsendBadgeUI: a small tag "↩︎ Unsend Prevented ✋" next to a message whose unsend Tapbacks18 blocked (Block Unsend). imagent
// records the message in ETUnsendMarks when it blocks the unsend; this file draws the tag in Messages. Text and rich
// balloons only (CKTranscriptBalloonCell); photos and other media cells are not tagged.
// Placement: beside the bubble, aligned with its top edge, on the free side; when the bubble leaves no room, it straddles the top edge.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <notify.h>
#import "ETLog.h"
#import "ETSettings.h"
#import "ETUnsendMarks.h"

// Private chat item properties, read from `id` values (ARC needs a visible declaration); every call is guarded by respondsToSelector:.
@interface NSObject (ETUnsendBadge)
- (id)message;
- (id)guid;
- (long long)index;
@end

@interface CKTranscriptBalloonCell : UICollectionViewCell
@property (nonatomic, strong) UILabel *etUnsendBadge;
@property (nonatomic, copy) NSString *etUnsendKey;
@property (nonatomic, retain) UIView *balloonView;
- (void)et_layoutUnsendBadge;
@end

static NSString *ETUnsendKeyForChatItem(id chatItem) {
	if (![chatItem respondsToSelector:@selector(message)] || ![chatItem respondsToSelector:@selector(index)]) return nil;
	id message = [chatItem message];
	NSString *guid = [message respondsToSelector:@selector(guid)] ? [message guid] : nil;
	return [guid isKindOfClass:[NSString class]] && guid.length ? ETUnsendMarkKey(guid, [chatItem index]) : nil;
}

%group UnsendBadge
%hook CKTranscriptBalloonCell
%property (nonatomic, strong) UILabel *etUnsendBadge;
%property (nonatomic, copy) NSString *etUnsendKey;

- (void)configureForChatItem:(id)chatItem context:(id)context {
	%orig;
	self.etUnsendKey = ETUnsendKeyForChatItem(chatItem);
	[self setNeedsLayout];
}

- (void)prepareForReuse {
	%orig;
	self.etUnsendKey = nil;
	self.etUnsendBadge.hidden = YES;
}

- (void)layoutSubviews {
	%orig;
	[self et_layoutUnsendBadge];
}

%new(v@:)
- (void)et_layoutUnsendBadge {
	UILabel *badge = self.etUnsendBadge;
	UIView *balloon = self.balloonView;
	BOOL show = self.etUnsendKey && ETTweakEnabled() && ETUnsendMarked(self.etUnsendKey) && balloon && !balloon.hidden && !CGRectIsEmpty(balloon.bounds);
	if (!show) {
		badge.hidden = YES;
		return;
	}
	if (!badge) {
		badge = [[UILabel alloc] init];
		badge.text = @"↩︎ Unsend Prevented ✋";
		badge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
		badge.textColor = [UIColor secondaryLabelColor];
		badge.backgroundColor = [UIColor secondarySystemFillColor];
		badge.textAlignment = NSTextAlignmentCenter;
		badge.layer.cornerRadius = 9;
		badge.layer.masksToBounds = YES;
		badge.userInteractionEnabled = NO;
		[self.contentView addSubview:badge];
		self.etUnsendBadge = badge;
	}
	badge.hidden = NO;
	CGFloat width = ceil([badge sizeThatFits:CGSizeMake(200, 18)].width) + 14, height = 18, gap = 6;
	CGRect bubble = [self.contentView convertRect:balloon.frame fromView:balloon.superview];
	CGFloat total = self.contentView.bounds.size.width;
	BOOL leftAligned = CGRectGetMidX(bubble) < total / 2;
	CGFloat x = leftAligned ? CGRectGetMaxX(bubble) + gap : CGRectGetMinX(bubble) - gap - width;
	CGFloat y = CGRectGetMinY(bubble);
	if (x < 4 || x + width > total - 4) { // no room beside the bubble: straddle its top edge on the free side
		x = leftAligned ? MAX(CGRectGetMinX(bubble), 4) : MIN(CGRectGetMaxX(bubble) - width, total - 4 - width);
		y = CGRectGetMinY(bubble) - height / 2;
	}
	badge.frame = CGRectIntegral(CGRectMake(x, y, width, height));
	[self.contentView bringSubviewToFront:badge];
}
%end
%end

// imagent marked a message while its cell is on screen: read the list again and lay out every visible cell.
static void ETRefreshBadges(UIView *view) {
	if ([view isKindOfClass:objc_getClass("CKTranscriptBalloonCell")]) [(CKTranscriptBalloonCell *)view et_layoutUnsendBadge];
	for (UIView *subview in view.subviews) ETRefreshBadges(subview);
}

%ctor {
	if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"MobileSMS"]) return;
	Class cell = objc_getClass("CKTranscriptBalloonCell");
	if (!cell || !class_getInstanceMethod(cell, NSSelectorFromString(@"configureForChatItem:context:"))) {
		ETLog(@"UI", @"CKTranscriptBalloonCell not found, unsend tag disabled");
		return;
	}
	%init(UnsendBadge);
	int token;
	notify_register_dispatch(ETUnsendMarksChangedNotification, &token, dispatch_get_main_queue(), ^(int t) {
		ETUnsendMarksReload();
		for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
			if (![scene isKindOfClass:[UIWindowScene class]]) continue;
			for (UIWindow *window in ((UIWindowScene *)scene).windows) ETRefreshBadges(window);
		}
	});
	ETLog(@"UI", @"hooked CKTranscriptBalloonCell (unsend tag)");
}
