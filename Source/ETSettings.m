#import "ETSettings.h"
#import "ETLog.h"
#include <roothide.h>
#include <notify.h>

static BOOL ETEnabled = YES, ETNativeEnabled = NO, ETColored = YES, ETDebug = NO, ETHideRead = NO, ETHideDelivered = NO, ETHideTyping = NO, ETBlockUnsend = NO;

static void ETReloadCache(void) {
	NSDictionary *prefs = ETPrefsLoad();
	ETEnabled = prefs[ETPrefsEnabledKey] ? [prefs[ETPrefsEnabledKey] boolValue] : YES;
	ETNativeEnabled = [prefs[ETPrefsNativeEmojiTapbacksKey] boolValue];
	ETColored = prefs[ETPrefsColoredTapbacksKey] ? [prefs[ETPrefsColoredTapbacksKey] boolValue] : YES;
	ETDebug = [prefs[ETPrefsDebugKey] boolValue];
	ETHideRead = [prefs[ETPrefsHideReadKey] boolValue];
	ETHideDelivered = [prefs[ETPrefsHideDeliveredKey] boolValue];
	ETHideTyping = [prefs[ETPrefsHideTypingKey] boolValue];
	ETBlockUnsend = [prefs[ETPrefsBlockUnsendKey] boolValue];
}

static void ETEnsureCache(void) {
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		ETReloadCache();
		int token;
		notify_register_dispatch(ETPrefsChangedNotification, &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
			ETReloadCache();
		});
	});
}

NSString *ETPrefsPath(void) {
	return jbroot(@"/var/mobile/Library/Preferences/com.qn.tapbacks18.plist");
}

NSDictionary *ETPrefsLoad(void) {
	return [NSDictionary dictionaryWithContentsOfFile:ETPrefsPath()] ?: @{};
}

void ETPrefsSet(id value, NSString *key) {
	NSMutableDictionary *prefs = [ETPrefsLoad() mutableCopy];
	prefs[key] = value;
	ETPrefsReplaceAll(prefs);
}

void ETPrefsReplaceAll(NSDictionary *prefs) {
	NSString *path = ETPrefsPath();
	[[NSFileManager defaultManager] createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
	if (![prefs writeToFile:path atomically:YES]) ETLog(@"prefs", [NSString stringWithFormat:@"couldn't write %@", path]);
	notify_post(ETPrefsChangedNotification);
}

BOOL ETTweakEnabled(void) {
	ETEnsureCache();
	return ETEnabled;
}

BOOL ETNativeEmojiTapbacksEnabled(void) {
	ETEnsureCache();
	return ETNativeEnabled;
}

BOOL ETColoredTapbacksEnabled(void) {
	ETEnsureCache();
	return ETEnabled && ETColored;
}

BOOL ETDebugEnabled(void) {
	ETEnsureCache();
	return ETDebug;
}

BOOL ETHideReadEnabled(void) {
	ETEnsureCache();
	return ETEnabled && ETHideRead;
}

BOOL ETHideDeliveredEnabled(void) {
	ETEnsureCache();
	return ETEnabled && ETHideDelivered;
}

BOOL ETHideTypingEnabled(void) {
	ETEnsureCache();
	return ETEnabled && ETHideTyping;
}

BOOL ETPrivacyGlobalEnabled(NSString *key) {
	ETEnsureCache();
	if (!ETEnabled) return NO;
	if ([key isEqualToString:ETPrefsHideReadKey]) return ETHideRead;
	if ([key isEqualToString:ETPrefsHideDeliveredKey]) return ETHideDelivered;
	if ([key isEqualToString:ETPrefsHideTypingKey]) return ETHideTyping;
	if ([key isEqualToString:ETPrefsBlockUnsendKey]) return ETBlockUnsend;
	return NO;
}

BOOL ETBlockUnsendEnabled(void) {
	ETEnsureCache();
	return ETEnabled && ETBlockUnsend;
}
