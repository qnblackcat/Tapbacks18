#import <Foundation/Foundation.h>

// Classic heart add / remove: how an emoji tapback is stored locally (the emoji rides in the body text).
enum { ETTapbackHeart = 2000, ETTapbackHeartRemove = 3000 };

// -valueForKey: that returns nil when the object does not respond to the selector.
id ETValue(id object, NSString *key);

// NSString constant exported by a system framework (e.g. IMMessageSummaryInfoSummary), resolved at runtime.
// Returns fallback when the symbol is missing.
NSString *ETSymbolString(const char *symbol, NSString *fallback);

// Plain text of an IM item's body (attributed "body", else "plainBody"); nil when it has none.
NSString *ETBodyText(id item);
