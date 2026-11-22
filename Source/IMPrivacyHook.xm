// IMPrivacyHook: imagent privacy switches in iMessage.imservice (Settings → Tapbacks18 → Privacy). Each one only stops this
// device from sending something to the other person, or (Block Unsend) stops one incoming command; the rest is untouched.
//   Hide Read       drop the read receipt          -[IMDServiceSession sendReadReceiptForMessage:toChatID:identifier:style:]
//   Hide Delivered  drop the delivery receipt      -[IMDServiceSession sendDeliveryReceiptForMessageID:toID:deliveryContext:needsDeliveryReceipt:callerID:account:]
//                   and the certified delivery receipt -[MessageServiceSession _sendCertifiedDeliveryReceiptIfPossible:…]
//   Hide typing     drop typing / cancel-typing    -[IMDServiceSession sendMessage:…] when the message is a typing message
//   Block Unsend    keep a message the sender unsends (iOS 16+), edits still go through
//                   -[IMEditMessageCommandProcessingPipelineComponent runIndividuallyWithInput:]
// Selectors follow the iOS 15/16/17 headers; on a version where one is missing, Logos hooks it as a new method and nothing calls it.
// Not verified on a device yet: turn on Debug and look for "[Tapbacks18Log] Privacy" and "Unsend" lines.
// .xm: MSHookIvar (Block Unsend) is a C++ template.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
// ObjC++ file: the C helpers of ETLog / ETSettings (compiled as plain C/ObjC) need C linkage or the linker looks for mangled names.
extern "C" {
#import "ETLog.h"
#import "ETSettings.h"
#import "ETUnsendMarks.h"
#import "ETChatPrefs.h"
}

// Private selectors called on `id` values (ARC needs a visible declaration); every call is guarded by respondsToSelector:.
@interface NSObject (ETPrivacy)
- (BOOL)isTypingOrCancelTypingMessage;
- (BOOL)isTypingMessage;
- (unsigned long long)editType;
- (long long)editedMessagePartIndex;
- (id)editedMessageGUID;
- (id)editedMessagePartBody;
- (id)editedMessagePartFileTransferGUIDs;
- (BOOL)isFromStorage;
- (id)messageItems;
- (id)chatIdentifier;
- (id)guid;
- (id)originalGUID;
+ (id)sharedInstance;
- (id)chatForMessageGUID:(id)guid;
@end

// Typing indicators travel as ordinary messages flagged "typing" or "cancel typing" (IMMessage / IMMessageItem).
static BOOL ETIsTypingMessage(id message) {
	if (!message) return NO;
	if ([message respondsToSelector:@selector(isTypingOrCancelTypingMessage)]) return [message isTypingOrCancelTypingMessage];
	return [message respondsToSelector:@selector(isTypingMessage)] && [message isTypingMessage];
}

// Unsend and edit share one command (IMEditMessageCommandPipelineParameter). An edit carries the new text of the part, an
// unsend carries none, so "no body and no file transfers" tells them apart without knowing the editType values (they are
// logged to confirm). Returns NO for anything that does not look like an edit command.
static BOOL ETIsUnsendCommand(id command) {
	if (![command respondsToSelector:@selector(editedMessagePartBody)]) return NO;
	id body = [command editedMessagePartBody];
	NSUInteger bodyLength = [body respondsToSelector:@selector(length)] ? [body length] : 0;
	id transfers = [command respondsToSelector:@selector(editedMessagePartFileTransferGUIDs)] ? [command editedMessagePartFileTransferGUIDs] : nil;
	NSUInteger transferCount = [transfers respondsToSelector:@selector(count)] ? [transfers count] : 0;
	return bodyLength == 0 && transferCount == 0;
}

// ---- Which conversation? (per-conversation overrides, ETChatPrefs.h) ----
// The chat identifier is what imagent calls `identifier:` / chat.chatIdentifier; the same string ChatKit shows as chat.chatIdentifier.
static NSString *ETChatIdentifierOf(id value) {
	if ([value isKindOfClass:[NSString class]]) return value;
	@try {
		id identifier = [value respondsToSelector:@selector(chatIdentifier)] ? [value chatIdentifier] : nil;
		return [identifier isKindOfClass:[NSString class]] ? identifier : nil;
	} @catch (NSException *e) { return nil; }
}

