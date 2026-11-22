#import "ETChatPrefs.h"
#import "ETSettings.h"
#import "ETLog.h"
#include <roothide.h>
#include <notify.h>
#import <CommonCrypto/CommonDigest.h>

static NSDictionary<NSString *, NSDictionary<NSString *, NSNumber *> *> *ETChatOverrides;
static BOOL ETChatOverridesLoaded;
static int ETChatPrefsToken = 0;
static NSDate *ETChatPrefsStamp; // modification date of the file that was loaded
static CFAbsoluteTime ETChatPrefsLastCheck;

static id ETChatPrefsLock(void) {
	static id lock;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ lock = [NSObject new]; });
	return lock;
}

// Same directories as the unsend marks: the ones both Messages and imagent could write. Caches can be purged by iOS under storage
// pressure, which only resets the overrides to "general".
static NSArray<NSString *> *ETChatPrefsDirectories(void) {
	return @[ jbroot(@"/var/mobile/Library/Caches/Tapbacks18"), jbroot(@"/var/mobile/Library/Tapbacks18/Logs"), jbroot(@"/var/tmp/Tapbacks18") ];
}

static NSString *ETChatPrefsFile(NSString *directory) {
	return [directory stringByAppendingPathComponent:@"ChatPrefs.plist"];
}

static NSDate *ETChatPrefsModified(NSString *directory) {
	return [[NSFileManager defaultManager] attributesOfItemAtPath:ETChatPrefsFile(directory) error:NULL][NSFileModificationDate];
}

// The most recently written copy wins (Messages writes into the first directory it can, imagent only reads).
static void ETChatPrefsLoadLocked(void) {
	NSDictionary *best = nil;
	NSDate *bestDate = nil;
	for (NSString *directory in ETChatPrefsDirectories()) {
		NSString *file = ETChatPrefsFile(directory);
		NSDate *date = ETChatPrefsModified(directory);
		if (!date) continue;
		NSDictionary *stored = [NSDictionary dictionaryWithContentsOfFile:file];
		if (![stored isKindOfClass:[NSDictionary class]]) continue;
		if (!bestDate || [date compare:bestDate] == NSOrderedDescending) { best = stored; bestDate = date; }
	}
	ETChatOverrides = best ?: @{};
	ETChatOverridesLoaded = YES;
	ETChatPrefsStamp = bestDate;
	ETChatPrefsLastCheck = CFAbsoluteTimeGetCurrent();
}

static void ETChatPrefsEnsureLoadedLocked(void) {
	if (!ETChatOverridesLoaded) ETChatPrefsLoadLocked();
	// The notification can be lost (a process that was not running, a sandbox that drops it): every few seconds, look at the file dates.
	else if (CFAbsoluteTimeGetCurrent() - ETChatPrefsLastCheck > 3) {
		NSDate *newest = nil;
		for (NSString *directory in ETChatPrefsDirectories()) {
			NSDate *date = ETChatPrefsModified(directory);
			if (date && (!newest || [date compare:newest] == NSOrderedDescending)) newest = date;
		}
		if ((newest || ETChatPrefsStamp) && ![newest isEqual:ETChatPrefsStamp]) ETChatPrefsLoadLocked();
		ETChatPrefsLastCheck = CFAbsoluteTimeGetCurrent();
	}
	if (!ETChatPrefsToken) {
		notify_register_dispatch(ETChatPrefsChangedNotification, &ETChatPrefsToken, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
			@synchronized (ETChatPrefsLock()) { ETChatPrefsLoadLocked(); }
		});
	}
}

NSString *ETChatPrefsKey(NSString *chatIdentifier) {
	if (![chatIdentifier isKindOfClass:[NSString class]] || !chatIdentifier.length) return nil;
	NSData *data = [chatIdentifier dataUsingEncoding:NSUTF8StringEncoding];
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
	NSMutableString *hex = [NSMutableString string];
	for (int i = 0; i < 8; i++) [hex appendFormat:@"%02x", digest[i]];
	return hex;
}

#define ETChatNameKey @"name"

ETChatOverride ETChatPrefGetByKey(NSString *key, NSString *feature) {
	if (!key || !feature) return ETChatOverrideInherit;
	@synchronized (ETChatPrefsLock()) {
		ETChatPrefsEnsureLoadedLocked();
		NSInteger value = [ETChatOverrides[key][feature] integerValue];
		return (value == ETChatOverrideOn || value == ETChatOverrideOff) ? (ETChatOverride)value : ETChatOverrideInherit;
	}
}

ETChatOverride ETChatPrefGet(NSString *chatIdentifier, NSString *feature) {
	return ETChatPrefGetByKey(ETChatPrefsKey(chatIdentifier), feature);
}

