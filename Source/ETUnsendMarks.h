#import <Foundation/Foundation.h>

// Messages whose unsend was blocked (Block Unsend). imagent writes the list when it blocks an unsend; Messages reads it to
// draw a tag next to the bubble (UnsendBadgeUI.x). The list lives in a plist inside jbroot, in the same directories as the
// debug logs (the first one the sandbox lets a process write to), newest last, capped at 500 entries.
#define ETUnsendMarksChangedNotification "com.qn.tapbacks18/UnsendMarksChanged"

// Key of one message part: "<message GUID>#<part index>".
NSString *ETUnsendMarkKey(NSString *guid, long long partIndex);

// imagent: remembers the key and posts ETUnsendMarksChangedNotification. Does nothing when it is already there.
void ETUnsendMarkAdd(NSString *key);
// Any process: whether the key was marked. Reads the plists once; ETUnsendMarksReload() reads them again.
BOOL ETUnsendMarked(NSString *key);
void ETUnsendMarksReload(void);
