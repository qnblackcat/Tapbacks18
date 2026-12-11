#import <UIKit/UIKit.h>

// Colored iOS 18 look of the six classic tapbacks. The images are the last frames of iOS 18's tapback animations
// (ChatKit Assets.car), shipped as PNG in jbroot /Library/Application Support/Tapbacks18.

// Shows the colored image inside ChatKit's glyph view of a classic tapback (so it follows every animation the glyph gets)
// and hides the glyph's own drawing; on = NO restores it. mode 0 = colored (picker); 1 = a message's platter: the heart stays
// colored, the others turn white with soft shading on a blue platter (colored on a grey one); 2 = the selected picker item,
// white with soft shading.
void ETApplyColorTapback(UIView *glyph, long long type, BOOL on, NSInteger mode);

// YES while a view or layer is kept hidden by ETApplyColorTapback (for the setHidden: hooks).
BOOL ETColorTapbackKeepsHidden(id item);

// Hides again what ChatKit showed or added since the last ETApplyColorTapback (call after its glyph animations start).
void ETReapplyColorTapback(UIView *glyph);