// A stored message's chat, from the message database.
static NSString *ETChatIdentifierFromDatabase(id guid) {
	if (![guid isKindOfClass:[NSString class]]) return nil;
	@try {
		Class store = objc_getClass("IMDMessageStore");
		if (![store respondsToSelector:@selector(sharedInstance)]) return nil;
		id shared = [store sharedInstance];
		return ETChatIdentifierOf([shared respondsToSelector:@selector(chatForMessageGUID:)] ? [shared chatForMessageGUID:guid] : nil);
	} @catch (NSException *e) { return nil; }
}

// A message's chat: the GUID remembered when it came out of BlastDoor (receipts go out before it is stored), else the database.
static NSString *ETChatIdentifierForGUID(id guid) {
	return ETChatMapLookup(guid) ?: ETChatIdentifierFromDatabase(guid);
}

// Called from IMAgentHook.x for every message that comes out of BlastDoor; `chat` is already resolved there.
extern "C" void ETPrivacyIncoming(id item, id chat) {
	if (!ETChatPrefsActive()) return;
	@try {
		id guid = [item respondsToSelector:@selector(guid)] ? [item guid] : nil;
		ETChatMapRemember(guid, ETChatIdentifierOf(chat));
	} @catch (NSException *e) {}
}

// Should the switch apply? Only looks the chat up when some conversation has an override; chat nil = unknown, general switch decides.
static BOOL ETPrivacyDrop(NSString *feature, NSString *(^chat)(void), NSString *what) {
	NSString *chatIdentifier = ETChatPrefsActive() ? chat() : nil;
	BOOL drop = ETPrivacyEnabled(feature, chatIdentifier);
	if (drop) ETLog(@"Privacy", [NSString stringWithFormat:@"%@ dropped (chat %@, override %ld)", what, ETChatPrefsKey(chatIdentifier) ?: @"unknown", (long)ETChatPrefGet(chatIdentifier, feature)]);
	return drop;
}

%group Privacy
%hook MessageServiceSession

- (void)sendReadReceiptForMessage:(id)message toChatID:(id)chatID identifier:(id)identifier style:(unsigned char)style {
	if (ETPrivacyDrop(ETPrefsHideReadKey, ^{ return ETChatIdentifierOf(identifier) ?: ETChatIdentifierOf(chatID); }, @"read receipt")) return;
	%orig;
}

- (void)sendDeliveryReceiptForMessageID:(id)messageID toID:(id)toID deliveryContext:(id)context needsDeliveryReceipt:(id)needsReceipt callerID:(id)callerID account:(id)account {
	if (ETPrivacyDrop(ETPrefsHideDeliveredKey, ^{
		NSString *chat = ETChatIdentifierForGUID(messageID);
		if (!chat && [context respondsToSelector:@selector(originalGUID)]) chat = ETChatIdentifierForGUID([context originalGUID]);
		return chat;
	}, @"delivery receipt")) return;
	%orig;
}

// Probably what the sender shows as "Delivered" (not verified yet): a certified delivery receipt, a signed IDS message the recipient's
// imagent sends on its own (IDSService sendCertifiedDeliveryReceipt:), not the delivery receipt above. iOS 16/17 have an extra
// failureReason: (an out parameter); iOS 15 does not, and Logos adds a hook for a selector the class lacks as a method that
// is never called. Booleans and the out parameter are declared as full registers and forwarded untouched, so %orig sees the
// exact arguments whatever their real types are. Returns YES ("sent") when dropped, so the caller does not fall back.
- (BOOL)_sendCertifiedDeliveryReceiptIfPossible:(id)possible messageContext:(id)context guid:(id)guid messageWasStored:(unsigned long long)stored needsDeliveryReceipt:(unsigned long long)receipt failureReason:(void *)reason {
	if (ETPrivacyDrop(ETPrefsHideDeliveredKey, ^{ return ETChatIdentifierForGUID(guid); }, @"certified delivery receipt")) return YES;
	return %orig;
}

- (BOOL)_sendCertifiedDeliveryReceiptIfPossible:(id)possible messageContext:(id)context guid:(id)guid messageWasStored:(unsigned long long)stored needsDeliveryReceipt:(unsigned long long)receipt {
	if (ETPrivacyDrop(ETPrefsHideDeliveredKey, ^{ return ETChatIdentifierForGUID(guid); }, @"certified delivery receipt (iOS 15)")) return YES;
	return %orig;
}

- (void)sendMessage:(id)message toChat:(id)chat style:(unsigned char)style {
	if (ETIsTypingMessage(message) && ETPrivacyDrop(ETPrefsHideTypingKey, ^{ return ETChatIdentifierOf(chat); }, @"typing indicator (toChat)")) return;
	%orig;
}

