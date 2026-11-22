#import "ETTapbackInterpreter.h"
#import "ETTapbackParser.h"
#import "ETLog.h"
#import "ETUtil.h"
#import "ETSettings.h"
#import <objc/runtime.h>

// IMDaemonCore / IMSharedUtilities (imagent), verified on iOS 16.3 and 17.1.1. Classes are looked up at runtime.
@interface IMDMessageStore : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)itemsWithHandles:(NSArray *)handles onServices:(NSArray *)services limit:(unsigned long long)limit;
- (NSArray *)itemsWithRoomNames:(NSArray *)roomNames onServices:(NSArray *)services limit:(unsigned long long)limit;
@end

@interface IMDChat : NSObject
@property (copy) NSString *guid, *chatIdentifier, *roomName, *serviceName;
@property unsigned char style;
@end

@interface IMAssociatedMessageItem : NSObject
- (instancetype)initWithMessageItem:(id)messageItem;
@property (retain, nonatomic) NSString *guid;
@property (retain, nonatomic) NSString *associatedMessageGUID;
@property (nonatomic) long long associatedMessageType;
@property (nonatomic) NSRange associatedMessageRange;
@property (retain, nonatomic) NSDictionary *messageSummaryInfo;
@property (retain, nonatomic) NSAttributedString *body;
- (void)_regenerateBodyData;
@end

static const unsigned long long ETSearchLimit = 200;
static const unsigned char ETChatStyleGroup = '+';

// Visible text of an IMMessageItem, without attachment placeholders.
static NSString *ETItemText(id item) {
	NSString *text = ETBodyText(item);
	return text ? [ETTapbackParser normalize:[text stringByReplacingOccurrencesOfString:@"￼" withString:@""]] : nil;
}

static NSArray *ETRecentItems(IMDChat *chat, NSString **source) {
	IMDMessageStore *store = [objc_getClass("IMDMessageStore") sharedInstance];
	if (!store || !chat) return nil;
	// -messagesInChat:earliestDate:limit: (iOS 17 only) returned nothing with a nil date on 17.1.1;
	// these two exist on 16 and 17 and return the newest items.
	NSArray *items;
	if (chat.serviceName) {
		if (chat.style == ETChatStyleGroup && chat.roomName) {
			items = [store itemsWithRoomNames:@[ chat.roomName ] onServices:@[ chat.serviceName ] limit:ETSearchLimit];
			*source = @"itemsWithRoomNames";
		} else if (chat.chatIdentifier) {
			items = [store itemsWithHandles:@[ chat.chatIdentifier ] onServices:@[ chat.serviceName ] limit:ETSearchLimit];
			*source = @"itemsWithHandles";
		}
	}
	// Newest first.
	return [items sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
		return [ETValue(b, @"time") compare:ETValue(a, @"time") ?: [NSDate distantPast]];
	}];
}

static BOOL ETIsCandidate(id item, NSString *excludeGUID) {
	if ([NSStringFromClass([item class]) containsString:@"Associated"]) return NO;
	return ![ETValue(item, @"guid") isEqual:excludeGUID];
}

// Quote matches the message text exactly, or as a prefix when the sender truncated it with an ellipsis.
static BOOL ETQuoteMatches(NSString *quote, NSString *text) {
	if (!text.length) return NO;
	if ([text isEqualToString:quote]) return YES;
	for (NSString *ellipsis in @[ @"…", @"..." ]) {
		if (![quote hasSuffix:ellipsis]) continue;
		NSString *prefix = [ETTapbackParser normalize:[quote substringToIndex:quote.length - ellipsis.length]];
		if (prefix.length && [text hasPrefix:prefix]) return YES;
	}
	return NO;
}

