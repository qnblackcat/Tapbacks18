// IMAgentHook: imagent hooks in iMessage.imservice. They convert native and plain-text emoji tapbacks in both
// directions; with Debug on they also dump incoming iMessage payloads (message text and handles redacted).
// Verified on iOS 17.1.1 (21B91) and 16.3 (20D47); iOS 15.0 hooks follow the 19A346 headers, untested on a device. Logs: Console.app, filter "[Tapbacks18Log]".

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import "ETLog.h"
#import "ETUtil.h"
#import "ETNativeTapback.h"
#import "ETTapbackInterpreter.h"
#import "ETTapbackParser.h"

// Class of the notification request (UserNotifications); imagent does not link the framework, so declared here.
@interface ETNotificationRequest : NSObject
+ (instancetype)requestWithIdentifier:(NSString *)identifier content:(id)content trigger:(id)trigger;
@end

// IMPrivacyHook.x: hooks MessageServiceSession, so call it once iMessage.imservice has loaded.
void ETInitPrivacyHooks(void);
void ETInitChatDebugHooks(void);
void ETPrivacyIncoming(id item, id chat); // IMPrivacyHook.xm: remember which conversation an incoming message belongs to
void ETChatDebugIncoming(id item, id chat, id from, id to, id groupID); // ChatDebugHook.xm

static NSString *const ETDecryptedDataKey = @"IDSIncomingMessageDecryptedData";

static NSDictionary *ETConvertTopLevelNativeTapback(id message) {
	if (![message isKindOfClass:[NSDictionary class]]) return nil;
	NSData *payload = ETConvertIncomingNativeTapbackData(((NSDictionary *)message)[ETDecryptedDataKey]);
	if (!payload) return nil;
	NSMutableDictionary *converted = [(NSDictionary *)message mutableCopy];
	converted[ETDecryptedDataKey] = payload;
	return converted;
}

// Debug dump of one IDS push: tapbacks in full, everything else (receipts, typing, …) as one line. The handler is called
// twice per push, so a push seen just before is skipped.
static void ETLogTopLevel(id message) {
	@try {
		NSDictionary *push = [message isKindOfClass:[NSDictionary class]] ? message[@"IDSIncomingMessagePushPayload"] : nil;
		static id lastPush;
		id pushID = [push isKindOfClass:[NSDictionary class]] ? push[@"e"] : nil;
		if (pushID && [pushID isEqual:lastPush]) return;
		lastPush = pushID;
		NSString *dump = ETDump(message);
		NSString *tag = ETTag(@"1-TopLevel", dump);
		if ([tag hasSuffix:@"TAPBACK"]) ETLog(tag, dump);
		else ETLog(tag, [NSString stringWithFormat:@"push c=%@ v=%@ (not a tapback)", push[@"c"], push[@"v"]]);
	} @catch (NSException *e) { ETLog(@"1-TopLevel", [NSString stringWithFormat:@"dump failed: %@", e]); }
}

%group iMessagePlugin

// Raw IDS payload dump. It arrives after IMDiMessageIDSDelegate has converted the message, so nothing is converted here.
%hook MessagePushHandler
- (void)service:(id)service account:(id)account incomingTopLevelMessage:(id)message fromID:(id)fromID messageContext:(id)context {
	if (ETDebugEnabled()) ETLogTopLevel(message);
	%orig;
}
%end

%hook MessageDeliveryController
// Builders _sendMessage: runs on the outgoing dictionary. On 16.3 appendMyNickname rewrites first; the rest are for other versions.
- (void)appendChatRelatedPropertiesToMessageDictionary:(id)dictionary forMessage:(id)message chatIdentifier:(id)chatIdentifier {
	%orig;
	ETMakeNativeTapbackInPlace(dictionary, @"appendChatRelatedProperties");
}

- (void)_setReplyToGUIDForMessage:(id)message messageDictionary:(id)dictionary {
	%orig;
	ETMakeNativeTapbackInPlace(dictionary, @"setReplyToGUID");
}

