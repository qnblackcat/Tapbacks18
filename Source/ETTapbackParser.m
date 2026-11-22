#import "ETTapbackParser.h"
#import "ETLog.h"
#import "../Generated/ETFormats.h"

@interface ETParsedTapback ()
@property (nonatomic, readwrite) BOOL isRemoval;
@property (nonatomic, readwrite, copy) NSString *emoji;
@property (nonatomic, readwrite, copy) NSString *kind;
@property (nonatomic, readwrite, copy) NSString *quote;
@property (nonatomic, readwrite, copy) NSString *language;
@end

@implementation ETParsedTapback
- (NSString *)description {
	return [NSString stringWithFormat:@"<%@ %@ kind=%@ quote=%@ lang=%@>", self.isRemoval ? @"remove" : @"add", self.emoji, self.kind, ETRedact(self.quote), self.language];
}
@end

// One compiled format: regex plus which capture group holds the emoji / quote.
@interface ETFormatPattern : NSObject
@property (nonatomic, strong) NSRegularExpression *regex;
@property (nonatomic) NSUInteger emojiGroup, quoteGroup;
@property (nonatomic) BOOL isRemoval;
// Longest whitespace-free literal of the format: the text must contain it, a cheap check before the regex.
@property (nonatomic, copy) NSString *kind, *language, *anchor;
// Index of anchor in ETAnchorList, NSNotFound when the format has no literal.
@property (nonatomic) NSUInteger anchorIndex;
@end

@implementation ETFormatPattern
@end

@implementation ETTapbackParser

// Zero-width and bidi control characters that some localizations put around placeholders.
// U+200D (ZWJ) is kept: it joins emoji sequences such as 👨‍👩‍👧.
static NSCharacterSet *ETInvisibleCharacters(void) {
	static NSCharacterSet *set;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableCharacterSet *s = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0x200B, 2)]; // 200B-200C
		[s addCharactersInRange:NSMakeRange(0x200E, 2)]; // 200E-200F
		[s addCharactersInRange:NSMakeRange(0x202A, 5)]; // 202A-202E
		[s addCharactersInRange:NSMakeRange(0x2066, 4)]; // 2066-2069
		[s addCharactersInRange:NSMakeRange(0xFEFF, 1)];
		set = s;
	});
	return set;
}

+ (NSString *)normalize:(NSString *)text {
	NSString *visible = [[text componentsSeparatedByCharactersInSet:ETInvisibleCharacters()] componentsJoinedByString:@""];
	return [visible stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// Literal text between placeholders: escaped, with any run of whitespace made optional.
static NSString *ETLiteralPattern(NSString *literal) {
	static NSRegularExpression *spaces;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ spaces = [NSRegularExpression regularExpressionWithPattern:@"\\s+" options:0 error:NULL]; });
	NSString *escaped = [NSRegularExpression escapedPatternForString:[ETTapbackParser normalize:literal]];
	escaped = [spaces stringByReplacingMatchesInString:escaped options:0 range:NSMakeRange(0, escaped.length) withTemplate:@"\\\\s*"];
	return [@"\\s*" stringByAppendingString:[escaped stringByAppendingString:@"\\s*"]];
}

// "Reacted %@ to “%@”" -> ^\s*Reacted\s*(\S+?)\s*to\s*“(.+?)”\s*$ ; argument 1 is the emoji, 2 the quote.
static ETFormatPattern *ETCompile(NSString *format, NSString *kind, NSString *language, BOOL isRemoval) {
	static NSRegularExpression *placeholder;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		placeholder = [NSRegularExpression regularExpressionWithPattern:@"%(?:(\\d+)\\$)?@" options:0 error:NULL];
	});
	NSMutableString *pattern = [NSMutableString stringWithString:@"^"];
	ETFormatPattern *compiled = [ETFormatPattern new];
	__block NSUInteger cursor = 0, sequential = 0, group = 0;
	NSMutableArray<NSString *> *literals = [NSMutableArray array];
	[placeholder enumerateMatchesInString:format options:0 range:NSMakeRange(0, format.length) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
		NSString *literal = [format substringWithRange:NSMakeRange(cursor, m.range.location - cursor)];
		[literals addObject:literal];
		[pattern appendString:ETLiteralPattern(literal)];
		NSRange position = [m rangeAtIndex:1];
		NSUInteger argument = position.location != NSNotFound ? (NSUInteger)[[format substringWithRange:position] integerValue] : ++sequential;
		group++;
		if (argument == 1) {
			compiled.emojiGroup = group;
			[pattern appendString:@"(\\S+?)"];
		} else {
			compiled.quoteGroup = group;
			[pattern appendString:@"(.+?)"];
		}
		cursor = NSMaxRange(m.range);
	}];
	[literals addObject:[format substringFromIndex:cursor]];
	[pattern appendString:ETLiteralPattern([format substringFromIndex:cursor])];
	for (NSString *literal in literals) {
		for (NSString *word in [[ETTapbackParser normalize:literal] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
			if (word.length > compiled.anchor.length) compiled.anchor = word;
		}
	}
	[pattern appendString:@"$"];
	NSError *error;
	compiled.regex = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionDotMatchesLineSeparators error:&error];
	if (!compiled.regex || !compiled.emojiGroup) {
		ETLog(@"Parser", [NSString stringWithFormat:@"skip %@ %@ format %@: %@", language, kind, format, error]);
		return nil;
	}
	compiled.kind = kind;
	compiled.language = language;
	compiled.isRemoval = isRemoval;
	return compiled;
}

