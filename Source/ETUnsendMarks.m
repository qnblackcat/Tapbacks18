#import "ETUnsendMarks.h"
#import "ETLog.h"
#include <roothide.h>
#include <notify.h>

#define ETUnsendMarksMax 500

static NSMutableArray<NSString *> *ETMarks; // oldest first
static NSMutableSet<NSString *> *ETMarkSet;
static BOOL ETMarksLoaded;

static NSArray<NSString *> *ETMarkDirectories(void) {
	return @[ jbroot(@"/var/mobile/Library/Caches/Tapbacks18"), jbroot(@"/var/mobile/Library/Tapbacks18/Logs"), jbroot(@"/var/tmp/Tapbacks18") ];
}

// Called with @synchronized(ETMarkSet's owner) held: the file of every directory is merged, so it does not matter which one a process could write.
static void ETMarksLoadLocked(void) {
	NSMutableArray *all = [NSMutableArray array];
	NSMutableSet *seen = [NSMutableSet set];
	for (NSString *directory in ETMarkDirectories()) {
		NSArray *stored = [NSArray arrayWithContentsOfFile:[directory stringByAppendingPathComponent:@"UnsendMarks.plist"]];
		for (id key in stored) {
			if (![key isKindOfClass:[NSString class]] || [seen containsObject:key]) continue;
			[seen addObject:key];
			[all addObject:key];
		}
	}
	ETMarks = all;
	ETMarkSet = seen;
	ETMarksLoaded = YES;
}

static id ETMarksLock(void) {
	static id lock;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ lock = [NSObject new]; });
	return lock;
}

NSString *ETUnsendMarkKey(NSString *guid, long long partIndex) {
	return [NSString stringWithFormat:@"%@#%lld", guid, partIndex];
}

void ETUnsendMarksReload(void) {
	@synchronized (ETMarksLock()) { ETMarksLoadLocked(); }
}

BOOL ETUnsendMarked(NSString *key) {
	if (!key.length) return NO;
	@synchronized (ETMarksLock()) {
		if (!ETMarksLoaded) ETMarksLoadLocked();
		return [ETMarkSet containsObject:key];
	}
}

void ETUnsendMarkAdd(NSString *key) {
	if (!key.length) return;
	@synchronized (ETMarksLock()) {
		if (!ETMarksLoaded) ETMarksLoadLocked();
		if ([ETMarkSet containsObject:key]) return;
		[ETMarks addObject:key];
		[ETMarkSet addObject:key];
		while (ETMarks.count > ETUnsendMarksMax) {
			[ETMarkSet removeObject:ETMarks.firstObject];
			[ETMarks removeObjectAtIndex:0];
		}
		BOOL written = NO;
		for (NSString *directory in ETMarkDirectories()) {
			if (![[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL]) continue;
			if ([ETMarks writeToFile:[directory stringByAppendingPathComponent:@"UnsendMarks.plist"] atomically:YES]) { written = YES; break; }
		}
		ETLog(@"Unsend", [NSString stringWithFormat:@"marked, %lu kept, saved: %d", (unsigned long)ETMarks.count, written]);
	}
	notify_post(ETUnsendMarksChangedNotification);
}