- (void)_appendMyNicknameToMessageDictionary:(id)dictionary forMessage:(id)message chat:(id)chat {
	%orig;
	ETMakeNativeTapbackInPlace(dictionary, @"appendMyNickname");
}
%end

%hook IMDChat
- (void)addGroupContextToSendMessageDictionary:(id)dictionary callerID:(id)callerID {
	%orig;
	ETMakeNativeTapbackInPlace(dictionary, @"addGroupContext");
}
%end
%end

// This delegate gets the copy of the message that BlastDoor parses.
%group IDSDelegate
%hook IMDiMessageIDSDelegate
- (void)service:(id)service account:(id)account incomingTopLevelMessage:(id)message fromID:(id)fromID messageContext:(id)context {
	NSDictionary *converted = ETConvertTopLevelNativeTapback(message);
	if (converted) ETLog(@"Native", @"converted in IMDiMessageIDSDelegate");
	%orig(service, account, converted ?: message, fromID, context);
}
%end
%end

static void ETLogAfterBlastDoor(id item) {
	if (!ETDebugEnabled()) return;
	@try {
		NSMutableString *s = [NSMutableString stringWithFormat:@"class=%@\n", NSStringFromClass([item class])];
		for (NSString *key in @[ @"guid", @"associatedMessageGUID", @"associatedMessageType", @"associatedMessageRange" ]) {
			if ([item respondsToSelector:NSSelectorFromString(key)]) [s appendFormat:@"%@ = %@\n", key, [item valueForKey:key]];
		}
		[s appendFormat:@"body = %@", ETRedact(ETBodyText(item))];
		ETLog(@"3-AfterBlastDoor", s);
	} @catch (NSException *e) { ETLog(@"3-AfterBlastDoor", [NSString stringWithFormat:@"dump failed: %@", e]); }
}

%group AfterBlastDoor17
%hook MessageServiceSession
- (void)_blastDoorProcessingWithIMMessageItem:(id)item chat:(id)chat account:(id)account fromToken:(id)token fromIDSID:(id)idsid fromIdentifier:(id)from toIdentifier:(id)to participants:(id)participants groupName:(id)groupName groupID:(id)groupID isFromMe:(BOOL)isFromMe isLastFromStorage:(BOOL)isLast isFromStorage:(BOOL)isFromStorage hideLockScreenNotification:(BOOL)hide wantsCheckpointing:(BOOL)checkpointing needsDeliveryReceipt:(id)receipt messageBalloonPayloadAttachmentDictionary:(id)balloon inlineAttachments:(id)inlineAttachments attributionInfoArray:(id)attribution nicknameDictionary:(id)nickname availabilityVerificationRecipientChannelIDPrefix:(id)prefix availabilityVerificationRecipientEncryptionValidationToken:(id)validationToken idsService:(id)idsService messageContext:(id)mctx isFromTrustedSender:(BOOL)trusted completionBlock:(id)completion {
	ETLogAfterBlastDoor(item);
	ETPrivacyIncoming(item, chat);
	ETChatDebugIncoming(item, chat, from, to, groupID);
	id tapback = ETInterpretIncomingItem(item, chat);
	%orig(tapback ?: item, chat, account, token, idsid, from, to, participants, groupName, groupID, isFromMe, isLast, isFromStorage, hide, checkpointing, receipt, balloon, inlineAttachments, attribution, nickname, prefix, validationToken, idsService, mctx, trusted, completion);
}
%end
%end

