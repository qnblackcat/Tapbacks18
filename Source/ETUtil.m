#import "ETUtil.h"
#import <dlfcn.h>

id ETValue(id object, NSString *key) {
	return [object respondsToSelector:NSSelectorFromString(key)] ? [object valueForKey:key] : nil;
}

NSString *ETSymbolString(const char *symbol, NSString *fallback) {
	NSString *const *value = (NSString *const *)dlsym(RTLD_DEFAULT, symbol);
	return value ? *value : fallback;
}

NSString *ETBodyText(id item) {
	id body = ETValue(item, @"body");
	id text = [body respondsToSelector:@selector(string)] ? [body string] : nil;
	if (![text isKindOfClass:[NSString class]]) text = ETValue(item, @"plainBody");
	return [text isKindOfClass:[NSString class]] ? text : nil;
}
