// ChatDebugHook (imagent, log only): what identifies the conversation at each privacy hook point, for the per-conversation
// privacy research. Every hook only logs (with Debug on) and calls the original. Look for "[Tapbacks18Log] Chat" lines in the
// imagent log; identifiers are shown as tags (see ETChatDebug.h), the same tags ChatDebugUI.x prints for the chat you have open.
// It is initialised after the privacy hooks so it sits outside them and logs even when a privacy switch drops the call.
// .xm: same reasons as IMPrivacyHook.xm.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
extern "C" {
#import "ETLog.h"
#import "ETSettings.h"
#import "ETChatDebug.h"
}

@interface NSObject (ETChatDebug)
+ (id)sharedInstance;
- (id)chatForMessageGUID:(id)guid;
- (BOOL)isTypingOrCancelTypingMessage;
- (BOOL)isTypingMessage;
@end

// The chat a message belongs to, looked up in the message database (a delivery receipt only names the sender).
static id ETChatForMessageGUID(id guid) {
	if (![guid isKindOfClass:[NSString class]]) return nil;
	@try {
		Class store = objc_getClass("IMDMessageStore");
		if (![store respondsToSelector:@selector(sharedInstance)]) return nil;
		id shared = [store sharedInstance];
		return [shared respondsToSelector:@selector(chatForMessageGUID:)] ? [shared chatForMessageGUID:guid] : nil;
	} @catch (NSException *e) { return nil; }
}

// Experiment: the chat an incoming message belongs to, remembered by message GUID when it comes out of BlastDoor (that runs before
// the first delivery receipt), so a receipt can look its chat up before the message is in the database. Debug only.
static NSMutableDictionary<NSString *, NSString *> *ETIncomingChats;
static NSMutableArray<NSString *> *ETIncomingOrder;
static NSObject *ETIncomingLock;

static NSString *ETMappedChat(id guid) {
	if (![guid isKindOfClass:[NSString class]] || !ETIncomingLock) return @"miss";
	@synchronized (ETIncomingLock) { return ETIncomingChats[guid] ?: @"miss"; }
}

// Called from IMAgentHook.x for every message that comes out of BlastDoor, with the method's chat, from, to and groupID arguments.
extern "C" void ETChatDebugIncoming(id item, id chat, id from, id to, id groupID) {
	if (!ETDebugEnabled()) return;
	@try {
		static dispatch_once_t once;
		dispatch_once(&once, ^{ ETIncomingChats = [NSMutableDictionary dictionary]; ETIncomingOrder = [NSMutableArray array]; ETIncomingLock = [NSObject new]; });
		id guid = ETSafeValue(item, @"guid");
		// The best identifier we can get without the database: the chat's own, else the group, else the sender (a 1-1 chat is named after the other person).
		id chatIdentifier = ETSafeValue(chat, @"chatIdentifier");
		NSString *source = chatIdentifier ? @"chat" : (groupID ? @"groupID" : @"from");
		NSString *tag = ETChatTag(chatIdentifier ?: (groupID ?: from));
		if ([guid isKindOfClass:[NSString class]]) {
			@synchronized (ETIncomingLock) {
				ETIncomingChats[guid] = tag;
				[ETIncomingOrder addObject:guid];
				while (ETIncomingOrder.count > 200) { [ETIncomingChats removeObjectForKey:ETIncomingOrder.firstObject]; [ETIncomingOrder removeObjectAtIndex:0]; }
			}
		}
		ETLog(@"Chat", [NSString stringWithFormat:@"incoming guid=%@ mapped via %@ → %@ | chat[%@] from=%@ to=%@ groupID=%@\nitem: %@", ETChatTag(guid), source, tag, ETChatDescribe(chat), ETIDShape(from), ETIDShape(to), ETChatTag(groupID), ETObjectSummary(item)]);
	} @catch (NSException *e) { ETLog(@"Chat", [NSString stringWithFormat:@"incoming failed: %@", e]); }
}

static BOOL ETDebugIsTyping(id message) {
	if ([message respondsToSelector:@selector(isTypingOrCancelTypingMessage)]) return [message isTypingOrCancelTypingMessage];
	return [message respondsToSelector:@selector(isTypingMessage)] && [message isTypingMessage];
}

%group ChatDebug
%hook MessageServiceSession

