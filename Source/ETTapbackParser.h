#import <Foundation/Foundation.h>

// A plain-text emoji tapback as sent by iOS 18 to devices without emoji tapback support,
// e.g. "Reacted 🔥 to “Ok”" / "Đã tương tác 🔥 cho “Ok”" / "Removed 🔥 from “Ok”".
@interface ETParsedTapback : NSObject
@property (nonatomic, readonly) BOOL isRemoval;
@property (nonatomic, readonly, copy) NSString *emoji;
// "text", "image", "attachment", "movie", "audio", "contact", "location", "event", "walletPass", "walletOrder"
@property (nonatomic, readonly, copy) NSString *kind;
// Quoted target text, only for kind "text".
@property (nonatomic, readonly, copy) NSString *quote;
// Language of the matching format (the sender's language).
@property (nonatomic, readonly, copy) NSString *language;
@end

@interface ETTapbackParser : NSObject
// Returns nil when text is not a plain-text emoji tapback in any known language.
+ (ETParsedTapback *)parse:(NSString *)text;
// Compiles the format patterns in the background so the first parse does not wait for them.
+ (void)prepare;
// Strips invisible formatting characters (bidi marks, ZWNJ, …) and trims whitespace.
+ (NSString *)normalize:(NSString *)text;
// YES for a single grapheme cluster that is an emoji (not a letter, digit or punctuation).
+ (BOOL)isSingleEmoji:(NSString *)text;
// The plain-text form iOS 18 sends, e.g. "Đã tương tác 🔥 cho “Ok”". quote is used for kind "text" only.
// Falls back to English when the language or kind is unknown; nil if no format exists.
+ (NSString *)fallbackTextForEmoji:(NSString *)emoji quote:(NSString *)quote kind:(NSString *)kind removal:(BOOL)removal language:(NSString *)language;
// The language key (e.g. "en", "pt_PT", "zh_CN") of the first preferred language that has formats; "en" if none.
+ (NSString *)preferredLanguage;
@end
