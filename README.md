# Tapbacks18

Bring the Tapbacks feature from iOS 18+ down to iOS 15 / 16 / 17, plus a few privacy switches for Messages.

## Status
| | iOS 17.1.1 | iOS 16.3 |
|---|---|---|
| Send / change / remove an emoji tapback (text, photos, files) | verified | verified |
| Receive native emoji tapbacks (iOS 16/17 devices with the tweak, iOS 18+ with the setting on) | verified | verified |
| Emoji drawn in the tapback platter, smiley picker button, ✕ remove badge | verified | verified |
| Plain-text fallback from iOS 18+ ("Reacted 🔥 to “…”") | verified | verified |
| Group chats (send/receive, one circle per person like iOS 18) | verified |  verified |
| Privacy: Hide Read / Typing, Keep Unsent messages, per conversation settings | tested | tested |
| Privacy: Hide Delivered | works only for this device (see Privacy) | works only for this device (see Privacy) |

## Features
- A round smiley button beside the six classic tapbacks opens the emoji keyboard; the picked emoji is sent as a tapback.
- You can even drop any emoji into the message of someone using iOS 18+ who is not jailbroken 👀
- Emoji from others show up in the Tapback bubble, including from iOS 18+ non jailbroken devices.
- Between devices that all have Tapbacks18, the emoji lands on the exact message, photos and files included.
- The six classic tapbacks are drawn in the iOS 18 look: colored in the picker, white (heart stays pink) on a message's platter (Settings → Tapbacks18 → Colored Tapbacks).
- Compatible with EmojiPort.
- Experimental “Native emoji tapbacks” (see below).
- Privacy switches (see below): Hide Read, Hide Delivered, Hide Typing, Keep Unsent messages, each for all chats or for one conversation.

### Native emoji tapbacks
iOS 18+ sends the native emoji tapback (`amt` 2006/3006 + `ame` + `amk` = exact target) only to devices whose IDS
registration advertises `supports-stick-moji-backs`; others get a plain-text fallback with no target GUID for
photos, videos and attachments.
- **Turn it on** only if you want emoji from iOS 18+ devices without Tapbacks18 to show on the exact photo or file. You do
  **not** need it for text messages, or between devices that all have Tapbacks18.
- `Tapbacks18IDS` (identityservicesd) adds the capability to the iMessage client data. It applies only after iMessage
  registers again: toggle iMessage off and on (Settings → Messages → iMessage) after turning it on **or off**. This changes
  the registration data sent to Apple. It has been tested on the developer's own devices without any sign of being
  flagged, but use it at your own risk.
- Before uninstalling Tapbacks18, turn it off and toggle iMessage again; otherwise iOS 18+ keeps sending emoji tapbacks
  that this device cannot show.

### Privacy
- **Hide Read status**: you still see other people's Read
- **Hide Delivered status**: the delivery receipts of this device are not sent. It only works on devices with Tapbacks18:
  the sender still sees Delivered when any other Apple device of yours (Mac, iPad) receives the message.
- **Hide Typing indicator**
- **Keep Unsent messages**: when the sender unsends a message (iOS 16+), the message stays. Edits still go through. The kept
  message is tagged "↩︎ Unsend Prevented ✋" next to the bubble in Messages.
- **Per conversation**: open a chat in Messages, tap the Avatar → **Tapbacks18 Privacy**. Settings here override the general settings in Settings → Tapbacks18 → Privacy.

## Known limitations
- Hide Delivered cannot hide the "Delivered" that other Apple devices of yours send. Hide Read, Hide Typing and Keep
  Unsend work from imagent, so they apply even while Messages is closed.
