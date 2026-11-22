#import <UIKit/UIKit.h>

// One conversation's privacy overrides: General / On / Off for each of Hide Read, Hide Delivered, Hide Typing, Keep Unsend
// (ETChatPrefs). Used by the conversation details screen in Messages (ChatPrivacyUI.x, presented in a navigation controller with
// a Done button) and by Settings → Tapbacks18 → Conversation Privacy (pushed). Set chatKey = ETChatPrefsKey(chatIdentifier).
@interface ETChatPrivacyController : UITableViewController
@property (nonatomic, copy) NSString *chatKey;
@property (nonatomic, copy) NSString *chatName; // kept with the overrides so Settings can list the conversation
@end
