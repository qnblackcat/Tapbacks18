#import "ETAcknowledgment.h"
#import "ETUtil.h"

id ETIMAggregate(id aggregate) {
	return ETValue(aggregate, @"_imAggregateAcknowledgmentChatItem") ?: aggregate;
}

NSArray *ETAcknowledgments(id aggregate) {
	NSArray *acks = ETValue(ETIMAggregate(aggregate), @"acknowledgments");
	return [acks isKindOfClass:[NSArray class]] ? acks : nil;
}

ETParsedTapback *ETTapbackOfAcknowledgment(id ack) {
	return [ETTapbackParser parse:ETBodyText(ETValue(ack, @"_imAssociatedMessageItem") ?: ack)];
}

NSString *ETEmojiOfAcknowledgment(id ack) {
	ETParsedTapback *parsed = ETTapbackOfAcknowledgment(ack);
	return parsed.isRemoval ? nil : parsed.emoji;
}
