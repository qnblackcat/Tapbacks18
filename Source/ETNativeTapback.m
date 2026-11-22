#import "ETNativeTapback.h"
#import "ETTapbackParser.h"
#import "ETLog.h"
#import "ETUtil.h"
#import "ETSettings.h"
#import "ETGzip.h"

// Our emoji tapback in an outgoing message dictionary: has "amt" and a plain-text "t" in a known format.
static ETParsedTapback *ETOutgoingEmojiTapback(NSDictionary *dictionary) {
	if (![dictionary isKindOfClass:[NSDictionary class]] || !dictionary[@"amt"]) return nil;
	NSString *text = dictionary[@"t"];
	return [text isKindOfClass:[NSString class]] ? [ETTapbackParser parse:text] : nil;
}

// iOS 18 wire format for emoji tapbacks: amt 2006 (add) / 3006 (remove) plus the emoji under "ame".
static const long long ETEmojiTapbackAdd = 2006, ETEmojiTapbackRemove = 3006;

void ETMakeNativeTapbackInPlace(id dictionary, NSString *where) {
	@try {
		if (![dictionary isKindOfClass:[NSDictionary class]] || !ETTweakEnabled()) return;
		ETLog(@"Send", [NSString stringWithFormat:@"%@: amt=%@ keys=%@", where, dictionary[@"amt"], [[dictionary allKeys] componentsJoinedByString:@","]]);
		// Already rewritten by an earlier builder (each outgoing message goes through several), or not editable: no parse.
		if (dictionary[@"ame"] || ![dictionary isKindOfClass:[NSMutableDictionary class]]) return;
		ETParsedTapback *tapback = ETOutgoingEmojiTapback(dictionary);
		if (!tapback) return;
		NSNumber *amt = dictionary[@"amt"];
		dictionary[@"amt"] = @(tapback.isRemoval ? ETEmojiTapbackRemove : ETEmojiTapbackAdd);
		dictionary[@"ame"] = tapback.emoji;
		ETLog(@"Send", [NSString stringWithFormat:@"%@: outgoing %@ %@ tapback (amt %@) sent as native amt=%@ ame", where, tapback.isRemoval ? @"remove" : @"add", tapback.emoji, amt, dictionary[@"amt"]]);
	} @catch (NSException *e) {
		ETLog(@"Send", [NSString stringWithFormat:@"%@: in-place rewrite failed: %@", where, e]);
	}
}

// Native iOS 18 tapbacks, sent to us only when Tapbacks18IDS advertises "supports-stick-moji-backs".
static const long long ETStickerTapbackAdd = 2007, ETStickerTapbackRemove = 3007;

// Message summary info ("msi") arrives as a binary plist.
static NSDictionary *ETIncomingSummaryInfo(id msi) {
	if ([msi isKindOfClass:[NSDictionary class]]) return msi;
	if (![msi isKindOfClass:[NSData class]]) return nil;
	id plist = [NSPropertyListSerialization propertyListWithData:msi options:0 format:NULL error:NULL];
	return [plist isKindOfClass:[NSDictionary class]] ? plist : nil;
}

// iOS 17 has no sticker (or emoji-less) tapbacks: keep the text iOS 18 put in "t" as a normal message.
static NSMutableDictionary *ETStickerTapbackAsPlainText(NSDictionary *dictionary, long long amt) {
	NSMutableDictionary *converted = [dictionary mutableCopy];
	[converted removeObjectsForKeys:@[ @"ame", @"amk", @"amt", @"amrlc", @"amrln", @"msi" ]];
	if (![converted[@"t"] length]) converted[@"t"] = amt == ETStickerTapbackRemove ? @"Removed a sticker" : @"Reacted with a sticker";
	ETLog(@"Native", [NSString stringWithFormat:@"incoming amt %lld without emoji support → plain text", amt]);
	return converted;
}

