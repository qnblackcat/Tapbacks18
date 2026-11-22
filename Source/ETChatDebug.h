#import <Foundation/Foundation.h>

// Debug helpers for the per-conversation privacy research (ChatDebugHook.xm in imagent, ChatDebugUI.x in Messages). Nothing
// here changes behaviour. Identifiers never go into logs: a chat identifier is shown as a tag that two processes can compare.

// "<kind>#<length>#<4 hex of a SHA-256>[;]" of the identifier: kind is tel / email / group / other, the last part of a
// "service;style;identifier" GUID is the identifier, and a trailing ";" says the value had a service prefix. Non-strings
// show as "<ClassName>", nil as "nil". The same identifier gives the same tag in every process.
NSString *ETChatTag(id value);
// One line about a chat-like object (IMDChat, IMChat, CKConversation) or a plain identifier string: class, identifier tags,
// style and group flag. Tolerates any object (every key is read with KVC inside @try).
NSString *ETChatDescribe(id chat);
// valueForKey: that returns nil instead of throwing.
id ETSafeValue(id object, NSString *key);
// Names and values of every property of an object (and its superclasses), for finding which fields carry a chat or a sender.
// Strings are shown as tags (ETChatTag), numbers as they are, data / arrays / dictionaries by size, other objects by class.
NSString *ETObjectSummary(id object);
// Shape of an opaque ID without its content: the part before the first ":" or "/", then the length of each segment.
NSString *ETIDShape(id value);
