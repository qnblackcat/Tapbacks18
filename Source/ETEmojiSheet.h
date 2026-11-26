#import <UIKit/UIKit.h>

@interface CKChatController : UIViewController
@property (retain, nonatomic) UIContextMenuInteraction *transcriptContextMenuInteraction;
- (void)sendMessageAcknowledgment:(long long)acknowledgment chatItem:(id)chatItem previewController:(id)previewController;
@end

// On iOS 17 iPhone the tapback picker is an accessory of the transcript's context menu (Reply / Copy / …).
void ETDismissTranscriptContextMenu(CKChatController *chat);
// Small sheet with the emoji keyboard, presented from the chat after the tapback overlay is dismissed.
// onPick gets the emoji; tapping outside or lowering the keyboard closes the sheet without calling it.
void ETPresentEmojiSheet(UIViewController *presenter, void (^onPick)(NSString *emoji));
// Puts a snapshot of the chat's message list over it while ChatKit moves it around for the keyboard changes.
void ETCoverTranscript(UIViewController *chat);
// Fades the snapshot out after delay (no-op without one).
void ETUncoverTranscript(NSTimeInterval delay, NSTimeInterval duration);
