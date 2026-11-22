// IDSHook (experimental, off by default): advertise the iOS 18 IDS capability "supports-stick-moji-backs" so
// iOS 18 senders deliver emoji tapbacks in their native form (amt 2006/3006 + ame + amk = target GUID) instead of
// the plain-text fallback, which has no target GUID for photos, videos and other attachments.
// iOS 18 only sends amt 2006/3006/2007/3007 to destinations that advertise it.
// Verified on identityservicesd 17.1.1 and 16.3: both hand { serviceType : client data } to
// -[IDSClientDataResult setClientDatasByServiceType:]; 17 also builds it in +[IDSClientDataGenerator _createClientDatasForServiceTypes:…].
// Applies only after re-registration (toggle iMessage off/on).

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "ETLog.h"
#import "ETSettings.h"

static NSString *const ETStickMojiBacksKey = @"supports-stick-moji-backs";

// Keys only the iMessage client data carries (ack = classic tapbacks, st = stickers).
static BOOL ETIsiMessageClientData(NSDictionary *clientData) {
	return clientData[@"supports-ack-v1"] || clientData[@"supports-st-v1"] || clientData[@"supports-emoji-stickers"];
}

// Returns a patched copy, or nil when nothing needed patching (setting off, or already advertised).
static NSDictionary *ETPatchClientDatas(NSDictionary *datas, NSString *source) {
	if (![datas isKindOfClass:[NSDictionary class]]) return nil;
	BOOL enabled = ETTweakEnabled() && ETNativeEmojiTapbacksEnabled();
	if (!enabled) {
		ETLog(@"IDS", [NSString stringWithFormat:@"%@: native emoji tapbacks off, client data unchanged", source]);
		return nil;
	}
	@try {
		NSMutableDictionary *patchedDatas = [datas mutableCopy];
		NSMutableArray *patched = [NSMutableArray array];
		for (id serviceType in datas) {
			NSDictionary *clientData = datas[serviceType];
			if (![clientData isKindOfClass:[NSDictionary class]] || !ETIsiMessageClientData(clientData)) continue;
			if ([clientData[ETStickMojiBacksKey] boolValue]) continue;
			NSMutableDictionary *patchedData = [clientData mutableCopy];
			patchedData[ETStickMojiBacksKey] = @YES;
			patchedDatas[serviceType] = patchedData;
			[patched addObject:[serviceType description]];
		}
		ETLog(@"IDS", [NSString stringWithFormat:@"%@: services %@, added %@ to %@", source, [datas allKeys], ETStickMojiBacksKey, patched]);
		return patched.count ? patchedDatas : nil;
	} @catch (NSException *e) {
		ETLog(@"IDS", [NSString stringWithFormat:@"%@: patch failed: %@", source, e]);
		return nil;
	}
}

%group ClientDataResult
%hook IDSClientDataResult
- (void)setClientDatasByServiceType:(id)datas {
	%orig(ETPatchClientDatas(datas, @"setClientDatasByServiceType") ?: datas);
}
%end
%end

%group ClientDataGenerator17
%hook IDSClientDataGenerator
+ (id)_createClientDatasForServiceTypes:(id)types withAppleIDRegistrationsForServiceTypes:(id)appleIDRegistrations ktRegDataByServiceType:(id)ktRegData publicIdentityData:(id)identityData publicIdentityError:(id)identityError keyStore:(id)keyStore isPresenceCapable:(BOOL)presenceCapable {
	id result = %orig;
	return ETPatchClientDatas(result, @"_createClientDatasForServiceTypes") ?: result;
}
%end
%end

%ctor {
	if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"identityservicesd"]) return;
	Class result = objc_getClass("IDSClientDataResult"), generator = objc_getClass("IDSClientDataGenerator");
	if (result && class_getInstanceMethod(result, @selector(setClientDatasByServiceType:))) {
		%init(ClientDataResult);
		ETLog(@"IDS", @"hooked -[IDSClientDataResult setClientDatasByServiceType:]");
	}
	SEL create17 = NSSelectorFromString(@"_createClientDatasForServiceTypes:withAppleIDRegistrationsForServiceTypes:ktRegDataByServiceType:publicIdentityData:publicIdentityError:keyStore:isPresenceCapable:");
	if (generator && class_getClassMethod(generator, create17)) {
		%init(ClientDataGenerator17);
		ETLog(@"IDS", @"hooked +[IDSClientDataGenerator _createClientDatasForServiceTypes:…]");
	}
	if (!result && !generator) ETLog(@"IDS", @"no client data classes found");
	ETLog(@"IDS", [NSString stringWithFormat:@"native emoji tapbacks setting: %d", ETNativeEmojiTapbacksEnabled()]);
}
