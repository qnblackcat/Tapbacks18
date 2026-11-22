#import <Foundation/Foundation.h>

// Plain-text emoji tapback ("Reacted 🔥 to “Ok”", like iOS 18's IMDPlainTextTapbackInterpreter): when the target is
// found in the chat, returns an IMAssociatedMessageItem (2000 add / 3000 remove) to use instead of messageItem.
// Returns nil to keep the original item.
id ETInterpretIncomingItem(id messageItem, id chat);
