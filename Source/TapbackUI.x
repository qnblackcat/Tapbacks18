// TapbackUI: draw emoji tapbacks in ChatKit: the transcript tapback platter (one circle per person in groups), the
// "who reacted" panel and the conversation list preview.
// They are stored as classic hearts (2000/3000) with the emoji in the body text, so ChatKit has no glyph for them.
// Verified on iOS 17.1.1 (21B91) and 16.3 (20D47); the iOS 15 list preview hook follows the 19A346 headers, untested.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "ETLog.h"
#import "ETTapbackParser.h"
#import "ETUtil.h"
#import "ETSettings.h"
#import "ETAcknowledgment.h"

@interface IMHandle : NSObject
@property (readonly, nonatomic) NSString *ID;
@end

@interface IMAssociatedMessageChatItem : NSObject
@property (readonly, nonatomic) NSDate *time;
@property (readonly, nonatomic) IMHandle *sender;
@property (readonly, nonatomic) BOOL isFromMe;
@property (readonly, nonatomic) long long associatedMessageType;
- (id)_imAssociatedMessageItem;
@end

@interface CKAcknowledgmentGlyphView : UIView
+ (instancetype)glyphViewForAcknowledgmentType:(long long)type glyphColor:(signed char)color;
@property (nonatomic, retain) UIColor *glyphColor;
- (instancetype)initWithFrame:(CGRect)frame color:(BOOL)color;
@end

@interface CKAcknowledgmentBalloonView : UIView
@property (retain, nonatomic) UIView *glyphView;
@end

@interface CKAssociatedMessageTranscriptCell : UIView
@end

@interface _CKAcknowledgmentTally : NSObject
@property (nonatomic, copy) NSArray *contacts;
@property (nonatomic, copy) NSArray *senders;
@property (nonatomic) long long type;
- (instancetype)initWithType:(long long)type senders:(NSArray *)senders;
@end

@interface CKGroupAcknowledgmentVotingViewController : UIViewController
@property (nonatomic, copy) NSArray *tallies;
@property (nonatomic, retain) id chatItem;
@end

@interface _CKAcknowledgmentVoteCountView : UIView
@property (nonatomic, retain) UIImageView *ackIconImageView;
@end

@interface CKAcknowledgmentIconCollectionReusableView : UICollectionReusableView
@property (nonatomic, retain) UIImageView *glyphImageView;
+ (NSString *)supplementaryViewKind;
@end

@interface CKAcknowledgmentVoteCountCollectionReusableView : UICollectionReusableView
@property (nonatomic, retain) UILabel *countLabel;
@end

// Entry animation of the panel: its own icon / count views, shown before the collection view's real ones.
@interface _CKAcknowledgementSectionAnimator : NSObject
@property (nonatomic, retain) UIImageView *ackIconView;
@property (nonatomic, retain) UILabel *voteCountLabel;
@property (nonatomic) unsigned long long ackVoteCount;
@property (nonatomic, retain) id entityToShow;
@end

@interface CKGroupAcknowledgmentVotingLayout : UICollectionViewLayout
@end

static const void *ETEmojiLabelKey = &ETEmojiLabelKey;
static const void *ETBehindCirclesKey = &ETBehindCirclesKey;
static const void *ETWantsCirclesKey = &ETWantsCirclesKey;

// Group chats (iOS 18 look): the newest tapback keeps ChatKit's platter, earlier ones from other people are drawn as
// separate circles behind it. Both numbers are estimates relative to the classic glyph frame, tune with the "stack" log.
static const CGFloat ETCircleScale = 1.1;  // circle diameter / glyph side
static const CGFloat ETCircleStep = 0.85;  // center distance between circles / circle diameter
static const NSUInteger ETMaxBehind = 3;

@interface ETReaction : NSObject
@property (nonatomic, copy) NSString *emoji; // nil = classic tapback
@property (nonatomic) long long type;        // classic type (2000...2005)
@property (nonatomic) BOOL fromMe;
@end
@implementation ETReaction
@end

// Emoji of the latest tapback, or nil for classic tapbacks (left to ChatKit).
static NSString *ETEmojiForAggregate(id chatItem) {
	if (!ETTweakEnabled()) return nil;
	IMAssociatedMessageChatItem *newest = nil;
	for (IMAssociatedMessageChatItem *ack in ETAcknowledgments(chatItem)) {
		if (!newest || [ack.time compare:newest.time] == NSOrderedDescending) newest = ack;
	}
	NSString *emoji = ETEmojiOfAcknowledgment(newest);
	return emoji.length ? emoji : nil;
}

