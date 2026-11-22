#import "ETLog.h"
#import "ETGzip.h"
#include <roothide.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#define ETLogMaxRecordChars 6000
static NSString *const ETRecordSeparator = @"\x1e";

// First directory the sandbox really lets us write to wins; the reader looks in all of them.
static NSArray<NSString *> *ETLogDirectories(void) {
	return @[ jbroot(@"/var/mobile/Library/Caches/Tapbacks18"), jbroot(@"/var/mobile/Library/Tapbacks18/Logs"), jbroot(@"/var/tmp/Tapbacks18") ];
}

static NSString *ETWritableDirectory(void) {
	static NSString *directory;
	static BOOL failed;
	if (directory || failed) return directory;
	for (NSString *candidate in ETLogDirectories()) {
		if (![[NSFileManager defaultManager] createDirectoryAtPath:candidate withIntermediateDirectories:YES attributes:nil error:NULL]) continue;
		// access() can say yes where the sandbox still refuses open(): try a real file.
		NSString *probe = [candidate stringByAppendingPathComponent:@".probe"];
		int fd = open(probe.fileSystemRepresentation, O_WRONLY | O_CREAT, 0644);
		if (fd < 0) continue;
		close(fd);
		unlink(probe.fileSystemRepresentation);
		directory = candidate;
		return directory;
	}
	failed = YES;
	NSLog(@"[Tapbacks18Log] [log] no writable log directory, debug log file disabled");
	return nil;
}

// Appends one record to this process's log file.
static void ETLogFileAppend(NSString *tag, NSString *text) {
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("com.qn.tapbacks18.log", DISPATCH_QUEUE_SERIAL); });
	long long millis = (long long)([[NSDate date] timeIntervalSince1970] * 1000);
	NSString *process = [[NSProcessInfo processInfo] processName];
	if (text.length > ETLogMaxRecordChars) text = [[text substringToIndex:ETLogMaxRecordChars] stringByAppendingString:@"…"];
	NSString *record = [NSString stringWithFormat:@"%@%lld %@ [%@] %@\n", ETRecordSeparator, millis, process, tag, text];
	dispatch_async(queue, ^{
		NSString *directory = ETWritableDirectory();
		if (!directory) return;
		NSString *path = [directory stringByAppendingPathComponent:[process stringByAppendingString:@".log"]];
		struct stat st;
		if (stat(path.fileSystemRepresentation, &st) == 0 && st.st_size >= ETLogFileMaxBytes)
			rename(path.fileSystemRepresentation, [path stringByAppendingString:@".1"].fileSystemRepresentation);
		int fd = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
		if (fd < 0) return;
		NSData *data = [record dataUsingEncoding:NSUTF8StringEncoding];
		write(fd, data.bytes, data.length);
		close(fd);
	});
}

static NSArray<NSString *> *ETLogPaths(void) {
	NSMutableArray *paths = [NSMutableArray array];
	for (NSString *directory in ETLogDirectories()) {
		for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL]) {
			if ([name hasSuffix:@".log"] || [name hasSuffix:@".log.1"]) [paths addObject:[directory stringByAppendingPathComponent:name]];
		}
	}
	return paths;
}

NSString *ETLogFileRead(NSUInteger maxBytes) {
	NSMutableArray<NSArray *> *records = [NSMutableArray array]; // [millis, line]
	for (NSString *path in ETLogPaths()) {
		NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
		for (NSString *record in [content componentsSeparatedByString:ETRecordSeparator]) {
			NSRange space = [record rangeOfString:@" "];
			if (space.location == NSNotFound) continue;
			long long millis = [[record substringToIndex:space.location] longLongValue];
			if (millis <= 0) continue;
			[records addObject:@[ @(millis), [record substringFromIndex:NSMaxRange(space)] ]];
		}
	}
	[records sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
	NSDateFormatter *formatter = [NSDateFormatter new];
	formatter.dateFormat = @"MM-dd HH:mm:ss.SSS";
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	NSUInteger total = 0;
	for (NSArray *record in [records reverseObjectEnumerator]) {
		NSString *time = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:[record[0] longLongValue] / 1000.0]];
		NSString *line = [NSString stringWithFormat:@"%@ %@", time, record[1]];
		if (total + line.length > maxBytes && lines.count) break;
		total += line.length;
		[lines insertObject:line atIndex:0];
	}
	return [lines componentsJoinedByString:@""];
}