// Applies `change` to one conversation's entry and saves. An entry with no override left is dropped together with its name.
static BOOL ETChatPrefsMutate(NSString *key, void (^change)(NSMutableDictionary *entry)) {
	BOOL written = NO;
	@synchronized (ETChatPrefsLock()) {
		ETChatPrefsLoadLocked(); // start from what is on disk: another process may have written since
		NSMutableDictionary *all = [ETChatOverrides mutableCopy];
		NSMutableDictionary *entry = [all[key] mutableCopy] ?: [NSMutableDictionary dictionary];
		change(entry);
		BOOL hasOverride = NO;
		for (NSString *name in entry) if (![name isEqualToString:ETChatNameKey]) hasOverride = YES;
		if (hasOverride) all[key] = entry; else [all removeObjectForKey:key];
		ETChatOverrides = all;
		for (NSString *directory in ETChatPrefsDirectories()) {
			if (![[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL]) continue;
			if ([all writeToFile:ETChatPrefsFile(directory) atomically:YES]) { written = YES; break; }
		}
		ETChatPrefsEnsureLoadedLocked();
		ETLog(@"ChatPrefs", [NSString stringWithFormat:@"saved chat %@: %lu chat(s) with overrides, saved: %d", key, (unsigned long)all.count, written]);
	}
	notify_post(ETChatPrefsChangedNotification);
	return written;
}

BOOL ETChatPrefSetByKey(NSString *key, NSString *feature, ETChatOverride mode, NSString *name) {
	if (!key || !feature) return NO;
	return ETChatPrefsMutate(key, ^(NSMutableDictionary *entry) {
		if (mode == ETChatOverrideOn || mode == ETChatOverrideOff) entry[feature] = @(mode); else [entry removeObjectForKey:feature];
		if (name.length) entry[ETChatNameKey] = name;
	});
}

BOOL ETChatPrefSet(NSString *chatIdentifier, NSString *feature, ETChatOverride mode, NSString *name) {
	return ETChatPrefSetByKey(ETChatPrefsKey(chatIdentifier), feature, mode, name);
}

BOOL ETChatPrefRemoveByKey(NSString *key) {
	if (!key) return NO;
	return ETChatPrefsMutate(key, ^(NSMutableDictionary *entry) { [entry removeAllObjects]; });
}

void ETChatPrefRememberName(NSString *key, NSString *name) {
	if (!key || !name.length) return;
	@synchronized (ETChatPrefsLock()) {
		ETChatPrefsEnsureLoadedLocked();
		NSDictionary *entry = ETChatOverrides[key];
		if (!entry || [entry[ETChatNameKey] isEqual:name]) return; // no overrides to name, or already up to date
	}
	ETChatPrefsMutate(key, ^(NSMutableDictionary *entry) { entry[ETChatNameKey] = name; });
}

NSArray<NSDictionary *> *ETChatPrefEntries(void) {
	NSMutableArray *entries = [NSMutableArray array];
	@synchronized (ETChatPrefsLock()) {
		ETChatPrefsLoadLocked();
		for (NSString *key in ETChatOverrides) {
			NSDictionary *stored = ETChatOverrides[key];
			NSMutableDictionary *overrides = [NSMutableDictionary dictionary];
			for (NSString *feature in stored) {
				if ([feature isEqualToString:ETChatNameKey]) continue;
				NSInteger value = [stored[feature] integerValue];
				if (value == ETChatOverrideOn || value == ETChatOverrideOff) overrides[feature] = @(value);
			}
			if (!overrides.count) continue;
			NSString *name = [stored[ETChatNameKey] isKindOfClass:[NSString class]] ? stored[ETChatNameKey] : nil;
			[entries addObject:@{ @"key": key, @"name": name.length ? name : @"Unnamed conversation", @"overrides": overrides }];
		}
	}
	[entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]]; }];
	return entries;
}

BOOL ETChatPrefsActive(void) {
	@synchronized (ETChatPrefsLock()) {
		ETChatPrefsEnsureLoadedLocked();
		return ETChatOverrides.count > 0;
	}
}

BOOL ETPrivacyEnabled(NSString *feature, NSString *chatIdentifier) {
	if (!ETTweakEnabled()) return NO;
	switch (ETChatPrefGet(chatIdentifier, feature)) {
		case ETChatOverrideOn: return YES;
		case ETChatOverrideOff: return NO;
		default: return ETPrivacyGlobalEnabled(feature);
	}
}

#define ETChatMapMax 200
static NSMutableDictionary<NSString *, NSString *> *ETChatMap;
static NSMutableArray<NSString *> *ETChatMapOrder;

void ETChatMapRemember(NSString *guid, NSString *chatIdentifier) {
	if (![guid isKindOfClass:[NSString class]] || ![chatIdentifier isKindOfClass:[NSString class]] || !chatIdentifier.length) return;
	@synchronized (ETChatPrefsLock()) {
		if (!ETChatMap) { ETChatMap = [NSMutableDictionary dictionary]; ETChatMapOrder = [NSMutableArray array]; }
		if (!ETChatMap[guid]) [ETChatMapOrder addObject:guid];
		ETChatMap[guid] = chatIdentifier;
		while (ETChatMapOrder.count > ETChatMapMax) { [ETChatMap removeObjectForKey:ETChatMapOrder.firstObject]; [ETChatMapOrder removeObjectAtIndex:0]; }
	}
}

NSString *ETChatMapLookup(NSString *guid) {
	if (![guid isKindOfClass:[NSString class]]) return nil;
	@synchronized (ETChatPrefsLock()) { return ETChatMap[guid]; }
}
