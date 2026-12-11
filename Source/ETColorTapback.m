#import "ETColorTapback.h"
#import "ETLog.h"
#import <objc/runtime.h>
#include <roothide.h>

static const void *ETShadedKey = &ETShadedKey;
static const void *ETColorImageViewKey = &ETColorImageViewKey, *ETColorHiddenKey = &ETColorHiddenKey, *ETColorForcedKey = &ETColorForcedKey, *ETColorParamsKey = &ETColorParamsKey, *ETColorSavedKey = &ETColorSavedKey;

// iOS 18 shows a localized HAHA; pick the sheet by the first preferred language.
static NSString *ETHahaName(void) {
	NSString *lang = [NSLocale preferredLanguages].firstObject.lowercaseString ?: @"en";
	NSString *code = [[lang componentsSeparatedByString:@"-"] firstObject];
	NSDictionary *map = @{
		@"ar": @"ARA", @"zh": @"CHN", @"ru": @"CYR", @"uk": @"CYR", @"bg": @"CYR", @"be": @"CYR", @"sr": @"CYR", @"mk": @"CYR", @"kk": @"CYR",
		@"es": @"ESP", @"he": @"HEB", @"hi": @"HIN", @"it": @"ITA", @"ja": @"JPN", @"ko": @"KOR", @"th": @"THA",
	};
	return [@"haha-" stringByAppendingString:map[code] ?: @"ENG"];
}

UIImage *ETColorTapbackImage(long long type) {
	static NSMutableDictionary<NSString *, UIImage *> *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
	// The picker's items report 3000-3005 (iOS 17), the add types are 2000-2005: use the last three digits for both.
	if (type >= 2000 && type < 4000) type = 2000 + type % 1000;
	NSString *name = nil;
	switch (type) {
		case 2000: name = @"heart"; break;
		case 2001: name = @"thumbsup"; break;
		case 2002: name = @"thumbsdown"; break;
		case 2003: name = ETHahaName(); break;
		case 2004: name = @"exclamation"; break;
		case 2005: name = @"question"; break;
		default: return nil;
	}
	@synchronized (cache) {
		UIImage *image = cache[name];
		if (image) return image;
		NSString *path = jbroot([NSString stringWithFormat:@"/Library/Application Support/Tapbacks18/%@@2x.png", name]);
		NSData *data = [NSData dataWithContentsOfFile:path];
		image = data ? [UIImage imageWithData:data scale:2] : nil;
		ETLog(@"Color", [NSString stringWithFormat:@"load %@ -> %@", path, image ? @"ok" : @"FAILED"]);
		if (image) cache[name] = image;
		return image;
	}
}