- (void)sendReadReceiptForMessage:(id)message toChatID:(id)chatID identifier:(id)identifier style:(unsigned char)style {
	if (ETDebugEnabled()) ETLog(@"Chat", [NSString stringWithFormat:@"readReceipt toChatID=%@ identifier=%@ style=%d message=%@", ETChatTag(chatID), ETChatTag(identifier), style, NSStringFromClass([message class])]);
	%orig;
}

- (void)sendDeliveryReceiptForMessageID:(id)messageID toID:(id)toID deliveryContext:(id)context needsDeliveryReceipt:(id)needsReceipt callerID:(id)callerID account:(id)account {
	if (ETDebugEnabled()) ETLog(@"Chat", [NSString stringWithFormat:@"deliveryReceipt messageID=%@ toID=%@ callerID=%@ db chat[%@] mapped=%@\ncontext: %@", ETChatTag(messageID), ETIDShape(toID), ETChatTag(callerID), ETChatDescribe(ETChatForMessageGUID(messageID)), ETMappedChat(messageID), ETObjectSummary(context)]);
	%orig;
}

- (BOOL)_sendCertifiedDeliveryReceiptIfPossible:(id)possible messageContext:(id)context guid:(id)guid messageWasStored:(unsigned long long)stored needsDeliveryReceipt:(unsigned long long)receipt failureReason:(void *)reason {
	if (ETDebugEnabled()) ETLog(@"Chat", [NSString stringWithFormat:@"certifiedDelivery guid=%@ stored=%llu db chat[%@] mapped=%@\ncontext: %@", ETChatTag(guid), stored, ETChatDescribe(ETChatForMessageGUID(guid)), ETMappedChat(guid), ETObjectSummary(context)]);
	return %orig;
}

- (BOOL)_sendCertifiedDeliveryReceiptIfPossible:(id)possible messageContext:(id)context guid:(id)guid messageWasStored:(unsigned long long)stored needsDeliveryReceipt:(unsigned long long)receipt {
	if (ETDebugEnabled()) ETLog(@"Chat", [NSString stringWithFormat:@"certifiedDelivery (iOS 15) chat[%@]", ETChatDescribe(ETChatForMessageGUID(guid))]);
	return %orig;
}

- (void)sendMessage:(id)message toChat:(id)chat style:(unsigned char)style {
	if (ETDebugEnabled() && ETDebugIsTyping(message)) ETLog(@"Chat", [NSString stringWithFormat:@"typing(toChat) chat[%@] style=%d", ETChatDescribe(chat), style]);
	%orig;
}

- (void)sendMessage:(id)message toChat:(id)chat style:(unsigned char)style account:(id)account {
	if (ETDebugEnabled() && ETDebugIsTyping(message)) ETLog(@"Chat", [NSString stringWithFormat:@"typing(toChat account) chat[%@] style=%d", ETChatDescribe(chat), style]);
	%orig;
}

- (void)sendMessage:(id)message toChatID:(id)chatID identifier:(id)identifier style:(unsigned char)style {
	if (ETDebugEnabled() && ETDebugIsTyping(message)) ETLog(@"Chat", [NSString stringWithFormat:@"typing(toChatID) toChatID=%@ identifier=%@ style=%d", ETChatTag(chatID), ETChatTag(identifier), style]);
	%orig;
}

%end
%end

%group ChatDebugEdit
%hook IMEditMessageCommandProcessingPipelineComponent
- (id)runIndividuallyWithInput:(id)input {
	if (ETDebugEnabled()) {
		id chat = ETSafeValue(input, @"chat");
		ETLog(@"Chat", [NSString stringWithFormat:@"editCommand editType=%@ chat[%@] from=%@ to=%@ guidChat[%@]", ETSafeValue(input, @"editType"), ETChatDescribe(chat),
			ETChatTag(ETSafeValue(input, @"fromIdentifier")), ETChatTag(ETSafeValue(input, @"toIdentifier")), ETChatDescribe(ETChatForMessageGUID(ETSafeValue(input, @"editedMessageGUID")))]);
	}
	return %orig;
}
%end
%end

// Called from IMAgentHook.x right after ETInitPrivacyHooks (so these hooks wrap the privacy ones); runs once.
extern "C" void ETInitChatDebugHooks(void) {
	%init(ChatDebug);
	Class edit = objc_getClass("IMEditMessageCommandProcessingPipelineComponent");
	if (edit && [edit instancesRespondToSelector:@selector(runIndividuallyWithInput:)]) %init(ChatDebugEdit);
	ETLog(@"init", @"chat debug hooks installed");
}
