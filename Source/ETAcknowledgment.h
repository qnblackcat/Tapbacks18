#import <Foundation/Foundation.h>
#import "ETTapbackParser.h"

// Tapback chat items of ChatKit / IMCore (Messages). Emoji tapbacks are stored as hearts with the emoji in the body text.

// The IMAggregateAcknowledgmentChatItem of a CKAggregateAcknowledgmentChatItem, or the argument itself.
id ETIMAggregate(id aggregate);
// Tapbacks (IMAssociatedMessageChatItem) of an aggregate, CK or IM.
NSArray *ETAcknowledgments(id aggregate);
// Parsed body of one tapback (IMAssociatedMessageChatItem or its IMAssociatedMessageItem); nil for classic tapbacks.
ETParsedTapback *ETTapbackOfAcknowledgment(id ack);
// Its emoji; nil for classic tapbacks and removals.
NSString *ETEmojiOfAcknowledgment(id ack);