- Sticker tapbacks from iOS 18 (`amt` 2007/3007) become a plain-text message ("Reacted with a sticker").
- If the tweak is not loaded (e.g. reboot into jailed mode), emoji tapbacks show as hearts.
- iOS 16/17 devices without the tweak may not display `amt` 2006 at all.
- The pinned-conversation tapback bubble (`CKPinnedConversationTapbackBubble`) does not show emoji.
- Group circles: classic tapbacks in the extra circles are drawn with SF Symbols (not ChatKit's own glyphs); at most 4
  circles are shown; long-press on an extra circle and sent-message platters (circles to the right) are not fully tested.

## To do

~~- iOS 15 support.~~

~~- Group chat support.~~

~~- Show who reacted with which emoji.~~

- Emoji button as a 7th slot inside the tapback bar, like iOS 18. For now it sits beside the bar, or on its own row
  above it when the bar takes the whole width (Display Zoom).

## How it works

<details>
<summary>Show / hide details</summary>

Emoji tapbacks are stored locally as classic hearts (`associatedMessageType` 2000 add / 3000 remove) whose body is iOS 18's
plain-text form ("Reacted 🔥 to “…”"). The emoji is read back by parsing that body; nothing goes
into `messageSummaryInfo` (a `tbr` key makes iOS 17 IMCore build no `IMTapback` and ChatKit reloads, i.e. blinks, those
cells). On the wire they use iOS 18's native format: `amt` 2006 / 3006 + `ame` = the emoji.

Sources are in `Source/`; three dylibs:
- **`Tapbacks18Daemon` (imagent, IMDPersistenceAgent)** — `IMAgentHook.x`, `IMPrivacyHook.xm`
  - Notifications (IMDPersistenceAgent): `-[IMDNotificationsController _populateBodyForNotificationContent:messageDictionary:]` replaces the
    "Loved …" banner body with the stored "Reacted 🔥 to “…”" text.
  - Incoming native tapbacks: `-[IMDiMessageIDSDelegate service:account:incomingTopLevelMessage:…]` rewrites the decrypted
    payload (gunzip → bplist → `amt` 2006/3006 → 2000/3000 on the same `amk` → gzip) before BlastDoor, which would drop
    types iOS 17 does not know (`ETNativeTapback.m`). `MessagePushHandler` and `MessageServiceSession handler:incomingMessage:`
    only see the message after that, so they do not convert (MessagePushHandler only dumps the payload in Debug).
  - Incoming plain-text tapbacks: the after-BlastDoor hook on `MessageServiceSession` (variants for 17 and 16) finds the
    target in the same chat (200 newest items via `itemsWithHandles:` / `itemsWithRoomNames:`) and replaces the item with an
    `IMAssociatedMessageItem` (`ETTapbackInterpreter.m`, `ETTapbackParser.m`). No target found → the text is kept.
  - Outgoing: the builders `_sendMessage:` runs on the message dictionary (`_appendMyNicknameToMessageDictionary:…`,
    `appendChatRelatedPropertiesToMessageDictionary:…`, `_setReplyToGUID…`, `IMDChat addGroupContext…`) rewrite an
    emoji tapback to `amt` 2006/3006 + `ame` (`ETMakeNativeTapbackInPlace`, idempotent).
  - Privacy (`IMPrivacyHook.xm`): `MessageServiceSession` read receipt, delivery receipt, certified delivery receipt and
    typing sends return early when the switch applies; an incoming unsend (`IMEditMessageCommandProcessingPipelineComponent`,
    editType 2) gets a random message GUID so the pipeline finds nothing to wipe, and is remembered in `UnsendMarks.plist`
    (`ETUnsendMarks.m`). Per conversation overrides (`ETChatPrefs.m`) are looked up by chat identifier (read receipt, typing),
    by message GUID through a map filled when the message leaves BlastDoor, since receipts go out before it is stored
    (delivery), or by the GUID's chat in the database (unsend).
  - `ChatDebugHook.xm` only logs, in Debug mode, what identifies the conversation at each hook.
  - Hooks are installed once `iMessage.imservice` has loaded (`NSBundleDidLoadNotification`).
- **`Tapbacks18UI` (ChatKit, MobileSMS and processes that load ChatKit)**
  - `TapbackUI.x`: group circles (`ETReactionsForAggregate` keeps the latest tapback per person; extra circles are subviews of
    the platter, `stackCount` is forced to 1, the blue gradient layer is hidden when the newest tapback is not mine, touches on
    the circles are routed to the platter in `pointInside:` and the cell's `hitTest:`; the "who reacted" panel
    `CKGroupAcknowledgmentVotingViewController` gets its heart tally split per emoji in `_setupTallies`, with the emoji drawn
    in `_CKAcknowledgmentVoteCountView` / `CKAcknowledgmentIconCollectionReusableView` and in the entry animator); draws the emoji in `CKAcknowledgmentBalloonView` / `CKAggregateAcknowledgmentBalloonView` (a `UILabel`
    over a hidden heart glyph, frame remembered per platter size so reloads do not blink).
  - `TapbackSend.x`: the smiley button and ✕ badge beside `CKMessageAcknowledgmentPickerBarView`; the picked emoji goes through
    Apple's heart path (`-[CKChatController sendMessageAcknowledgment:chatItem:previewController:]`) and
    `+[IMMessage instantMessageWithAssociatedMessageContent:…]` swaps the content for the plain-text form. The picker is
    closed first: the transcript's context menu for a long press, or `CKFullScreenBalloonViewController` (own
    `CKPresentationControllerWindow`) when an existing tapback was tapped.
  - `ETEmojiSheet.m`: a sheet whose invisible field opens the system keyboard on the emoji input mode.
  - `UnsendBadgeUI.x`: the "↩︎ Đã thu hồi" tag beside a kept message. `ChatPrivacyUI.x` / `ETChatPrivacyPage.m`: the "Tapbacks18
    Privacy" row in `CKDetailsController` and its page (also used by Settings). `ChatDebugUI.x` only logs, in Debug mode.
- **`Tapbacks18IDS` (identityservicesd)** — `IDSHook.x` adds `supports-stick-moji-backs` to the iMessage client data while the
  native setting is on (`-[IDSClientDataResult setClientDatasByServiceType:]`, and on iOS 17
  `+[IDSClientDataGenerator _createClientDatasForServiceTypes:…]`).

Shared: `ETUtil`, `ETLog` (log + payload dump), `ETSettings`, `ETGzip`, `ETChatPrefs`. `prefs/` is the Settings bundle.

More background and the reverse-engineering notes are in `RESEARCH.md`.

### Fallback formats
`Generated/Formats.plist` holds iOS 18's localized "Reacted %@ to “%@”" / "Removed %@ from “%@”" formats for all 45
languages of the iOS 18.0 loctable; `Generated/ETFormats.h` is the same data compiled into the tweak (imagent's sandbox
blocks file access). The parser compiles the patterns in the background at startup and skips a pattern unless the text
contains one of its literal words. Regenerate with (3rd argument `all` or a list such as `en,vi,fr`):
```
python3 tools/gen_formats.py <iOS 18 IMSharedUtilities.loctable> Generated all
```

</details>

## Logs and Debug
Logs are in Console.app (filter `[Tapbacks18Log]`). For bug reports, turn on **Settings → Tapbacks18 → Debug**, reproduce the
problem, then tap **Copy debug log**. Logs are kept on the device (128 KB per process), and message text and phone
numbers/emails are replaced by their length. Removing the package deletes the logs and the list of unsend messages.

## License
© 2026 Qn (Đạt Nguyễn). [GNU GPLv3](LICENSE)
