#import "T18ListController.h"

// Settings → Tapbacks18 → Conversation Privacy: the conversations that have their own privacy switches (set from the conversation
// details screen in Messages). A row opens T18ChatDetailController. Swipe left to remove a conversation's overrides.
@interface T18ChatListController : T18ListController
@end

// One conversation (specifier properties chatKey, chatName): hosts the same page Messages shows, ETChatPrivacyController.
@interface T18ChatDetailController : T18ListController
@end
