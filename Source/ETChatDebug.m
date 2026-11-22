#import "ETChatDebug.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>

id ETSafeValue(id object, NSString *key) {
	if (!object) return nil;
	@try { return [object valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

NSString *ETChatTag(id value) {
	if (!value || value == [NSNull null]) return @"nil";
	if (![value isKindOfClass:[NSString class]]) return [NSString stringWithFormat:@"<%@>", NSStringFromClass([value class])];
	NSString *text = value;
	NSRange semicolon = [text rangeOfString:@";" options:NSBackwardsSearch];
	NSString *core = semicolon.location == NSNotFound ? text : [text substringFromIndex:NSMaxRange(semicolon)];
	if (!core.length) return @"empty";
	const char *utf8 = core.UTF8String;
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(utf8, (CC_LONG)strlen(utf8), digest);
	NSCharacterSet *notDigits = [[NSCharacterSet characterSetWithCharactersInString:@"+0123456789"] invertedSet];
	NSString *kind = [core containsString:@"@"] ? @"email" : ([core hasPrefix:@"chat"] ? @"group" : ([core rangeOfCharacterFromSet:notDigits].location == NSNotFound ? @"tel" : @"other"));
	return [NSString stringWithFormat:@"%@#%lu#%02x%02x%@", kind, (unsigned long)core.length, digest[0], digest[1], semicolon.location == NSNotFound ? @"" : @";"];
}

NSString *ETChatDescribe(id chat) {
	if (!chat) return @"nil";
	if ([chat isKindOfClass:[NSString class]]) return [NSString stringWithFormat:@"id=%@", ETChatTag(chat)];
	// CKConversation wraps the IMChat.
	id inner = [NSStringFromClass([chat class]) containsString:@"Conversation"] ? ETSafeValue(chat, @"chat") : nil;
	if (inner) chat = inner;
	NSMutableString *line = [NSMutableString stringWithFormat:@"class=%@", NSStringFromClass([chat class])];
	for (NSString *key in @[ @"chatIdentifier", @"guid", @"groupID" ]) {
		id value = ETSafeValue(chat, key);
		if (value) [line appendFormat:@" %@=%@", key, ETChatTag(value)];
	}
	for (NSString *key in @[ @"style", @"isGroupChat", @"isGroup", @"serviceName" ]) {
		id value = ETSafeValue(chat, key);
		if (value) [line appendFormat:@" %@=%@", key, value];
	}
	return line;
}

NSString *ETObjectSummary(id object) {
	if (!object) return @"nil";
	NSMutableArray *parts = [NSMutableArray array];
	NSMutableSet *seen = [NSMutableSet set];
	for (Class cls = [object class]; cls && cls != [NSObject class] && parts.count < 80; cls = class_getSuperclass(cls)) {
		unsigned int count = 0;
		objc_property_t *properties = class_copyPropertyList(cls, &count);
		for (unsigned int i = 0; i < count; i++) {
			NSString *name = [NSString stringWithUTF8String:property_getName(properties[i])];
			if ([seen containsObject:name]) continue;
			[seen addObject:name];
			id value = ETSafeValue(object, name);
			if (!value) continue;
			NSString *shown;
			if ([value isKindOfClass:[NSString class]]) shown = ETChatTag(value);
			else if ([value isKindOfClass:[NSNumber class]]) shown = [value description];
			else if ([value isKindOfClass:[NSData class]]) shown = [NSString stringWithFormat:@"data(%lu)", (unsigned long)[value length]];
			else if ([value isKindOfClass:[NSArray class]]) shown = [NSString stringWithFormat:@"array(%lu)", (unsigned long)[value count]];
			else if ([value isKindOfClass:[NSDictionary class]]) shown = [NSString stringWithFormat:@"dict(%lu)", (unsigned long)[value count]];
			else shown = [NSString stringWithFormat:@"<%@>", NSStringFromClass([value class])];
			[parts addObject:[NSString stringWithFormat:@"%@=%@", name, shown]];
		}
		free(properties);
	}
	return [NSString stringWithFormat:@"%@ {%@}", NSStringFromClass([object class]), [parts componentsJoinedByString:@" "]];
}

NSString *ETIDShape(id value) {
	if (![value isKindOfClass:[NSString class]]) return ETChatTag(value);
	NSString *text = value;
	NSRange colon = [text rangeOfString:@":"];
	NSString *prefix = colon.location == NSNotFound ? @"-" : [text substringToIndex:colon.location];
	NSMutableArray *lengths = [NSMutableArray array];
	for (NSString *segment in [text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@":/"]]) [lengths addObject:@(segment.length)];
	return [NSString stringWithFormat:@"%@ len=%lu segments=%@", prefix, (unsigned long)text.length, [lengths componentsJoinedByString:@","]];
}