// Emoji tapback → classic heart on the same target (amk kept), emoji in the body text like our own tapbacks.
static NSMutableDictionary *ETEmojiTapbackAsHeart(NSDictionary *dictionary, NSString *emoji, long long amt) {
	NSMutableDictionary *converted = [dictionary mutableCopy];
	[converted removeObjectForKey:@"ame"];
	NSString *text = [dictionary[@"t"] isKindOfClass:[NSString class]] ? dictionary[@"t"] : nil;
	BOOL removal = amt == ETEmojiTapbackRemove;
	ETParsedTapback *parsed = [ETTapbackParser parse:text];
	if (parsed && !(parsed.isRemoval == removal && [parsed.emoji isEqualToString:emoji])) parsed = nil;
	// Sender's iOS 18 writes the fallback in its own language: show it in this device's language instead.
	NSString *language = [ETTapbackParser preferredLanguage];
	if (!(parsed && [parsed.language isEqualToString:language])) {
		NSString *quote = parsed.quote ?: ETIncomingSummaryInfo(dictionary[@"msi"])[@"ams"];
		BOOL hasQuote = [quote isKindOfClass:[NSString class]] && quote.length;
		NSString *kind = parsed ? parsed.kind : (hasQuote ? @"text" : @"attachment");
		NSString *body = [ETTapbackParser fallbackTextForEmoji:emoji quote:hasQuote ? quote : nil kind:kind removal:removal language:language];
		if (body) converted[@"t"] = body;
	}
	converted[@"amt"] = @(removal ? ETTapbackHeartRemove : ETTapbackHeart);
	ETLog(@"Native", [NSString stringWithFormat:@"incoming %@ %@ (amt %lld) on %@ → %@ (sender text language %@, device %@, body %@)", removal ? @"remove" : @"add", emoji, amt, dictionary[@"amk"], converted[@"amt"],
		parsed.language ?: @"unknown", language, [converted[@"t"] isEqual:dictionary[@"t"]] ? @"kept" : @"rebuilt"]);
	return converted;
}

NSDictionary *ETConvertIncomingNativeTapback(id message) {
	@try {
		if (![message isKindOfClass:[NSDictionary class]] || !ETTweakEnabled()) return nil;
		NSDictionary *dictionary = message;
		id amtValue = dictionary[@"amt"];
		if (![amtValue respondsToSelector:@selector(longLongValue)]) return nil;
		long long amt = [amtValue longLongValue];
		BOOL emojiTapback = amt == ETEmojiTapbackAdd || amt == ETEmojiTapbackRemove;
		BOOL stickerTapback = amt == ETStickerTapbackAdd || amt == ETStickerTapbackRemove;
		if (!emojiTapback && !stickerTapback) return nil;

		NSString *emoji = [dictionary[@"ame"] isKindOfClass:[NSString class]] ? dictionary[@"ame"] : nil;
		if (stickerTapback || !emoji.length) return ETStickerTapbackAsPlainText(dictionary, amt);
		return ETEmojiTapbackAsHeart(dictionary, emoji, amt);
	} @catch (NSException *e) {
		ETLog(@"Native", [NSString stringWithFormat:@"incoming conversion failed, passing through: %@", e]);
		return nil;
	}
}

NSData *ETConvertIncomingNativeTapbackData(NSData *data) {
	@try {
		if (![data isKindOfClass:[NSData class]]) return nil;
		NSData *raw = ETGunzip(data);
		BOOL gzipped = raw != nil;
		if (!raw) raw = data;
		if (raw.length < 6 || memcmp(raw.bytes, "bplist", 6) != 0) return nil;
		id plist = [NSPropertyListSerialization propertyListWithData:raw options:0 format:NULL error:NULL];
		NSDictionary *converted = ETConvertIncomingNativeTapback(plist);
		if (!converted) return nil;
		NSData *encoded = [NSPropertyListSerialization dataWithPropertyList:converted format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
		if (gzipped) encoded = encoded ? ETGzip(encoded) : nil;
		if (!encoded) ETLog(@"Native", @"incoming payload re-encoding failed, passing through");
		return encoded;
	} @catch (NSException *e) {
		ETLog(@"Native", [NSString stringWithFormat:@"incoming payload conversion failed, passing through: %@", e]);
		return nil;
	}
}
