// ColorPickerUI: the six classic tapbacks in the iOS 18 look: colored in the picker bar (white with soft shading when selected),
// and on a message's platter the heart colored, the others white on the blue platter.
// The colored image is a subview of ChatKit's glyph view, so it follows the glyph's show / select animations.

#import <UIKit/UIKit.h>
#import "ETSettings.h"
#import "ETLog.h"
#import "ETColorTapback.h"

@interface CKAcknowledgmentGlyphView : UIView
@property (nonatomic, readonly) long long acknowledgmentType;
@end

@interface CKMessageAcknowledgmentPickerBarItemView : UIView
@property (readonly, nonatomic) long long messageAcknowledgmentType;
@property (readonly, nonatomic) BOOL displaySelected;
@property (readonly, nonatomic) UIView *acknowledgmentGlyphView;
@end

@interface CKAcknowledgmentBalloonView : UIView
@property (retain, nonatomic) CKAcknowledgmentGlyphView *glyphView;
@end

// ChatKit's glyph animations (the thumbs especially) un-hide the glyph's own image view: keep it hidden while colored.
%hook CKAcknowledgmentGlyphImageView
- (void)setHidden:(BOOL)hidden {
	%orig(hidden ? YES : ETColorTapbackKeepsHidden(self));
}
%end

// The glyphs' own animations add layers / un-hide parts: hide them again right away and once more on the next run loop.
static void ETReapplyAfterAnimation(UIView *glyph) {
	ETReapplyColorTapback(glyph);
	dispatch_async(dispatch_get_main_queue(), ^{ ETReapplyColorTapback(glyph); });
}

%hook CKHeartAcknowledgmentGlyphView
- (void)animateWithBeginTime:(double)beginTime completionDelay:(double)delay completion:(id)completion {
	%orig;
	ETReapplyAfterAnimation((UIView *)self);
}
%end

%hook CKThumbsUpAcknowledgmentGlyphView
- (void)animateWithBeginTime:(double)beginTime completionDelay:(double)delay completion:(id)completion {
	%orig;
	ETReapplyAfterAnimation((UIView *)self);
}
%end

%hook CKThumbsDownAcknowledgmentGlyphView
- (void)animateWithBeginTime:(double)beginTime completionDelay:(double)delay completion:(id)completion {
	%orig;
	ETReapplyAfterAnimation((UIView *)self);
}
%end

%hook CKEnglishHaAcknowledgmentGlyphView
- (void)animateWithBeginTime:(double)beginTime completionDelay:(double)delay completion:(id)completion {
	%orig;
	ETReapplyAfterAnimation((UIView *)self);
}
%end

%hook CKHaAcknowledgmentGlyphView
- (void)animateWithBeginTime:(double)beginTime completionDelay:(double)delay completion:(id)completion {
	%orig;
	ETReapplyAfterAnimation((UIView *)self);
}
%end

%hook CKExclamationAcknowledgmentGlyphView
- (void)animateWithBeginTime:(double)beginTime completionDelay:(double)delay completion:(id)completion {
	%orig;
	ETReapplyAfterAnimation((UIView *)self);
}
%end

%hook CKQuestionAcknowledgmentGlyphView
- (void)animateWithBeginTime:(double)beginTime completionDelay:(double)delay completion:(id)completion {
	%orig;
	ETReapplyAfterAnimation((UIView *)self);
}
%end

// The circle behind the selected item: iOS 18's lighter blue (#5AA9F8) instead of the system blue.
static BOOL ETIsSystemBlue(UIColor *color) {
	CGFloat r, g, b, a;
	return color && [color getRed:&r green:&g blue:&b alpha:&a] && a > 0.5 && b > 0.85 && r < 0.3 && g > 0.35 && g < 0.65;
}

static void ETRecolorCircle(UIView *view, UIView *skip, int depth) {
	static UIColor *light;
	if (!light) light = [UIColor colorWithRed:0.353 green:0.663 blue:0.973 alpha:1];
	if (view == skip) return;
	if (ETIsSystemBlue(view.backgroundColor)) view.backgroundColor = light;
	if (view.layer.backgroundColor && ETIsSystemBlue([UIColor colorWithCGColor:view.layer.backgroundColor])) view.layer.backgroundColor = light.CGColor;
	if (depth <= 0) return;
	for (UIView *sub in view.subviews) ETRecolorCircle(sub, skip, depth - 1);
}

%hook CKMessageAcknowledgmentPickerBarItemView

- (void)layoutSubviews {
	%orig;
	ETApplyColorTapback(self.acknowledgmentGlyphView, self.messageAcknowledgmentType, ETColoredTapbacksEnabled(), self.displaySelected ? 2 : 0);
	if (ETColoredTapbacksEnabled() && self.displaySelected) {
		ETLog(@"Color", [NSString stringWithFormat:@"selected item bg=%@ layerbg=%@ subviews=%@", self.backgroundColor, self.layer.backgroundColor, self.subviews]);
		ETRecolorCircle(self, self.acknowledgmentGlyphView, 2);
	}
}

%end

// The platter on a message. An emoji tapback hides this glyph (TapbackUI.x draws a label instead): leave it alone then.
static void ETColorPlatter(CKAcknowledgmentBalloonView *view) {
	CKAcknowledgmentGlyphView *glyph = view.glyphView;
	if (!glyph) return;
	ETApplyColorTapback(glyph, glyph.acknowledgmentType, ETColoredTapbacksEnabled() && !glyph.hidden, 1);
}

%hook CKAcknowledgmentBalloonView
- (void)layoutSubviews {
	%orig;
	ETColorPlatter(self);
}
%end

%hook CKAggregateAcknowledgmentBalloonView
- (void)layoutSubviews {
	%orig;
	ETColorPlatter((CKAcknowledgmentBalloonView *)self);
}
%end
