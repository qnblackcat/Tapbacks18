#import <Foundation/Foundation.h>

// iOS 18 native emoji tapbacks (amt 2006/3006 + ame) <-> the classic tapbacks iOS 16/17 understand.

// Incoming, decoded payload (before BlastDoor, which drops types iOS 17 does not know):
// amt 2006/3006 + ame -> classic 2000/3000 on the same amk, emoji in "t"; sticker tapbacks 2007/3007 -> plain text.
// Returns the rewritten payload, or nil to pass it through unchanged.
NSDictionary *ETConvertIncomingNativeTapback(id message);
// Same, on the decrypted payload data (gzipped or plain binary plist); the result keeps the input's encoding.
NSData *ETConvertIncomingNativeTapbackData(NSData *data);

// Outgoing: rewrites our emoji tapback in the mutable dictionary _sendMessage: is building to the iOS 18 wire format.
void ETMakeNativeTapbackInPlace(id dictionary, NSString *where);