// iOS 15: like 16 without validationToken: and isFromTrustedSender:.
%group AfterBlastDoor15
%hook MessageServiceSession
- (void)_blastDoorProcessingWithIMMessageItem:(id)item chat:(id)chat account:(id)account fromToken:(id)token fromIDSID:(id)idsid fromIdentifier:(id)from toIdentifier:(id)to participants:(id)participants groupName:(id)groupName groupID:(id)groupID isEncrypted:(BOOL)isEncrypted isFromMe:(BOOL)isFromMe isLastFromStorage:(BOOL)isLast isFromStorage:(BOOL)isFromStorage hideLockScreenNotification:(BOOL)hide wantsCheckpointing:(BOOL)checkpointing needsDeliveryReceipt:(id)receipt messageBalloonPayloadAttachmentDictionary:(id)balloon inlineAttachments:(id)inlineAttachments attributionInfoArray:(id)attribution nicknameDictionary:(id)nickname availabilityVerificationRecipientChannelIDPrefix:(id)prefix messageContext:(id)mctx completionBlock:(id)completion {
	ETLogAfterBlastDoor(item);
	ETPrivacyIncoming(item, chat);
	ETChatDebugIncoming(item, chat, from, to, groupID);
	id tapback = ETInterpretIncomingItem(item, chat);
	%orig(tapback ?: item, chat, account, token, idsid, from, to, participants, groupName, groupID, isEncrypted, isFromMe, isLast, isFromStorage, hide, checkpointing, receipt, balloon, inlineAttachments, attribution, nickname, prefix, mctx, completion);
}
%end
%end

// iOS 16: extra isEncrypted:, no idsService:.
%group AfterBlastDoor16
%hook MessageServiceSession
- (void)_blastDoorProcessingWithIMMessageItem:(id)item chat:(id)chat account:(id)account fromToken:(id)token fromIDSID:(id)idsid fromIdentifier:(id)from toIdentifier:(id)to participants:(id)participants groupName:(id)groupName groupID:(id)groupID isEncrypted:(BOOL)isEncrypted isFromMe:(BOOL)isFromMe isLastFromStorage:(BOOL)isLast isFromStorage:(BOOL)isFromStorage hideLockScreenNotification:(BOOL)hide wantsCheckpointing:(BOOL)checkpointing needsDeliveryReceipt:(id)receipt messageBalloonPayloadAttachmentDictionary:(id)balloon inlineAttachments:(id)inlineAttachments attributionInfoArray:(id)attribution nicknameDictionary:(id)nickname availabilityVerificationRecipientChannelIDPrefix:(id)prefix availabilityVerificationRecipientEncryptionValidationToken:(id)validationToken messageContext:(id)mctx isFromTrustedSender:(BOOL)trusted completionBlock:(id)completion {
	ETLogAfterBlastDoor(item);
	ETPrivacyIncoming(item, chat);
	ETChatDebugIncoming(item, chat, from, to, groupID);
	id tapback = ETInterpretIncomingItem(item, chat);
	%orig(tapback ?: item, chat, account, token, idsid, from, to, participants, groupName, groupID, isEncrypted, isFromMe, isLast, isFromStorage, hide, checkpointing, receipt, balloon, inlineAttachments, attribution, nickname, prefix, validationToken, mctx, trusted, completion);
}
%end
%end

// Plain text of the message dictionary the notification controller works on (keys are "__kmessage…Key").
static NSString *ETNotificationMessageText(NSDictionary *dictionary) {
	if (![dictionary isKindOfClass:[NSDictionary class]]) return nil;
	for (NSString *key in @[ @"__kmessageTextKey", @"__kmessageAttributedBodyKey" ]) {
		id value = dictionary[key];
		if ([value isKindOfClass:[NSAttributedString class]]) value = [value string];
		if ([value isKindOfClass:[NSString class]] && [value length]) return value;
	}
	return nil;
}

// Notifications: IMDPersistenceAgent (IMDPersistence) builds the banner text from the classic tapback type ("Loved “…”"). The stored body already holds
// the readable form ("Reacted 🔥 to “…”"), so use that as the banner body.
%group Notifications
%hook IMDNotificationsController
// The body is filled in here on iOS 17 (content is the mutable notification content).
- (void)_populateBodyForNotificationContent:(id)content messageDictionary:(id)dictionary {
	%orig;
	@try {
		if (!content || !ETTweakEnabled() || ![dictionary isKindOfClass:[NSDictionary class]]) return;
		NSString *body = ETNotificationMessageText(dictionary);
		ETLog(@"Notify", [NSString stringWithFormat:@"populateBody text=%@ attributedClass=%@ body=%@", ETRedact(body), NSStringFromClass([dictionary[@"__kmessageAttributedBodyKey"] class]), ETRedact([content valueForKey:@"body"])]);
		if (![ETTapbackParser parse:body].emoji.length) return;
		[content setValue:body forKey:@"body"];
		ETLog(@"Notify", @"emoji tapback notification, body replaced");
	} @catch (NSException *e) {
		ETLog(@"Notify", [NSString stringWithFormat:@"populateBody failed: %@", e]);
	}
}