// iOS 18 draws the non-heart tapbacks of your own messages white with soft shading on the blue platter: the colored art with
// its brightness kept as opacity, in white.
static UIImage *ETWhiteShadedImage(UIImage *image) {
	UIImage *cached = objc_getAssociatedObject(image, ETShadedKey);
	if (cached) return cached;
	CGImageRef cg = image.CGImage;
	if (!cg) return image;
	size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
	CGColorSpaceRelease(space);
	if (!ctx) return image;
	CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
	uint8_t *px = CGBitmapContextGetData(ctx);
	double maxL = 0.01;
	for (size_t i = 0; i < w * h; i++) {
		double a = px[i * 4 + 3] / 255.0;
		if (a < 0.9) continue;
		double l = (0.299 * px[i * 4] + 0.587 * px[i * 4 + 1] + 0.114 * px[i * 4 + 2]) / (255.0 * a);
		if (l > maxL) maxL = l;
	}
	for (size_t i = 0; i < w * h; i++) {
		double a = px[i * 4 + 3] / 255.0;
		if (a <= 0) continue;
		double l = MIN(1.0, (0.299 * px[i * 4] + 0.587 * px[i * 4 + 1] + 0.114 * px[i * 4 + 2]) / (255.0 * a) / maxL);
		double k = a * (0.4 + 0.6 * l * l * l);
		uint8_t v = (uint8_t)(MIN(1.0, k) * 255.0 + 0.5);
		px[i * 4] = px[i * 4 + 1] = px[i * 4 + 2] = v; // premultiplied white
		px[i * 4 + 3] = v;
	}
	CGImageRef out = CGBitmapContextCreateImage(ctx);
	CGContextRelease(ctx);
	UIImage *shaded = out ? [UIImage imageWithCGImage:out scale:image.scale orientation:UIImageOrientationUp] : image;
	if (out) CGImageRelease(out);
	objc_setAssociatedObject(image, ETShadedKey, shaded, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	return shaded;
}

// ChatKit's own glyph animations (heart beat, thumb tilt, ...) run on the parts we hide: replay them on the colored image.
// Animations of the image itself (contents) are skipped, they would bring the old picture back.
static void ETMirrorAnimations(UIImageView *colored, NSArray *hidden) {
	for (id item in hidden) {
		CALayer *layer = [item isKindOfClass:[CALayer class]] ? item : [item layer];
		// Start from the same state as the original part (e.g. transparent / small until its animation's turn comes).
		colored.layer.opacity = layer.opacity;
		colored.layer.transform = layer.transform;
		for (NSString *key in layer.animationKeys) {
			if ([colored.layer animationForKey:key]) continue;
			CAAnimation *animation = [layer animationForKey:key];
			if (!animation) continue;
			if ([animation isKindOfClass:[CAPropertyAnimation class]]) {
				NSString *path = [(CAPropertyAnimation *)animation keyPath];
				if ([path isEqualToString:@"contents"] || [path isEqualToString:@"hidden"]) continue;
			}
			CAAnimation *copy = [animation copy];
			if ([copy.fillMode isEqualToString:kCAFillModeRemoved]) copy.fillMode = kCAFillModeBackwards; // hold the start value while it waits its turn
			[colored.layer addAnimation:copy forKey:key];
		}
	}
}

void ETApplyColorTapback(UIView *glyph, long long type, BOOL on, NSInteger mode) {
	if (!glyph) return;
	UIImageView *colored = objc_getAssociatedObject(glyph, ETColorImageViewKey);
	NSMutableArray *hidden = objc_getAssociatedObject(glyph, ETColorHiddenKey);
	UIImage *image = on ? ETColorTapbackImage(type) : nil;
	if (!image) {
		if (!colored) return;
		colored.hidden = YES;
		UIColor *saved = objc_getAssociatedObject(glyph, ETColorSavedKey);
		if (saved && [glyph respondsToSelector:NSSelectorFromString(@"setGlyphColor:")]) [glyph setValue:saved forKey:@"glyphColor"];
		objc_setAssociatedObject(glyph, ETColorSavedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		objc_setAssociatedObject(glyph, ETColorParamsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		for (id item in hidden) {
			objc_setAssociatedObject(item, ETColorForcedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			[item setHidden:NO];
		}
		[hidden removeAllObjects];
		return;
	}
	if (!colored) {
		colored = [[UIImageView alloc] init];
		colored.contentMode = UIViewContentModeScaleAspectFit;
		colored.userInteractionEnabled = NO;
		hidden = [NSMutableArray array];
		objc_setAssociatedObject(glyph, ETColorImageViewKey, colored, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		objc_setAssociatedObject(glyph, ETColorHiddenKey, hidden, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[glyph addSubview:colored];
		ETLog(@"Color", [NSString stringWithFormat:@"glyph %@ subviews=%@ sublayers=%@", NSStringFromClass([glyph class]), glyph.subviews, glyph.layer.sublayers]);
	}
	objc_setAssociatedObject(glyph, ETColorParamsKey, @[@(type), @(mode)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	// Whatever ChatKit still draws (layers added by its animations) is tinted by glyphColor: make that transparent,
	// remembering the real color (also the tint of the platter's silhouette).
	BOOL hasColor = [glyph respondsToSelector:NSSelectorFromString(@"glyphColor")] && [glyph respondsToSelector:NSSelectorFromString(@"setGlyphColor:")];
	if (hasColor) {
		UIColor *current = [glyph valueForKey:@"glyphColor"];
		if ([current isKindOfClass:[UIColor class]] && ![current isEqual:[UIColor clearColor]]) objc_setAssociatedObject(glyph, ETColorSavedKey, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[glyph setValue:[UIColor clearColor] forKey:@"glyphColor"];
	}
	BOOL isHeart = (2000 + type % 1000) == 2000;
	if (mode == 2) {
		// The selected item of the picker: white on the blue circle, except the heart which stays pink
		colored.image = isHeart ? image : ETWhiteShadedImage(image);
	} else if (mode == 1) {
		// The heart stays pink; the others are white on the blue platter (a white glyph color) and colored on the grey one.
		UIColor *tint = objc_getAssociatedObject(glyph, ETColorSavedKey);
		CGFloat r = 1, g = 1, b = 1, a = 1;
		BOOL onBlue = !tint || ([tint getRed:&r green:&g blue:&b alpha:&a] && r > 0.9 && g > 0.9 && b > 0.9);
		colored.image = (isHeart || !onBlue) ? image : ETWhiteShadedImage(image);
	} else {
		colored.image = image;
	}
	colored.hidden = NO;
	colored.frame = glyph.bounds;
	[glyph bringSubviewToFront:colored];
	colored.layer.zPosition = 1000; // above any layer ChatKit adds to the glyph later (its animations)
	// Hide whatever else the glyph draws; the glyph itself stays visible so its own animations still run on the image.
	for (UIView *sub in glyph.subviews) {
		if (sub != colored && !sub.hidden) { objc_setAssociatedObject(sub, ETColorForcedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); sub.hidden = YES; [hidden addObject:sub]; }
	}
	for (CALayer *layer in glyph.layer.sublayers) {
		if (layer != colored.layer && !layer.hidden) { objc_setAssociatedObject(layer, ETColorForcedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); layer.hidden = YES; [hidden addObject:layer]; }
	}
	ETMirrorAnimations(colored, hidden);
}

// YES while ApplyColorTapback keeps this view / layer hidden: ChatKit's own animations call setHidden:NO on it again.
BOOL ETColorTapbackKeepsHidden(id item) {
	return [objc_getAssociatedObject(item, ETColorForcedKey) boolValue];
}

void ETReapplyColorTapback(UIView *glyph) {
	NSArray *params = objc_getAssociatedObject(glyph, ETColorParamsKey);
	if (params.count != 2) return;
	ETApplyColorTapback(glyph, [params[0] longLongValue], YES, [params[1] integerValue]);
}
