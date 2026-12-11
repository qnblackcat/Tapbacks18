#import <Foundation/Foundation.h>

#define ETPrefsChangedNotification "com.qn.tapbacks18/ReloadPrefs"
#define ETPrefsEnabledKey @"enabled"
#define ETPrefsNativeEmojiTapbacksKey @"nativeEmojiTapbacks"
#define ETPrefsColoredTapbacksKey @"coloredTapbacks"
#define ETPrefsDebugKey @"debug"
#define ETPrefsHideReadKey @"hideRead"
#define ETPrefsHideDeliveredKey @"hideDelivered"
#define ETPrefsHideTypingKey @"hideTyping"
#define ETPrefsBlockUnsendKey @"blockUnsend"

// Settings live in one plist inside jbroot instead of cfprefsd, which denies the domain to sandboxed processes
// (Messages, imagent). Tapbacks18Prefs writes it and posts ETPrefsChangedNotification; every process caches the values.
NSString *ETPrefsPath(void);
NSDictionary *ETPrefsLoad(void);
// Writes the plist and posts ETPrefsChangedNotification; a nil value removes the key.
void ETPrefsSet(id value, NSString *key);
void ETPrefsReplaceAll(NSDictionary *prefs);

// Master switch (default YES): off = every hook passes through.
BOOL ETTweakEnabled(void);
// Experimental "native emoji tapbacks" switch (default NO).
BOOL ETNativeEmojiTapbacksEnabled(void);
// Colored iOS 18 look for the six classic tapbacks in the picker (default YES).
BOOL ETColoredTapbacksEnabled(void);
// Debug log switch (default NO).
BOOL ETDebugEnabled(void);

// Privacy switches (default NO), applied by IMPrivacyHook.x in imagent: stop sending read receipts, delivery receipts,
// typing indicators. Always NO while the master switch is off.
BOOL ETHideReadEnabled(void);
BOOL ETHideDeliveredEnabled(void);
BOOL ETHideTypingEnabled(void);
// Block Unsend (default NO): keep messages the sender unsends. Always NO while the master switch is off.
BOOL ETBlockUnsendEnabled(void);
// The general value of one of the four privacy switches above, by its ETPrefs…Key name (ETChatPrefs.h adds per-conversation overrides).
BOOL ETPrivacyGlobalEnabled(NSString *key);