- (id)_generateNotificationRequestForMessageRecord:(id)record messageDictionary:(id)dictionary chatDictionary:(id)chat isUrgentMessageTrigger:(BOOL)urgent isCarouselUITriggered:(BOOL)carousel isMostActive:(BOOL)mostActive shouldAdvanceLastAlertedMessageDate:(BOOL *)advance {
	id request = %orig;
	@try {
		if (!request || !ETTweakEnabled()) return request;
		NSString *body = ETNotificationMessageText(dictionary);
		if (![ETTapbackParser parse:body].emoji.length) return request;
		ETLog(@"Notify", @"emoji tapback notification, replacing body");
		id content = [[request valueForKey:@"content"] mutableCopy];
		if (!content) return request;
		[content setValue:body forKey:@"body"];
		id replaced = [[request class] requestWithIdentifier:[request valueForKey:@"identifier"] content:content trigger:[request valueForKey:@"trigger"]];
		return replaced ?: request;
	} @catch (NSException *e) {
		ETLog(@"Notify", [NSString stringWithFormat:@"failed, keeping original: %@", e]);
		return request;
	}
}
%end
%end

// iMessage.imservice is loaded at runtime: hook once its bundle has loaded (verified on 16.3 and 17.1.1; 15.0 untested).
static BOOL ETDidInit;
static os_unfair_lock ETInitLock = OS_UNFAIR_LOCK_INIT;
static id ETBundleObserver; // NSBundleDidLoadNotification observer, removed once the hooks are in

// Called with ETInitLock held.
static void ETInstallPluginHooks(NSString *reason) {
	Class session = objc_getClass("MessageServiceSession");
	if (!session) {
		ETLog(@"init", [NSString stringWithFormat:@"%@: MessageServiceSession missing", reason]);
		return;
	}
	ETDidInit = YES;
	%init(iMessagePlugin);
	ETInitPrivacyHooks(); // IMPrivacyHook.xm
	ETInitChatDebugHooks(); // ChatDebugHook.xm: after the privacy hooks, so it logs even when they drop a call
	NSString *afterBlastDoor = @"none";
	if ([session instancesRespondToSelector:NSSelectorFromString(@"_blastDoorProcessingWithIMMessageItem:chat:account:fromToken:fromIDSID:fromIdentifier:toIdentifier:participants:groupName:groupID:isFromMe:isLastFromStorage:isFromStorage:hideLockScreenNotification:wantsCheckpointing:needsDeliveryReceipt:messageBalloonPayloadAttachmentDictionary:inlineAttachments:attributionInfoArray:nicknameDictionary:availabilityVerificationRecipientChannelIDPrefix:availabilityVerificationRecipientEncryptionValidationToken:idsService:messageContext:isFromTrustedSender:completionBlock:")]) {
		%init(AfterBlastDoor17);
		afterBlastDoor = @"17";
	} else if ([session instancesRespondToSelector:NSSelectorFromString(@"_blastDoorProcessingWithIMMessageItem:chat:account:fromToken:fromIDSID:fromIdentifier:toIdentifier:participants:groupName:groupID:isEncrypted:isFromMe:isLastFromStorage:isFromStorage:hideLockScreenNotification:wantsCheckpointing:needsDeliveryReceipt:messageBalloonPayloadAttachmentDictionary:inlineAttachments:attributionInfoArray:nicknameDictionary:availabilityVerificationRecipientChannelIDPrefix:availabilityVerificationRecipientEncryptionValidationToken:messageContext:isFromTrustedSender:completionBlock:")]) {
		%init(AfterBlastDoor16);
		afterBlastDoor = @"16";
	} else if ([session instancesRespondToSelector:NSSelectorFromString(@"_blastDoorProcessingWithIMMessageItem:chat:account:fromToken:fromIDSID:fromIdentifier:toIdentifier:participants:groupName:groupID:isEncrypted:isFromMe:isLastFromStorage:isFromStorage:hideLockScreenNotification:wantsCheckpointing:needsDeliveryReceipt:messageBalloonPayloadAttachmentDictionary:inlineAttachments:attributionInfoArray:nicknameDictionary:availabilityVerificationRecipientChannelIDPrefix:messageContext:completionBlock:")]) {
		%init(AfterBlastDoor15);
		afterBlastDoor = @"15";
	}
	ETLog(@"init", [NSString stringWithFormat:@"hooked iMessage.imservice (%@), after-BlastDoor variant: %@", reason, afterBlastDoor]);
	[ETTapbackParser prepare];
}

