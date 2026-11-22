#import <Foundation/Foundation.h>

// Per-conversation overrides of the four privacy switches (hideRead, hideDelivered, hideTyping, blockUnsend: the ETPrefs…Key names).
// Each conversation can say "follow the general switch" (default, nothing stored), "on" or "off". Stored in one plist as
// { <conversation key>: { <switch>: ETChatOverrideOn | ETChatOverrideOff } }; the key is a hash of the chat identifier, so the file holds
// no phone numbers or emails. Written by Messages (the conversation details screen), read by imagent; every process caches the file and
// reloads it when ETChatPrefsChangedNotification arrives.

#define ETChatPrefsChangedNotification "com.qn.tapbacks18/ChatPrefsChanged"

typedef NS_ENUM(NSInteger, ETChatOverride) {
	ETChatOverrideInherit = 0, // follow the general switch
	ETChatOverrideOn = 1,
	ETChatOverrideOff = 2,
};

// Hash of a chat identifier (the string imagent calls chatIdentifier / identifier: and ChatKit's chat.chatIdentifier), or nil.
NSString *ETChatPrefsKey(NSString *chatIdentifier);

ETChatOverride ETChatPrefGet(NSString *chatIdentifier, NSString *feature);
ETChatOverride ETChatPrefGetByKey(NSString *key, NSString *feature); // key = ETChatPrefsKey(...)
// Inherit removes the override. `name` (optional) is the conversation's display name, kept so Settings can list the conversation;
// it is dropped with the last override. Writes the file and posts ETChatPrefsChangedNotification; NO when no directory was writable.
BOOL ETChatPrefSet(NSString *chatIdentifier, NSString *feature, ETChatOverride mode, NSString *name);
BOOL ETChatPrefSetByKey(NSString *key, NSString *feature, ETChatOverride mode, NSString *name);
// Updates the saved display name of a conversation that already has overrides (does nothing otherwise).
void ETChatPrefRememberName(NSString *key, NSString *name);
// Removes every override of one conversation.
BOOL ETChatPrefRemoveByKey(NSString *key);
// Conversations that have an override, by name: [{key, name, overrides: {switch: ETChatOverrideOn | ETChatOverrideOff}}].
NSArray<NSDictionary *> *ETChatPrefEntries(void);

// YES when at least one conversation has an override: lets callers skip the (costly) chat lookup when nothing could change.
BOOL ETChatPrefsActive(void);

// The one decision: should `feature` apply to this conversation? NO while the master switch is off; the conversation's override if it
// has one; else the general switch. chatIdentifier may be nil (chat unknown): then the general switch decides.
BOOL ETPrivacyEnabled(NSString *feature, NSString *chatIdentifier);

// imagent only: which conversation an incoming message belongs to, by message GUID, remembered when the message comes out of
// BlastDoor (before its first delivery receipt, when the database cannot answer yet). Keeps the last 200.
void ETChatMapRemember(NSString *guid, NSString *chatIdentifier);
NSString *ETChatMapLookup(NSString *guid);