- (void)sendMessage:(id)message toChat:(id)chat style:(unsigned char)style account:(id)account {
	if (ETIsTypingMessage(message) && ETPrivacyDrop(ETPrefsHideTypingKey, ^{ return ETChatIdentifierOf(chat); }, @"typing indicator (toChat account)")) return;
	%orig;
}

- (void)sendMessage:(id)message toChatID:(id)chatID identifier:(id)identifier style:(unsigned char)style {
	if (ETIsTypingMessage(message) && ETPrivacyDrop(ETPrefsHideTypingKey, ^{ return ETChatIdentifierOf(identifier) ?: ETChatIdentifierOf(chatID); }, @"typing indicator (toChatID)")) return;
	%orig;
}

%end
%end

// Block Unsend (test build). The pipeline looks the edited message up by its GUID, so an unsend gets a random GUID that
// matches nothing and finds no message to wipe; edits are left alone. Whether the lookup really goes by GUID, or uses
// messageItems the earlier components already resolved, is not verified: the store hook below logs every edit that still
// reaches the database, so a leak shows up in the log ("reached the store").
%group PrivacyUnsend
%hook IMEditMessageCommandProcessingPipelineComponent
- (id)runIndividuallyWithInput:(id)input {
	@try {
		if ([input respondsToSelector:@selector(editedMessagePartBody)]) {
			BOOL unsend = ETIsUnsendCommand(input);
			id target = [input respondsToSelector:@selector(editedMessageGUID)] ? [input editedMessageGUID] : nil;
			BOOL block = unsend && ETPrivacyDrop(ETPrefsBlockUnsendKey, ^{ return ETChatIdentifierForGUID(target); }, @"unsend");
			id items = [input respondsToSelector:@selector(messageItems)] ? [input messageItems] : nil;
			ETLog(@"Unsend", [NSString stringWithFormat:@"edit command: editType=%llu partIndex=%lld looksLikeUnsend=%d fromStorage=%d resolvedItems=%lu → %@",
				[input respondsToSelector:@selector(editType)] ? [input editType] : 0ULL,
				[input respondsToSelector:@selector(editedMessagePartIndex)] ? [input editedMessagePartIndex] : -1LL,
				unsend, [input respondsToSelector:@selector(isFromStorage)] && [input isFromStorage],
				(unsigned long)([items respondsToSelector:@selector(count)] ? [items count] : 0),
				block ? @"BLOCKED (target GUID replaced)" : (unsend ? @"unsend allowed (switch off)" : @"edit passes through")]);
			if (block) {
				// Remember which message this was (Messages draws a tag on it, UnsendBadgeUI.x), then hide it from the pipeline.
				if ([target isKindOfClass:[NSString class]]) ETUnsendMarkAdd(ETUnsendMarkKey(target, [input editedMessagePartIndex]));
				MSHookIvar<id>(input, "_editedMessageGUID") = [[NSUUID UUID] UUIDString];
			}
		}
	} @catch (NSException *e) {
		ETLog(@"Unsend", [NSString stringWithFormat:@"inspect failed, passing through: %@", e]);
	}
	return %orig;
}
%end

// Log only: an unsend that was not blocked (or leaked through) ends here.
%hook IMDMessageStore
- (id)storeEditedMessage:(id)message editedPartIndex:(long long)partIndex editType:(unsigned long long)editType previousMessage:(id)previous chat:(id)chat updatedAssociatedMessageItems:(id *)items {
	ETLog(@"Unsend", [NSString stringWithFormat:@"reached the store: editType=%llu partIndex=%lld", editType, partIndex]);
	return %orig;
}
%end
%end

// Called from IMAgentHook.x once MessageServiceSession exists (iMessage.imservice loaded); runs once.
extern "C" void ETInitPrivacyHooks(void) {
	%init(Privacy);
	ETLog(@"init", @"hooked privacy switches on MessageServiceSession");
	// Unsend exists from iOS 16: on 15 there is no such class and nothing to hook.
	Class edit = objc_getClass("IMEditMessageCommandProcessingPipelineComponent");
	Class store = objc_getClass("IMDMessageStore");
	if (edit && store && [edit instancesRespondToSelector:@selector(runIndividuallyWithInput:)]
		&& [store instancesRespondToSelector:NSSelectorFromString(@"storeEditedMessage:editedPartIndex:editType:previousMessage:chat:updatedAssociatedMessageItems:")]) {
		%init(PrivacyUnsend);
		ETLog(@"init", @"hooked edit command pipeline (Block Unsend)");
	} else {
		ETLog(@"init", @"edit command pipeline not found (iOS 15?), Block Unsend unavailable");
	}
}