// The bundle notification can arrive on another thread while %ctor runs: the lock makes sure the hooks go in once.
// Then bundle loads are no longer watched (the observer is removed outside the lock, it may be running right now).
static void ETTryInit(NSString *reason) {
	os_unfair_lock_lock(&ETInitLock);
	if (!ETDidInit) ETInstallPluginHooks(reason);
	id observer = ETDidInit ? ETBundleObserver : nil;
	if (observer) ETBundleObserver = nil;
	os_unfair_lock_unlock(&ETInitLock);
	if (observer) [[NSNotificationCenter defaultCenter] removeObserver:observer];
}

%ctor {
	NSString *process = [[NSProcessInfo processInfo] processName];
	BOOL isPersistenceAgent = [process isEqualToString:@"IMDPersistenceAgent"];
	if (!isPersistenceAgent && ![process isEqualToString:@"imagent"]) return;
	ETLog(@"init", [NSString stringWithFormat:@"loaded in %@ pid %d", process, getpid()]);
	Class notifications = objc_getClass("IMDNotificationsController");
	SEL generate = NSSelectorFromString(@"_generateNotificationRequestForMessageRecord:messageDictionary:chatDictionary:isUrgentMessageTrigger:isCarouselUITriggered:isMostActive:shouldAdvanceLastAlertedMessageDate:");
	if (notifications && (class_getInstanceMethod(notifications, generate) || class_getInstanceMethod(notifications, NSSelectorFromString(@"_populateBodyForNotificationContent:messageDictionary:")))) {
		%init(Notifications);
		ETLog(@"init", @"hooked -[IMDNotificationsController _generateNotificationRequest…]");
	} else {
		ETLog(@"init", @"IMDNotificationsController notification builder not found");
	}
	if (isPersistenceAgent) {
		[ETTapbackParser prepare];
		return; // notifications only
	}
	Class idsDelegate = objc_getClass("IMDiMessageIDSDelegate");
	if (idsDelegate && class_getInstanceMethod(idsDelegate, @selector(service:account:incomingTopLevelMessage:fromID:messageContext:))) {
		%init(IDSDelegate);
		ETLog(@"init", @"hooked -[IMDiMessageIDSDelegate service:account:incomingTopLevelMessage:…]");
	} else {
		ETLog(@"init", @"IMDiMessageIDSDelegate not found");
	}
	id observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
		NSBundle *bundle = note.object;
		if ([bundle.bundlePath containsString:@"iMessage.imservice"])
			ETTryInit([NSString stringWithFormat:@"bundle %@", bundle.bundlePath]);
	}];
	os_unfair_lock_lock(&ETInitLock);
	ETBundleObserver = observer;
	os_unfair_lock_unlock(&ETInitLock);
	ETTryInit(@"ctor"); // also removes the observer when the bundle was already loaded or loaded meanwhile
}