// { language : { "add"|"remove" : { kind : format } } }
static NSDictionary *ETLanguages(void) {
	static NSDictionary *languages;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSData *data = [NSData dataWithBytesNoCopy:(void *)ETFormatsPlist length:ETFormatsPlistLength freeWhenDone:NO];
		languages = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL][@"Languages"];
	});
	return languages;
}

// Distinct anchors of all patterns: many formats of a language share one ("Reacted"), so each is searched once per text.
static NSArray<NSString *> *ETAnchorList;

static NSArray<ETFormatPattern *> *ETPatterns(void) {
	static NSArray *patterns;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableArray *all = [NSMutableArray array];
		NSMutableArray<NSString *> *anchors = [NSMutableArray array];
		NSMutableDictionary<NSString *, NSNumber *> *anchorIndexes = [NSMutableDictionary dictionary];
		NSDictionary *languages = ETLanguages();
		for (NSString *language in [[languages allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			NSDictionary *entry = languages[language];
			for (NSString *action in @[ @"add", @"remove" ]) {
				[entry[action] enumerateKeysAndObjectsUsingBlock:^(NSString *kind, NSString *format, BOOL *stop) {
					ETFormatPattern *p = ETCompile(format, kind, language, [action isEqualToString:@"remove"]);
					if (!p) return;
					p.anchorIndex = NSNotFound;
					if (p.anchor.length) {
						NSNumber *index = anchorIndexes[p.anchor];
						if (!index) {
							index = @(anchors.count);
							anchorIndexes[p.anchor] = index;
							[anchors addObject:p.anchor];
						}
						p.anchorIndex = index.unsignedIntegerValue;
					}
					[all addObject:p];
				}];
			}
		}
		ETAnchorList = anchors;
		patterns = all;
		ETLog(@"Parser", [NSString stringWithFormat:@"compiled %lu formats (%lu anchors) for %lu languages", (unsigned long)all.count, (unsigned long)anchors.count, (unsigned long)languages.count]);
	});
	return patterns;
}

// A single grapheme cluster that is not a letter, digit or punctuation (keycaps like 1️⃣ / #️⃣ allowed).
static BOOL ETLooksLikeEmoji(NSString *s) {
	if (!s.length || [s rangeOfComposedCharacterSequenceAtIndex:0].length != s.length) return NO;
	if ([s rangeOfString:@"⃣"].location != NSNotFound) return YES;
	static NSCharacterSet *text;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableCharacterSet *set = [NSMutableCharacterSet alphanumericCharacterSet];
		[set formUnionWithCharacterSet:[NSCharacterSet punctuationCharacterSet]];
		text = [set copy];
	});
	return ![text characterIsMember:[s characterAtIndex:0]];
}

+ (void)prepare {
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ ETPatterns(); });
}

// Called for every tapback built or rebuilt: remembered for the current preferred languages.
+ (NSString *)preferredLanguage {
	static NSArray<NSString *> *lastTags;
	static NSString *lastLanguage;
	NSArray<NSString *> *tags = [NSLocale preferredLanguages];
	@synchronized (self) {
		if (lastLanguage && [tags isEqualToArray:lastTags]) return lastLanguage;
	}
	NSString *language = [self languageForTags:tags];
	@synchronized (self) {
		lastTags = [tags copy];
		lastLanguage = language;
	}
	return language;
}