// The plain-text item rebuilt as a tapback on target: same guid, sender, time, account and body.
static id ETMakeTapbackItem(id textItem, ETParsedTapback *tapback, id target) {
	Class itemClass = objc_getClass("IMAssociatedMessageItem");
	if (![itemClass instancesRespondToSelector:@selector(initWithMessageItem:)]) return nil;
	IMAssociatedMessageItem *item = [[itemClass alloc] initWithMessageItem:textItem];
	if (!item) return nil;
	if (!item.guid && [item respondsToSelector:@selector(setGuid:)]) item.guid = ETValue(textItem, @"guid");

	BOOL isText = [tapback.kind isEqualToString:@"text"];
	NSUInteger targetLength = isText ? [ETItemText(target) length] : 0;
	item.associatedMessageGUID = [@"p:0/" stringByAppendingString:ETValue(target, @"guid")];
	item.associatedMessageType = tapback.isRemoval ? ETTapbackHeartRemove : ETTapbackHeart;
	item.associatedMessageRange = NSMakeRange(0, MAX(targetLength, (NSUInteger)1));

	// The emoji stays in the body text only: IMCore then sees a normal heart tapback, which is what shows if the tweak is not loaded.
	NSMutableDictionary *summary = [NSMutableDictionary dictionary];
	NSString *contentTypeKey = ETSymbolString("IMMessageSummaryInfoContentType", nil);
	NSString *summaryKey = ETSymbolString("IMMessageSummaryInfoSummary", nil);
	if (isText && contentTypeKey) summary[contentTypeKey] = @1;
	if (isText && summaryKey && tapback.quote) summary[summaryKey] = tapback.quote;
	item.messageSummaryInfo = summary;

	// The sender wrote the body in its own language: show it in this device's language.
	NSString *language = [ETTapbackParser preferredLanguage];
	if (![tapback.language isEqualToString:language]) {
		NSString *text = [ETTapbackParser fallbackTextForEmoji:tapback.emoji quote:tapback.quote kind:tapback.kind removal:tapback.isRemoval language:language];
		if (text.length) {
			NSAttributedString *old = item.body;
			NSDictionary *attributes = old.length ? [old attributesAtIndex:0 effectiveRange:NULL] : @{ @"__kIMMessagePartAttributeName": @0 };
			item.body = [[NSAttributedString alloc] initWithString:text attributes:attributes];
			if ([item respondsToSelector:@selector(_regenerateBodyData)]) [item _regenerateBodyData];
			ETLog(@"Convert", [NSString stringWithFormat:@"body rebuilt %@ → %@", tapback.language, language]);
		}
	}
	return item;
}

id ETInterpretIncomingItem(id messageItem, id chat) {
	@try {
		if (!ETTweakEnabled()) return nil;
		// Already a tapback (classic, or a native emoji tapback converted before BlastDoor).
		if (ETValue(messageItem, @"associatedMessageGUID")) return nil;
		NSString *text = ETItemText(messageItem);
		ETParsedTapback *tapback = [ETTapbackParser parse:text];
		if (!tapback) return nil;

		NSString *guid = ETValue(messageItem, @"guid"), *source = @"none";
		NSArray *recent = ETRecentItems(chat, &source);
		id target = nil;
		NSUInteger candidates = 0, matches = 0;
		for (id item in recent) {
			if (!ETIsCandidate(item, guid)) continue;
			candidates++;
			BOOL hit = [tapback.kind isEqualToString:@"text"]
				? ETQuoteMatches(tapback.quote, ETItemText(item))
				: [ETValue(item, @"fileTransferGUIDs") count] > 0; // non-text targets: newest message with an attachment
			if (!hit) continue;
			if (!target) target = item;
			if (++matches >= 3) break;
		}
		// Logs never carry message text or handles.
		NSString *summary = [NSString stringWithFormat:@"%@ %@ %@ kind=%@ candidates=%lu matches=%lu",
			guid, tapback.isRemoval ? @"remove" : @"add", tapback.emoji, tapback.kind, (unsigned long)candidates, (unsigned long)matches];
		ETLog(@"Convert", [NSString stringWithFormat:@"item=%@ parsed=%@ search=%@ recent=%lu target=%@ fromMe=%@ text=%@",
			guid, tapback, source, (unsigned long)recent.count, ETValue(target, @"guid"), ETValue(target, @"isFromMe"), ETRedact(ETItemText(target))]);
		if (!target) {
			ETLog(@"Convert", [summary stringByAppendingString:@": no target found, keeping plain text"]);
			return nil;
		}
		id replacement = ETMakeTapbackItem(messageItem, tapback, target);
		if (!replacement) {
			ETLog(@"Convert", [summary stringByAppendingString:@": could not build IMAssociatedMessageItem, keeping plain text"]);
			return nil;
		}
		IMAssociatedMessageItem *tapbackItem = replacement;
		ETLog(@"Convert", [NSString stringWithFormat:@"%@ → %lld on %@", summary, tapbackItem.associatedMessageType, tapbackItem.associatedMessageGUID]);
		ETLog(@"Convert", [NSString stringWithFormat:@"range=%@ summaryInfo keys=%@", NSStringFromRange(tapbackItem.associatedMessageRange), [[tapbackItem.messageSummaryInfo allKeys] componentsJoinedByString:@","]]);
		return replacement;
	} @catch (NSException *e) {
		ETLog(@"Convert", [NSString stringWithFormat:@"failed, keeping plain text: %@", e]);
		return nil;
	}
}