// One current tapback per person (latest wins, removals dropped), oldest first.
static NSArray<ETReaction *> *ETReactionsForAggregate(id chatItem) {
	if (!ETTweakEnabled()) return nil;
	NSMutableDictionary<NSString *, IMAssociatedMessageChatItem *> *latest = [NSMutableDictionary dictionary];
	for (IMAssociatedMessageChatItem *ack in ETAcknowledgments(chatItem)) {
		NSString *key = ack.isFromMe ? @"me" : (ack.sender.ID ?: [NSString stringWithFormat:@"%p", ack]);
		IMAssociatedMessageChatItem *prev = latest[key];
		if (!prev || [ack.time compare:prev.time] == NSOrderedDescending) latest[key] = ack;
	}
	NSArray<IMAssociatedMessageChatItem *> *sorted = [latest.allValues sortedArrayUsingComparator:^NSComparisonResult(IMAssociatedMessageChatItem *a, IMAssociatedMessageChatItem *b) {
		return [a.time compare:b.time];
	}];
	NSMutableArray<ETReaction *> *result = [NSMutableArray array];
	for (IMAssociatedMessageChatItem *ack in sorted) {
		ETParsedTapback *parsed = ETTapbackOfAcknowledgment(ack);
		if (parsed.isRemoval || ack.associatedMessageType >= 3000) continue;
		ETReaction *reaction = [ETReaction new];
		reaction.emoji = parsed.emoji.length ? parsed.emoji : nil;
		reaction.type = ack.associatedMessageType;
		reaction.fromMe = ack.isFromMe;
		[result addObject:reaction];
	}
	return result;
}

static UILabel *ETEmojiLabel(UIView *view, BOOL create) {
	UILabel *label = objc_getAssociatedObject(view, ETEmojiLabelKey);
	if (!label && create) {
		label = [UILabel new];
		label.textAlignment = NSTextAlignmentCenter;
		label.adjustsFontSizeToFitWidth = YES;
		label.minimumScaleFactor = 0.5;
		label.isAccessibilityElement = NO;
		[view addSubview:label];
		objc_setAssociatedObject(view, ETEmojiLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	return label;
}

// Same place and size as a classic glyph when ChatKit laid one out, otherwise the platter's center.
// Glyph frame seen for a platter of a given size and tail direction. ChatKit reloads every transcript cell when a
// tapback is added and the (hidden) glyph often has no frame yet; using the remembered frame keeps every emoji in
// place instead of hiding it until the glyph is laid out (which made all emoji tapbacks blink).
static NSMutableDictionary<NSString *, NSValue *> *ETGlyphFrames;

static NSString *ETGlyphFrameKey(UIView *view) {
	BOOL inverted = [view respondsToSelector:@selector(invertTailDirection)] && [[view valueForKey:@"invertTailDirection"] boolValue];
	return [NSString stringWithFormat:@"%.1fx%.1f-%d", view.bounds.size.width, view.bounds.size.height, inverted];
}

// ChatKit's glyph view of a classic tapback, white (the look on the blue platter); nil when the class is missing.
static UIView *ETStockGlyphView(long long type) {
	Class glyphClass = objc_getClass("CKAcknowledgmentGlyphView");
	return [glyphClass respondsToSelector:@selector(glyphViewForAcknowledgmentType:glyphColor:)]
		? [glyphClass glyphViewForAcknowledgmentType:type glyphColor:0] : nil;
}

// ChatKit's own glyph of a classic tapback, drawn once into a white-on-transparent image so it can be tinted (grey on the
// grey circles, white on the blue one). Types whose glyph draws nothing off-platter come back nil: the caller falls back.
static UIImage *ETStockGlyphImage(long long type) {
	static NSMutableDictionary<NSNumber *, id> *cache;
	if (!cache) cache = [NSMutableDictionary dictionary];
	id cached = cache[@(type)];
	if (cached) return cached == (id)[NSNull null] ? nil : cached;

	UIImage *image = nil;
	UIView *glyph = ETStockGlyphView(type);
	if (glyph && !glyph.superview) { // never resize a view the transcript is showing
		const CGFloat side = 64;
		glyph.frame = CGRectMake(0, 0, side, side);
		[glyph layoutIfNeeded];
		UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
		UIImage *drawn = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
			[glyph.layer renderInContext:context.CGContext];
		}];
		// Tight bounding box of what was drawn (also the blank check): the glyph does not fill its frame.
		CGImageRef cg = drawn.CGImage;
		size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
		NSMutableData *alpha = [NSMutableData dataWithLength:w * h];
		CGContextRef bitmap = CGBitmapContextCreate(alpha.mutableBytes, w, h, 8, w, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
		BOOL drewSomething = NO;
		if (bitmap) {
			CGContextDrawImage(bitmap, CGRectMake(0, 0, w, h), cg);
			const uint8_t *bytes = alpha.bytes;
			size_t minX = w, maxX = 0, minY = h, maxY = 0;
			for (size_t y = 0; y < h; y++) {
				for (size_t x = 0; x < w; x++) {
					if (bytes[y * w + x] <= 8) continue;
					drewSomething = YES;
					minX = MIN(minX, x); maxX = MAX(maxX, x); minY = MIN(minY, y); maxY = MAX(maxY, y);
				}
			}
			CGContextRelease(bitmap);
			if (drewSomething) {
				CGImageRef cropped = CGImageCreateWithImageInRect(cg, CGRectMake(minX, minY, maxX - minX + 1, maxY - minY + 1));
				if (cropped) {
					image = [[UIImage imageWithCGImage:cropped scale:drawn.scale orientation:UIImageOrientationUp] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
					CGImageRelease(cropped);
				}
			}
		}
		ETLog(@"UI", [NSString stringWithFormat:@"stock glyph type=%lld class=%@ drew=%d", type, NSStringFromClass([glyph class]), drewSomething]);
	}
	cache[@(type)] = image ?: [NSNull null];
	return image;
}

// Classic tapback glyph (tag 2): ChatKit's own when it renders off-platter, else SF Symbols (a UILabel for "HA HA"). ChatKit's own glyph views drew nothing
// for some types when used outside its platter, and their color/glyphColor parameters are undocumented.
static UIView *ETClassicGlyph(long long type, BOOL fromMe) {
	UIColor *tint = fromMe ? [UIColor whiteColor] : (type == ETTapbackHeart ? [UIColor systemPinkColor] : [UIColor colorWithWhite:0.5 alpha:1]);
	UIImage *stock = ETStockGlyphImage(type);
	if (stock) {
		UIImageView *imageView = [[UIImageView alloc] initWithImage:stock];
		imageView.contentMode = UIViewContentModeScaleAspectFit;
		imageView.tintColor = tint;
		return imageView;
	}
	NSString *symbol = nil;
	switch (type) {
		case 2000: symbol = @"heart.fill"; break;
		case 2001: symbol = @"hand.thumbsup.fill"; break;
		case 2002: symbol = @"hand.thumbsdown.fill"; break;
		case 2004: symbol = @"exclamationmark.2"; break;
		case 2005: symbol = @"questionmark"; break;
	}
	if (symbol) {
		UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithWeight:UIImageSymbolWeightBold];
		UIImage *image = [UIImage systemImageNamed:symbol withConfiguration:config];
		if (image) {
			UIImageView *imageView = [[UIImageView alloc] initWithImage:image];
			imageView.contentMode = UIViewContentModeScaleAspectFit;
			imageView.tintColor = tint;
			return imageView;
		}
	}
	UILabel *label = [UILabel new]; // 2003 "HA HA", or a type without a symbol
	label.text = type == 2003 ? @"HA\nHA" : @"?";
	label.numberOfLines = 2;
	label.textAlignment = NSTextAlignmentCenter;
	label.lineBreakMode = NSLineBreakByClipping; // never "…"
	label.adjustsFontSizeToFitWidth = YES;
	label.minimumScaleFactor = 0.5;
	label.textColor = tint;
	return label;
}

static UIColor *ETCircleColor(BOOL fromMe) {
	if (fromMe) return [UIColor colorWithRed:0.235 green:0.667 blue:1.0 alpha:1];
	return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
		return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithWhite:0.914 alpha:1];
	}];
}