NSUInteger ETLogFileTotalSize(void) {
	NSUInteger size = 0;
	for (NSString *path in ETLogPaths()) size += [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] fileSize];
	return size;
}

void ETLogFileClear(void) {
	for (NSString *path in ETLogPaths()) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
}

#define ETChunk 800

void ETLogWrite(NSString *tag, NSString *text) {
	if (!ETDebugEnabled()) return;
	NSUInteger len = text.length, parts = MAX(1, (len + ETChunk - 1) / ETChunk);
	for (NSUInteger i = 0; i < parts; i++) {
		NSRange r = NSMakeRange(i * ETChunk, MIN(ETChunk, len - i * ETChunk));
		NSLog(@"[Tapbacks18Log] [%@] (%lu/%lu) %@", tag, (unsigned long)i + 1, (unsigned long)parts, len ? [text substringWithRange:r] : @"");
	}
	ETLogFileAppend(tag, text);
}

NSString *ETRedact(NSString *text) {
	return text.length ? [NSString stringWithFormat:@"<%lu chars>", (unsigned long)text.length] : @"<empty>";
}

static id ETDecode(id obj, int depth);

// Turn NSData that is (gzipped) plist into objects, otherwise show a short hex preview.
static id ETDecodeData(NSData *data, int depth) {
	const uint8_t *b = data.bytes;
	if (data.length >= 2 && b[0] == 0x1f && b[1] == 0x8b) {
		NSData *raw = ETGunzip(data);
		if (raw) return @{ @"<gzip>": ETDecodeData(raw, depth) };
	}
	if (data.length >= 6 && memcmp(b, "bplist", 6) == 0) {
		id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
		if (plist) return @{ @"<bplist>": ETDecode(plist, depth + 1) };
	}
	NSUInteger n = MIN(data.length, 48);
	NSMutableString *hex = [NSMutableString string];
	for (NSUInteger i = 0; i < n; i++) [hex appendFormat:@"%02x", b[i]];
	return [NSString stringWithFormat:@"<data %lu bytes: %@%@>", (unsigned long)data.length, hex, data.length > n ? @"…" : @""];
}

// Message text ("t", "ams") and handles ("p", "sP", "tP") are replaced by their length.
static BOOL ETIsSensitiveKey(NSString *key) {
	static NSSet *keys;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ keys = [NSSet setWithObjects:@"t", @"ams", @"p", @"sP", @"tP", nil]; });
	return [keys containsObject:key];
}

static id ETRedactValue(id value) {
	if ([value isKindOfClass:[NSString class]]) return ETRedact(value);
	if ([value isKindOfClass:[NSArray class]]) {
		NSMutableArray *redacted = [NSMutableArray array];
		for (id item in (NSArray *)value) [redacted addObject:ETRedactValue(item)];
		return redacted;
	}
	return value;
}

static id ETDecode(id obj, int depth) {
	if (depth > 8) return @"<…>";
	if ([obj isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *d = [NSMutableDictionary dictionary];
		[(NSDictionary *)obj enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
			NSString *key = [k description];
			d[key] = ETIsSensitiveKey(key) && !([v isKindOfClass:[NSData class]]) ? ETRedactValue(v) : ETDecode(v, depth + 1);
		}];
		return d;
	}
	if ([obj isKindOfClass:[NSArray class]]) {
		NSMutableArray *a = [NSMutableArray array];
		for (id v in (NSArray *)obj) [a addObject:ETDecode(v, depth + 1)];
		return a;
	}
	if ([obj isKindOfClass:[NSData class]]) return ETDecodeData(obj, depth);
	if (!obj) return @"<nil>";
	if ([obj isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNumber class]])
		return obj;
	if ([obj isKindOfClass:[NSDate class]]) return [obj description];
	return [NSString stringWithFormat:@"<%@> %@", NSStringFromClass([obj class]), [obj description]];
}

NSString *ETDump(id obj) {
	id decoded = ETDecode(obj, 0);
	if ([NSJSONSerialization isValidJSONObject:decoded]) {
		NSData *json = [NSJSONSerialization dataWithJSONObject:decoded options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
		if (json) return [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
	}
	return [decoded description];
}

// Flag payloads that look like tapbacks (contain associated-message keys) so they are easy to grep.
NSString *ETTag(NSString *base, NSString *dump) {
	BOOL assoc = [dump rangeOfString:@"\"amk\""].location != NSNotFound || [dump rangeOfString:@"\"amt\""].location != NSNotFound;
	return assoc ? [base stringByAppendingString:@" TAPBACK"] : base;
}
