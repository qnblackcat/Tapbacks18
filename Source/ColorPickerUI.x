// ColorPickerUI: the six classic tapbacks in the iOS 18 look: colored in the picker bar, a tinted silhouette on the message's platter.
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

// The glyphs' own animations add layers / un-hide parts: hide them again right away and once more a moment later.
static void ETReapplyAfterAnimation(UIView *glyph) {
	ETReapplyColorTapback(glyph);
	dispatch_async(dispatch_get_main_queue(), ^{ ETReapplyColorTapback(glyph); });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ ETReapplyColorTapback(glyph); });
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

%hook CKMessageAcknowledgmentPickerBarItemView

- (void)layoutSubviews {
	%orig;
	ETApplyColorTapback(self.acknowledgmentGlyphView, self.messageAcknowledgmentType, ETColoredTapbacksEnabled(), self.displaySelected ? 2 : 0);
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