+ (NSString *)languageForTags:(NSArray<NSString *> *)tags {
	NSDictionary *languages = ETLanguages();
	for (NSString *tag in tags) {
		NSArray<NSString *> *parts = [tag componentsSeparatedByString:@"-"];
		NSString *base = parts.firstObject;
		NSMutableArray<NSString *> *candidates = [NSMutableArray array];
		if ([base isEqualToString:@"zh"]) {
			BOOL traditional = [tag containsString:@"Hant"] || [tag hasSuffix:@"-TW"] || [tag hasSuffix:@"-HK"] || [tag hasSuffix:@"-MO"];
			[candidates addObject:[tag containsString:@"-HK"] || [tag containsString:@"-MO"] ? @"zh_HK" : (traditional ? @"zh_TW" : @"zh_CN")];
		} else {
			if ([base isEqualToString:@"nb"] || [base isEqualToString:@"nn"]) base = @"no";
			if ([base isEqualToString:@"iw"]) base = @"he";
			NSString *region = parts.lastObject.length == 2 || [parts.lastObject isEqualToString:@"419"] ? parts.lastObject : nil;
			if (region) [candidates addObject:[NSString stringWithFormat:@"%@_%@", base, region]];
			[candidates addObject:base];
		}
		for (NSString *candidate in candidates) if (languages[candidate]) return candidate;
	}
	return @"en";
}

+ (BOOL)isSingleEmoji:(NSString *)text {
	return [text isKindOfClass:[NSString class]] && ETLooksLikeEmoji(text);
}

+ (NSString *)fallbackTextForEmoji:(NSString *)emoji quote:(NSString *)quote kind:(NSString *)kind removal:(BOOL)removal language:(NSString *)language {
	if (!emoji.length) return nil;
	NSString *action = removal ? @"remove" : @"add";
	NSDictionary *languages = ETLanguages();
	NSDictionary *formats = languages[language][action] ?: languages[@"en"][action];
	NSString *format = formats[kind] ?: formats[@"attachment"];
	if (!format) return nil;
	// Formats come from Apple's loctable: "%@" / "%1$@" (emoji) and "%2$@" (quote, kind "text" only).
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wformat-nonliteral"
	return [NSString stringWithFormat:format, emoji, quote ?: @""];
#pragma clang diagnostic pop
}

// ChatKit parses the same tapback bodies on every reload of a cell: remember recent results (misses too).
+ (ETParsedTapback *)parse:(NSString *)text {
	if (![text isKindOfClass:[NSString class]] || !text.length || text.length > 4096) return nil;
	static NSCache<NSString *, id> *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [NSCache new];
		cache.countLimit = 256;
	});
	id cached = [cache objectForKey:text];
	if (cached) return cached == [NSNull null] ? nil : cached;
	ETParsedTapback *result = [self parseUncached:text];
	[cache setObject:result ?: (id)[NSNull null] forKey:[text copy]];
	return result;
}

+ (ETParsedTapback *)parseUncached:(NSString *)text {
	NSString *normalized = [self normalize:text];
	NSRange all = NSMakeRange(0, normalized.length);
	NSArray<ETFormatPattern *> *patterns = ETPatterns();
	NSUInteger anchorCount = ETAnchorList.count;
	BOOL present[anchorCount ?: 1];
	for (NSUInteger i = 0; i < anchorCount; i++) present[i] = [normalized rangeOfString:ETAnchorList[i]].location != NSNotFound;
	for (ETFormatPattern *p in patterns) {
		if (p.anchorIndex != NSNotFound && !present[p.anchorIndex]) continue;
		NSTextCheckingResult *m = [p.regex firstMatchInString:normalized options:0 range:all];
		if (!m) continue;
		NSString *emoji = [normalized substringWithRange:[m rangeAtIndex:p.emojiGroup]];
		if (!ETLooksLikeEmoji(emoji)) continue;
		ETParsedTapback *result = [ETParsedTapback new];
		result.isRemoval = p.isRemoval;
		result.emoji = emoji;
		result.kind = p.kind;
		result.language = p.language;
		if (p.quoteGroup) result.quote = [normalized substringWithRange:[m rangeAtIndex:p.quoteGroup]];
		return result;
	}
	return nil;
}

@end