static void ETRemoveBehindCircles(UIView *view) {
	for (UIView *circle in objc_getAssociatedObject(view, ETBehindCirclesKey)) [circle removeFromSuperview];
	objc_setAssociatedObject(view, ETBehindCirclesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Associated value: 1 = our circles are drawn and the newest tapback is someone else's, 2 = it is mine, nil = native look.
static NSInteger ETWantsCirclesMode(UIView *view) {
	return [objc_getAssociatedObject(view, ETWantsCirclesKey) integerValue];
}

static BOOL ETWantsCircles(UIView *view) {
	return ETWantsCirclesMode(view) > 0;
}

// Two or more people reacted: draw the iOS 18 look (one circle each), classic tapbacks included.
static BOOL ETShouldDrawCircles(NSArray<ETReaction *> *reactions) {
	return reactions.count >= 2;
}

// ChatKit draws an extra offset platter behind the main one when stackCount > 1; our own circles replace it.
// The decision is made before ChatKit configures the view (see -setStackCount: hook), so it never picks the stacked look.
// Computed once per configure and shared by ETPrepareStackClamp and ETApplyEmoji; nil when the lookup failed.
static NSArray<ETReaction *> *ETSafeReactions(id chatItem) {
	@try {
		return ETReactionsForAggregate(chatItem);
	} @catch (NSException *e) {
		ETLog(@"UI", [NSString stringWithFormat:@"stack lookup failed: %@", e]);
		return nil;
	}
}

static void ETPrepareStackClamp(UIView *view, NSArray<ETReaction *> *reactions) {
	NSInteger mode = 0;
	if (ETShouldDrawCircles(reactions)) mode = reactions.lastObject.fromMe ? 2 : 1;
	objc_setAssociatedObject(view, ETWantsCirclesKey, mode ? @(mode) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The gradient platter colours one part of the stack blue (the part that belongs to me). With our own circles only the
// newest tapback keeps the native platter, so when it is not mine the blue overlay would show up as a stray offset
// platter behind it: hide that layer then. Only the gradient: the grey fill of the newest platter is _solidPartsView.
static void ETSetGradientHidden(UIView *view, BOOL hidden) {
	@try {
		UIView *overlay = [view valueForKey:@"_gradientView"];
		if ([overlay isKindOfClass:[UIView class]]) overlay.hidden = hidden;
	} @catch (NSException *e) {}
}

static void ETUpdateColorOverlay(UIView *view) {
	NSInteger mode = ETWantsCirclesMode(view);
	if (mode) ETSetGradientHidden(view, mode == 1);
}

static void ETClampStackCount(UIView *view) {
	if (!ETWantsCircles(view) && ![objc_getAssociatedObject(view, ETBehindCirclesKey) count]) return;
	if ([[view valueForKey:@"stackCount"] unsignedLongLongValue] > 1) {
		ETLog(@"UI", [NSString stringWithFormat:@"clamp stackCount %@ on %@", [view valueForKey:@"stackCount"], NSStringFromClass([view class])]);
		[view setValue:@1 forKey:@"stackCount"];
	}
}

// Older tapbacks (closest to the newest first) as plain circles; positioned in ETLayoutBehindCircles.
static void ETApplyBehindCircles(UIView *view, NSArray<ETReaction *> *reactions) {
	ETRemoveBehindCircles(view);
	if (!ETShouldDrawCircles(reactions)) return;
	NSMutableArray<UIView *> *circles = [NSMutableArray array];
	for (NSInteger i = (NSInteger)reactions.count - 2; i >= 0 && circles.count < ETMaxBehind; i--) {
		ETReaction *r = reactions[i];
		UIView *circle = [UIView new];
		circle.backgroundColor = ETCircleColor(r.fromMe);
		circle.isAccessibilityElement = NO;
		circle.alpha = 0;
		if (r.emoji) {
			UILabel *label = [UILabel new];
			label.text = r.emoji;
			label.textAlignment = NSTextAlignmentCenter;
			label.tag = 1;
			[circle addSubview:label];
		} else {
			UIView *glyph = ETClassicGlyph(r.type, r.fromMe);
			glyph.tag = 2;
			[circle addSubview:glyph];
		}
		[view insertSubview:circle atIndex:0]; // under the platter, so the newest circle (with the tail) is on top
		[circles addObject:circle];
	}
	objc_setAssociatedObject(view, ETBehindCirclesKey, circles, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	ETClampStackCount(view);
}

static void ETLayoutBehindCircles(UIView *view, CGPoint center, CGFloat side) {
	NSArray<UIView *> *circles = objc_getAssociatedObject(view, ETBehindCirclesKey);
	if (!circles.count) return;
	CGFloat diameter = side * ETCircleScale;
	CGFloat step = diameter * ETCircleStep;
	// Older circles extend away from the tail: platters in the left half of the screen (received messages) have the tail
	// on the right, platters in the right half (sent messages) on the left.
	CGFloat midX = CGRectGetMidX([view convertRect:view.bounds toView:nil]);
	CGFloat width = view.window ? view.window.bounds.size.width : view.superview.bounds.size.width;
	CGFloat direction = midX >= width / 2 ? 1 : -1;
	for (NSUInteger i = 0; i < circles.count; i++) {
		UIView *circle = circles[i];
		circle.frame = CGRectMake(0, 0, diameter, diameter);
		circle.center = CGPointMake(center.x + direction * step * (i + 1), center.y);
		circle.layer.cornerRadius = diameter / 2;
		circle.layer.borderWidth = MAX(1, diameter * 0.04);
		// The platter's outline is the transcript background (white in light mode, black in dark mode).
		circle.layer.borderColor = [[UIColor systemBackgroundColor] resolvedColorWithTraitCollection:view.traitCollection].CGColor;
		circle.alpha = 1;
		UILabel *label = [circle viewWithTag:1];
		if (label) {
			label.font = [UIFont systemFontOfSize:diameter * 0.5];
			label.frame = circle.bounds;
		}
		UIView *glyph = [circle viewWithTag:2];
		if (glyph) {
			CGFloat g = diameter * 0.54;
			glyph.frame = CGRectMake((diameter - g) / 2, (diameter - g) / 2, g, g);
			if ([glyph isKindOfClass:[UILabel class]]) {
				// "HA HA": ChatKit draws it as a chunky rounded blob; approximate it with SF Rounded Heavy, tight lines.
				UILabel *text = (UILabel *)glyph;
				CGFloat fontSize = diameter * 0.37;
				UIFont *font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightHeavy];
				UIFontDescriptor *rounded = [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
				if (rounded) font = [UIFont fontWithDescriptor:rounded size:fontSize];
				NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
				style.alignment = NSTextAlignmentCenter;
				style.minimumLineHeight = style.maximumLineHeight = fontSize * 0.86;
				text.attributedText = [[NSAttributedString alloc] initWithString:@"HA\nHA" attributes:@{
					NSFontAttributeName: font, NSForegroundColorAttributeName: text.textColor, NSParagraphStyleAttributeName: style}];
				glyph.frame = CGRectInset(circle.bounds, diameter * 0.08, diameter * 0.08);
			}
		}
	}
	static int logged;
	if (logged < 3 && ETDebugEnabled()) {
		logged++;
		NSMutableArray *subs = [NSMutableArray array];
		for (UIView *sub in view.subviews) [subs addObject:NSStringFromClass([sub class])];
		ETLog(@"UI", [NSString stringWithFormat:@"stack %@ n=%lu diameter=%.1f step=%.1f dir=%.0f midX=%.1f width=%.1f stackCount=%@ coloredPart=%@ mode=%ld invertTail=%@ clips=%d/%d subviews=%@",
			NSStringFromClass([view class]), (unsigned long)circles.count, diameter, step, direction, midX, width, [view valueForKey:@"stackCount"], [view valueForKey:@"coloredPart"], (long)ETWantsCirclesMode(view),
			[view respondsToSelector:@selector(invertTailDirection)] ? [view valueForKey:@"invertTailDirection"] : @"-",
			view.clipsToBounds, view.superview.clipsToBounds, [subs componentsJoinedByString:@","]]);
	}
}

static void ETLayoutEmojiLabel(CKAcknowledgmentBalloonView *view) {
	UILabel *label = ETEmojiLabel(view, NO);
	BOOL hasLabel = label.text.length > 0;
	if (!hasLabel && ![objc_getAssociatedObject(view, ETBehindCirclesKey) count]) return;
	if (!ETGlyphFrames) ETGlyphFrames = [NSMutableDictionary dictionary];
	NSString *key = ETGlyphFrameKey(view);
	CGRect glyph = view.glyphView.frame;
	if (!CGRectIsEmpty(glyph)) ETGlyphFrames[key] = [NSValue valueWithCGRect:glyph];
	else if (ETGlyphFrames[key]) glyph = ETGlyphFrames[key].CGRectValue;
	if (CGRectIsEmpty(glyph)) {
		// Never seen this platter size: keep the last position, or stay hidden until the glyph is laid out.
		if (hasLabel) label.alpha = CGRectIsEmpty(label.frame) ? 0 : 1;
		return;
	}
	CGFloat side = MAX(glyph.size.width, glyph.size.height);
	CGPoint center = CGPointMake(CGRectGetMidX(glyph), CGRectGetMidY(glyph));
	ETLayoutBehindCircles(view, center, side);
	if (!hasLabel) return;
	// iOS 18 draws the emoji at about half the platter circle; 0.6 × the classic glyph frame matches it.
	label.font = [UIFont systemFontOfSize:side * 0.6];
	label.frame = CGRectMake(center.x - side / 2, center.y - side / 2, side, side);
	label.alpha = 1;
	[view bringSubviewToFront:label];

	static int logged;
	if (logged < 3 && ETDebugEnabled()) {
		logged++;
		ETLog(@"UI", [NSString stringWithFormat:@"layout %@ bounds=%@ glyph=%@ label=%@", NSStringFromClass([view class]),
			NSStringFromCGRect(view.bounds), NSStringFromCGRect(glyph), NSStringFromCGRect(label.frame)]);
	}
}

static void ETApplyEmoji(CKAcknowledgmentBalloonView *view, id chatItem, NSArray<ETReaction *> *reactions) {
	NSString *emoji = nil;
	@try {
		emoji = ETEmojiForAggregate(chatItem);
	} @catch (NSException *e) {
		ETLog(@"UI", [NSString stringWithFormat:@"emoji lookup failed: %@", e]);
	}
	// No glyph view yet: give ChatKit a hidden heart glyph
	// so its layout places it in the platter's main circle, then put the emoji label on top of it.
	if (emoji && !view.glyphView) {
		UIView *glyph = ETStockGlyphView(ETTapbackHeart);
		if (glyph) {
			view.glyphView = glyph;
			if (glyph.superview != view) [view addSubview:glyph];
		}
	}
	ETApplyBehindCircles(view, reactions); // nil (lookup failed) only removes them
	UILabel *label = ETEmojiLabel(view, emoji != nil);
	label.text = emoji;
	label.hidden = emoji == nil;
	view.glyphView.hidden = emoji != nil;
	ETLayoutEmojiLabel(view); // place it now from the remembered frame, without waiting for the next layout pass
	[view setNeedsLayout];
}

// The circles lie outside the platter's own bounds, so touches on them never reached the platter's tap recognizer: only
// the newest circle opened the tapback menu. Treat every circle as part of the platter, in the platter itself and in the
// cell, whose hitTest:withEvent: only lets touches through near the platter.
static BOOL ETPointInCircles(UIView *balloon, CGPoint point) {
	for (UIView *circle in objc_getAssociatedObject(balloon, ETBehindCirclesKey)) {
		if (circle.alpha > 0 && CGRectContainsPoint(circle.frame, point)) return YES;
	}
	return NO;
}

%hook CKAcknowledgmentBalloonView

- (void)setStackCount:(unsigned long long)count {
	%orig(ETWantsCircles(self) && count > 1 ? 1 : count);
}

- (void)configureForAggregateAcknowledgmentChatItem:(id)chatItem {
	NSArray<ETReaction *> *reactions = ETSafeReactions(chatItem);
	ETPrepareStackClamp(self, reactions);
	%orig;
	ETApplyEmoji(self, chatItem, reactions);
}

// Inherited from CKBalloonView here; the hook still runs when subclasses call super.
- (void)layoutSubviews {
	ETClampStackCount(self);
	%orig;
	ETUpdateColorOverlay(self);
	ETLayoutEmojiLabel(self);
}

- (void)prepareForReuse {
	%orig;
	ETRemoveBehindCircles(self);
	objc_setAssociatedObject(self, ETWantsCirclesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	ETSetGradientHidden(self, NO);
	UILabel *label = ETEmojiLabel(self, NO);
	label.hidden = YES;
	label.text = nil;
	label.frame = CGRectZero; // no stale position from the previous message
	self.glyphView.hidden = NO;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
	return %orig || ETPointInCircles(self, point);
}

%end

// The transcript platter (bubble with tail circles) is this subclass; it overrides both methods,
// so apply the emoji again after its own configure/layout.
%hook CKAggregateAcknowledgmentBalloonView
- (void)configureForAggregateAcknowledgmentChatItem:(id)chatItem {
	NSArray<ETReaction *> *reactions = ETSafeReactions(chatItem);
	ETPrepareStackClamp((UIView *)self, reactions);
	%orig;
	ETApplyEmoji((CKAcknowledgmentBalloonView *)self, chatItem, reactions);
}

- (void)layoutSubviews {
	ETClampStackCount((UIView *)self);
	%orig;
	ETUpdateColorOverlay((UIView *)self);
	ETLayoutEmojiLabel((CKAcknowledgmentBalloonView *)self);
}
%end

%hook CKAssociatedMessageTranscriptCell
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
	UIView *hit = %orig;
	UIView *balloon = nil;
	@try {
		balloon = [self valueForKey:@"balloonView"];
	} @catch (NSException *e) {}
	Class balloonClass = objc_getClass("CKAcknowledgmentBalloonView");
	if (!balloon || !balloonClass || ![balloon isKindOfClass:balloonClass]) return hit;
	if (hit == balloon || [hit isDescendantOfView:balloon]) return hit;
	if (ETPointInCircles(balloon, [self convertPoint:point toView:balloon])) return balloon;
	return hit;
}
%end

// Exploration only (Debug log): how the "who reacted" panel groups tapbacks, before splitting its tallies per emoji.
static NSString *ETDescribeParty(id party) {
	if (!party) return @"nil";
	NSString *ident = [party respondsToSelector:@selector(ID)] ? [party valueForKey:@"ID"] : nil;
	return [NSString stringWithFormat:@"%@@%p(id.len=%lu)", NSStringFromClass([party class]), party, (unsigned long)ident.length];
}

static void ETDumpTallies(CKGroupAcknowledgmentVotingViewController *controller) {
	NSMutableString *out = [NSMutableString stringWithFormat:@"tallies count=%lu", (unsigned long)controller.tallies.count];
	NSArray *acks = ETAcknowledgments(controller.chatItem);
	for (IMAssociatedMessageChatItem *ack in acks) {
		ETParsedTapback *parsed = ETTapbackOfAcknowledgment(ack);
		[out appendFormat:@"\n  ack type=%lld fromMe=%d sender=%@ emoji=%@ removal=%d", ack.associatedMessageType, ack.isFromMe,
			ETDescribeParty(ack.sender), parsed.emoji ?: @"-", parsed.isRemoval];
	}
	for (id tally in controller.tallies) {
		NSArray *senders = [tally valueForKey:@"senders"], *contacts = [tally valueForKey:@"contacts"];
		[out appendFormat:@"\n  tally %@ type=%@ senders=%lu contacts=%lu", NSStringFromClass([tally class]), [tally valueForKey:@"type"], (unsigned long)senders.count, (unsigned long)contacts.count];
		for (NSUInteger i = 0; i < senders.count; i++) {
			NSMutableArray *matches = [NSMutableArray array];
			for (NSUInteger j = 0; j < acks.count; j++) {
				IMAssociatedMessageChatItem *ack = acks[j];
				if ([senders[i] isEqual:ack.sender]) [matches addObject:@(j)];
			}
			[out appendFormat:@"\n    sender[%lu]=%@ contact=%@ matchesAck=%@", (unsigned long)i, ETDescribeParty(senders[i]),
				i < contacts.count ? ETDescribeParty(contacts[i]) : @"-", matches.count ? [matches componentsJoinedByString:@","] : @"none"];
		}
	}
	ETLog(@"UI", out);
}

// "Who reacted" panel: ChatKit groups tapbacks by type, so every emoji (stored as a heart) lands in one "heart × N"
// section. Split the heart tally per emoji, like iOS 18, and draw the emoji in place of the heart.
static const void *ETTallyEmojiKey = &ETTallyEmojiKey;
static NSArray *ETVotingTallies; // tallies of the panel on screen, after the split
static BOOL ETPanelHasEmoji;

// iOS 18 shows only the emoji for a single reaction, no "1": hide the count (only in panels with emoji).
static BOOL ETHideCount(id tally) {
	return ETPanelHasEmoji && [[tally valueForKey:@"senders"] count] == 1;
}

static id ETTallyForEntity(id entity) {
	if (!entity) return nil;
	for (id tally in ETVotingTallies) {
		for (id contact in [tally valueForKey:@"contacts"]) {
			if (contact == entity || [contact isEqual:entity]) return tally;
		}
	}
	return nil;
}

static NSString *ETEmojiForSender(NSArray<IMAssociatedMessageChatItem *> *acks, id sender) {
	IMAssociatedMessageChatItem *latest = nil;
	for (IMAssociatedMessageChatItem *ack in acks) {
		if (![sender isEqual:ack.sender]) continue;
		if (!latest || [ack.time compare:latest.time] == NSOrderedDescending) latest = ack;
	}
	return latest ? ETEmojiOfAcknowledgment(latest) : nil;
}

// The panel state belongs to one panel: dropped when it is set up again or closes, so a later panel never sees it.
static void ETClearVotingPanel(void) {
	ETVotingTallies = nil;
	ETPanelHasEmoji = NO;
}

static void ETSplitTallies(CKGroupAcknowledgmentVotingViewController *controller) {
	ETClearVotingPanel();
	if (!ETTweakEnabled()) return;
	NSArray<IMAssociatedMessageChatItem *> *acks = ETAcknowledgments(controller.chatItem);
	if (!acks.count) return;
	Class tallyClass = objc_getClass("_CKAcknowledgmentTally"); // private class: no link-time symbol
	if (!tallyClass) return;
	NSMutableArray *result = [NSMutableArray array];
	for (_CKAcknowledgmentTally *tally in controller.tallies) {
		NSArray *senders = tally.senders, *contacts = tally.contacts;
		if (tally.type != ETTapbackHeart || senders.count != contacts.count) {
			[result addObject:tally];
			continue;
		}
		// Group by emoji in order of first appearance; @"" = a classic heart.
		NSMutableArray<NSString *> *keys = [NSMutableArray array];
		NSMutableDictionary<NSString *, NSMutableArray *> *groupSenders = [NSMutableDictionary dictionary], *groupContacts = [NSMutableDictionary dictionary];
		for (NSUInteger i = 0; i < senders.count; i++) {
			NSString *key = ETEmojiForSender(acks, senders[i]) ?: @"";
			if (!groupSenders[key]) {
				[keys addObject:key];
				groupSenders[key] = [NSMutableArray array];
				groupContacts[key] = [NSMutableArray array];
			}
			[groupSenders[key] addObject:senders[i]];
			[groupContacts[key] addObject:contacts[i]];
		}
		for (NSString *key in keys) {
			_CKAcknowledgmentTally *part = tally;
			if (keys.count > 1) {
				part = [(_CKAcknowledgmentTally *)[tallyClass alloc] initWithType:tally.type senders:groupSenders[key]];
				part.contacts = groupContacts[key];
			}
			if (key.length) objc_setAssociatedObject(part, ETTallyEmojiKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
			[result addObject:part];
		}
	}
	controller.tallies = result;
	ETVotingTallies = controller.tallies; // the property copies: keep the controller's array so viewDidDisappear can match it
	for (id tally in result) ETPanelHasEmoji |= objc_getAssociatedObject(tally, ETTallyEmojiKey) != nil;
}

static UIImage *ETEmojiImage(NSString *emoji, CGSize base) {
	CGFloat side = MAX(MAX(base.width, base.height), 20);
	UIFont *font = [UIFont systemFontOfSize:side * 0.85];
	NSDictionary *attributes = @{NSFontAttributeName: font};
	CGSize textSize = [emoji sizeWithAttributes:attributes];
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
	UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
		[emoji drawAtPoint:CGPointMake((side - textSize.width) / 2, (side - textSize.height) / 2) withAttributes:attributes];
	}];
	return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static void ETApplyTallyEmoji(UIImageView *imageView, id tally) {
	NSString *emoji = objc_getAssociatedObject(tally, ETTallyEmojiKey);
	if (!emoji || !imageView) return;
	imageView.image = ETEmojiImage(emoji, imageView.image.size);
	[imageView.superview setNeedsLayout];
}

%hook CKGroupAcknowledgmentVotingViewController
- (void)_setupTallies {
	%orig;
	@try {
		if (ETDebugEnabled()) ETDumpTallies(self);
		ETSplitTallies(self);
	} @catch (NSException *e) {
		ETLog(@"UI", [NSString stringWithFormat:@"tally split failed: %@", e]);
	}
}

- (void)viewDidDisappear:(BOOL)animated {
	%orig;
	if (ETVotingTallies && ETVotingTallies == self.tallies) ETClearVotingPanel();
}
%end

%hook _CKAcknowledgmentVoteCountView
- (void)configureWithAcknowledgmentTally:(id)tally {
	%orig;
	ETApplyTallyEmoji(self.ackIconImageView, tally);
	((UIView *)[self valueForKey:@"voteCountLabel"]).hidden = ETHideCount(tally);
}

- (void)layoutSubviews {
	%orig;
	if (((UIView *)[self valueForKey:@"voteCountLabel"]).hidden) {
		UIImageView *icon = self.ackIconImageView;
		icon.center = CGPointMake(CGRectGetMidX(self.bounds), icon.center.y);
	}
}
%end

%hook CKAcknowledgmentIconCollectionReusableView
- (void)configureWithAcknowledgmentTally:(id)tally {
	%orig;
	ETApplyTallyEmoji(self.glyphImageView, tally);
}
%end

%hook CKAcknowledgmentVoteCountCollectionReusableView
- (void)configureWithAcknowledgmentTally:(id)tally {
	%orig;
	self.countLabel.hidden = ETHideCount(tally);
}
%end

// The entry animation draws its own heart (by type) and its own "1" before the real views appear: swap in the emoji and
// hide the count up front, and again after the original ran (it may create or fade in the label itself).
static void ETFixSectionAnimator(_CKAcknowledgementSectionAnimator *animator) {
	if (!ETPanelHasEmoji) return;
	id tally = ETTallyForEntity(animator.entityToShow);
	if (tally) ETApplyTallyEmoji(animator.ackIconView, tally);
	if (animator.ackVoteCount == 1) animator.voteCountLabel.hidden = YES;
}

%hook _CKAcknowledgementSectionAnimator
- (void)setVoteCountLabel:(UILabel *)label {
	%orig;
	ETFixSectionAnimator(self);
}

- (void)_updateAckIconViewDelayTime:(double)delay {
	ETFixSectionAnimator(self);
	%orig;
	ETFixSectionAnimator(self);
}

- (void)_updateVoteCountViewDelayTime:(double)delay {
	ETFixSectionAnimator(self);
	%orig;
	ETFixSectionAnimator(self);
}

- (void)animateInAckIconView:(double)delay {
	ETFixSectionAnimator(self);
	%orig;
	ETFixSectionAnimator(self);
}
%end

// With the count hidden, put the icon under the avatar's center instead of beside the count.
%hook CKGroupAcknowledgmentVotingLayout
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)indexPath {
	UICollectionViewLayoutAttributes *attrs = %orig;
	if (!attrs || !ETPanelHasEmoji || indexPath.section >= (NSInteger)ETVotingTallies.count) return attrs;
	Class iconClass = objc_getClass("CKAcknowledgmentIconCollectionReusableView");
	if (![kind isEqualToString:[iconClass supplementaryViewKind]] || !ETHideCount(ETVotingTallies[indexPath.section])) return attrs;
	UICollectionViewLayoutAttributes *item = [self layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:indexPath.section]];
	if (!item || CGRectGetMidY(attrs.frame) <= CGRectGetMaxY(item.frame) - 1) return attrs; // only when the icon sits below the avatar
	UICollectionViewLayoutAttributes *centered = [attrs copy];
	centered.center = CGPointMake(CGRectGetMidX(item.frame), centered.center.y);
	return centered;
}
%end

#pragma mark - Conversation list preview

// The list says "Loved “…”" for an emoji tapback (stored as a heart). The message body already holds the readable form
// ("Reacted 🔥 to “…”"), so show that instead. Keeps the attributes of the original string.
static id ETConversationListSummary(id original, id message) {
	if (!original || !ETTweakEnabled()) return original;
	id text = ETValue(message, @"text");
	NSString *body = [text isKindOfClass:[NSAttributedString class]] ? [text string] : ([text isKindOfClass:[NSString class]] ? text : nil);
	ETParsedTapback *parsed = [ETTapbackParser parse:body];
	if (!parsed.emoji.length) return original;
	if ([original isKindOfClass:[NSAttributedString class]]) {
		NSAttributedString *attributed = original;
		return [[NSAttributedString alloc] initWithString:body attributes:(attributed.length ? [attributed attributesAtIndex:0 effectiveRange:NULL] : nil)];
	}
	return body;
}

// iOS 16 / 17
%group ListSummaryMessage
%hook IMMessage
- (id)tapbackSummaryForConversationList {
	return ETConversationListSummary(%orig, self);
}
%end
%end

// iOS 15
%group ListSummaryChat
%hook IMChat
- (id)messageAcknowledgmentSummaryForConversationListWithMessage:(id)message {
	return ETConversationListSummary(%orig, message);
}
%end
%end

%ctor {
	ETLog(@"UI", [NSString stringWithFormat:@"loaded in %@, CKAcknowledgmentBalloonView=%p CKAggregateAcknowledgmentBalloonView=%p",
		[[NSProcessInfo processInfo] processName], objc_getClass("CKAcknowledgmentBalloonView"), objc_getClass("CKAggregateAcknowledgmentBalloonView")]);
	%init;
	Class message = objc_getClass("IMMessage"), chat = objc_getClass("IMChat");
	if (message && [message instancesRespondToSelector:NSSelectorFromString(@"tapbackSummaryForConversationList")]) {
		%init(ListSummaryMessage);
	} else if (chat && [chat instancesRespondToSelector:NSSelectorFromString(@"messageAcknowledgmentSummaryForConversationListWithMessage:")]) {
		%init(ListSummaryChat);
	}
	if ([[[NSProcessInfo processInfo] processName] isEqualToString:@"MobileSMS"]) [ETTapbackParser prepare];
}
