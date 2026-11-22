# Research notes

Dyld shared caches compared: iOS 17.1.1 (21B91) vs iOS 18.0 (22A3354).

## iOS 17.1.1 already has
- `IMTapback` base class with `representation`, `isValidRepresentation:`, `serializedTapbackString`,
  `tapbackWithAssociatedMessageType:representation:usePlaceholderEmojiIfNeeded:`.
- Only one subclass: `IMClassicTapback` (heart / thumbs up / down / haha / !! / ?).
- Emoji stickers placed on bubbles: `IMEmojiSticker`, `IMEmojiStickerChatItem`, `CKEmojiStickerTranscriptCell`.
- Picker is the old `CKMessageAcknowledgmentPickerBar` path (`CKFullScreenBalloonViewController`).

## iOS 18.0 adds
- `IMEmojiTapback : IMTapback` with `initWithEmoji:isRemoved:`, `associatedMessageEmoji`,
  `messageForChat:messageGUID:messagePartRange:messageSummaryInfo:threadIdentifier:`.
- `IMStickerTapback : IMTapback`.
- `associatedMessageEmoji` (NSString) on `IMItem`, `IMMessage`, `IMAssociatedMessageItem`, `IMSPIMessage`,
  and new initializers carrying it in IMCore / IMSharedUtilities / IMDaemonCore.
- `+[IMMessage instantMessageWithAssociatedMessageContent:associatedMessageGUID:associatedMessageType:associatedMessageRange:associatedMessageEmoji:messageSummaryInfo:threadIdentifier:]`.
- `-[IMFeatureFlags isEmojiTapbacksEnabled]`.
- New Swift picker UI in ChatKit (`CKTapbackPickerViewController`, `TapbackPickerInputController`,
  `CKTapbackEmojiView`, `TapbackEmojiKeyboardGlyphView`, ...).

## iOS 17.1.1 lacks
- No `associatedMessageEmoji` string anywhere in the cache: model, daemon (IMDaemonCore) and
  persistence (IMDPersistence / chat.db) all drop the field.

## iMessage payload keys
- iOS 17.1.1: `iMessage.imservice` lives inside the DSC (no file on disk). Associated-message keys in it:
  `amk` (target GUID), `amt` (type), `amrlc` / `amrln` (range location / length), `amf`.
- iOS 18.0: `iMessage.imservice` is NOT in the DSC any more (only FaceTime.imservice is), and `amrlc` is
  absent from the cache, so the plugin moved back to the filesystem image. Emoji key unknown (guess: `ame`).
- iOS 17 has a `BlastDoor` image that also references associated-message fields: incoming payloads are
  parsed there, so an unknown emoji key may be dropped before imagent sees it.

## On-device test 1 (2026-10-21, iOS 18 sender → iOS 17.1.1 receiver)
- Classic ❤️: normal tapback payload: `amk` = "p:0/<target GUID>", `amt` = 2000, `amrlc`/`amrln`,
  `msi` = bplist { `amc`, `ams` = quoted text }, `t` = localized fallback ("Đã yêu thích “Ok”"),
  plus `arc` / `are` (unknown). BlastDoor → `IMAssociatedMessageItem` type 2000. Works as today.
- Emoji 🔥: iOS 18 sends a PLAIN TEXT message (`c` = 100, no `amk`/`amt`), `t` = "Đã tương tác 🔥 cho “Ok”".
  No target GUID at all, only the quoted text. → `IMMessageItem`, shows as a normal bubble.
- So the sender downgrades per recipient. Capability check: IDS client-data key
  `supports-emoji-tapbacks` exists in iOS 18 IDSFoundation, absent in iOS 17.1.1
  (17 only has `supports-emoji-stickers`, `supports-sticker-editing`; 18 also has `supports-emoji-images`).
- Hook 2 (`handler:incomingMessage:originalEncryptionType:…`) never fired; hooks 1 and 3 did.

## IDS capability plumbing (iOS 17.1.1)
- Constant `_IDSRegistrationPropertySupportsEmojiStickers` (IDSFoundation) is referenced only by
  `IDSEndpointCapabilities` (`+allowedCapabilities`, `-initWithCapabilitiesMap:`, `-valueForCapability:`,
  `-debugDescription`). That class parses REMOTE peers' capabilities from query results; it is not the
  builder of our own registration client data.
- iOS 18 adds `_IDSRegistrationPropertySupportsEmojiTapbacks` and `_IDSRegistrationPropertySupportsEmojiImages`.
- Our own client data is built in the `identityservicesd` daemon, which is NOT in the DSC
  (no IDSDaemonCore-style framework). Need the binary from the device (the identityservicesd app inside IDS.framework).

## Own client data builder (identityservicesd 17.1.1, UUID D92DEA01-5B9C-399B-ACA6-62B4A88F0FC0)
- `+[IDSClientDataGenerator _createClientDatasForServiceTypes:withAppleIDRegistrationsForServiceTypes:ktRegDataByServiceType:publicIdentityData:publicIdentityError:keyStore:isPresenceCapable:]`
  Returns an NSMutableDictionary { serviceType → client data (mutable CFDictionary) }.
- For `IDSIsiMessageRegistrationServiceType(serviceType)` it sets a hard-coded list of `kCFBooleanTrue` keys,
  including `supports-stickers-v1`, `supports-emoji-stickers`, `supports-sticker-editing`.
- Single caller, inside `+[IDSClientDataGenerator clientDatasForRegistrations:keyStore:keyTransparencyVerifier:]`.
- Hook plan: %orig, then for every inner dict that contains `supports-emoji-stickers`
  (= iMessage), add `supports-emoji-tapbacks` = YES.

## identityservicesd 16.3 (UUID FA4EA680-B1B0-33E6-8027-325A60115BEF)
- No `_createClientDatasForServiceTypes:…`. Client data is built inline in the presence-capability completion
  block of `+clientDatasForRegistrations:keyStore:keyTransparencyVerifier:`, then
  `[[IDSClientDataResult alloc] init]` + `setClientDatasByServiceType:` (also exists on 17).
- iOS 16 capability strings are short: StickersV1 = `supports-st-v1`, AcknowledgementsV1 = `supports-ack-v1`;
  no `supports-emoji-stickers`.
- iMessage plugin 16.3: `MessagePushHandler service:account:incomingTopLevelMessage:fromID:messageContext:` same as 17;
  `_blastDoorProcessingWithIMMessageItem:` has an extra `isEncrypted:` and no `idsService:`.

## On-device test 4 (iOS 16.3, 2026-10-22): native emoji tapbacks
- `supports-stick-moji-backs` added to the iMessage client data on re-registration. The iOS 18 sender kept sending
  the plain-text fallback until it was reset; after that it sent `amt` 2006 + `ame` + `amk = p:0/<exact image>`.
- No `[Native]` line: `-[MessageServiceSession handler:incomingMessage:…]` (present on 16.3) did
  not convert it, BlastDoor dropped `amk`/`amt` and the plain-text interpreter picked the newest image (wrong one).
  16.3's method logs "Decrypted data %@ isEncrypted? %@" / "…has no data, ignoring": its message argument is likely
  still the encoded payload. Fix: convert `IDSIncomingMessageDecryptedData` (gzip + bplist) in the top-level hook.
- Test 5: `[Native] … → 2000` in `-[MessagePushHandler service:account:incomingTopLevelMessage:…]`, but BlastDoor still
  produced a plain item, and `handler:incomingMessage:` was never called. Reason: IMDaemonCore has its own IDS
  delegate, `IMDiMessageIDSDelegate` (also on 17.1.1, same selector), which gets the same
  top-level message and runs `IMDiMessageIncomingMessageHandler handleMessageWithPipeline:…` (BlastDoor +
  IM*PipelineComponent). MessagePushHandler only handles commands where `+[IMBlastdoor _commandReadyForBlastdoor:]`
  is NO ("Processing in MessagePushHandler becuase BlastDoor is not enabled for this message yet").
  Fix: same conversion hooked on `IMDiMessageIDSDelegate`.
- Test 6 (same build + IMDiMessageIDSDelegate hook): works. Add/remove (2006/3006) on two adjacent images and on an
  audio message land on the exact `amk` target; after BlastDoor the item is `IMAssociatedMessageItem` 2000/3000.
  `[Native] incoming …` logs twice per tapback (once per IDS delegate); harmless.

## iOS 18 sender-side hints
- `supports-emoji-tapbacks` is only referenced as a string in IDSFoundation inside the 18.0 DSC; the actual
  check lives in iMessage.imservice (outside the DSC on 18).
- iOS 18 BlastDoor has `BlastDoorEmojiTapBack` / `BlastDoorBasicEmojiTapback` with fields
  `associatedMessageEmoji` and `participantDestinationIdentifiers`. A per-message destination list suggests the
  sender splits by device (real tapback to capable devices, text fallback to others). Unverified.

## On-device test 2 (iOS 16.3 receiver, same number as the iOS 17 one)
- 🔥 still arrived as plain text; no identityservicesd log lines captured, so the IDS hook may not have run.
- imagent's sandbox denied writing to its Caches folder in that build → file logging removed (later builds log into a folder both imagent and Messages can write).

## On-device test 3 (iOS 16.3)
- identityservicesd: `hooked -[IDSClientDataResult setClientDatasByServiceType:]` OK.
- Toggling iMessage off/on (and waiting for activation) re-registers: setter ran with services
  (iMessage, FaceTime, Calling, Multiway, alloy.*), `supports-emoji-tapbacks` added to iMessage only.
- Fallback for forcing it if ever needed: `-[IDSDAccount reregister]` exists on 16.3 and 17.1.1
  (`+[IDSDAccountController sharedInstance]`, `-enabledAccounts`, `-[IDSDAccount service].identifier` = com.apple.madrid).

## iOS 18.0 sender side (iMessage.imservice + identityservicesd extracted from 22A3354 FS)
- Nobody on the sender side reads the capability: `_IDSRegistrationPropertySupportsEmojiTapbacks` is only used
  inside IDSFoundation's `IDSEndpointCapabilities` (allowedCapabilities / initWithCapabilitiesMap: /
  valueForCapability: / debugDescription). No `supportsEmojiTapbacks` getter exists; the string
  "supports-emoji-tapbacks" appears nowhere else in the 18.0 DSC, iMessage.imservice or identityservicesd.
  iMessage.imservice imports 27 IDSRegistrationProperty constants (incl. EmojiStickers) but not EmojiTapbacks.
  (Not checked: binaries outside the DSC other than those two, e.g. MobileSMS.)
- → Spoofing `supports-emoji-tapbacks` (`Source/IDSHook.x`) has no effect on 18.0 senders, matching the tests.
  (Correct, but the wrong key: see "iOS 18.6.2 sender side" below.)

## iOS 18.6.2 sender side (22G100): the real gate
- `-[MessageDeliveryController _computeRegPropertiesForNewFeatures:currentRegProperties:currentInterestingProp:]`
  adds the required reg property `supports-stick-moji-backs` (`_IDSRegistrationPropertySupportsStickMojiBacks`,
  IDSFoundation) for `amt` 2006 / 3006 (emoji) and 2007 / 3007 (sticker tapbacks). IDS only delivers the native
  message to destinations advertising it.
- The send completion block ("Couldn't send new features to these destinations: %@, [%lu] times we're in fallback")
  resends a backward-compatible message to the rest when server bag `backwards-compat-enabled-etap` is on: that is
  the plain-text tapback iOS 17 receives (no `amk`, confirmed in raw pre-BlastDoor payloads).
- `messageDictionaryWithMessageItem:…` just serializes `amk`/`amt`/`amrlc`/`amrln`/`ame`/`msi`/`t`.
- identityservicesd 18.6.2 imports both `SupportsEmojiTapbacks` and `SupportsStickMojiBacks`; neither string exists in
  the iOS 17.3 DSC. iOS 18 `IDSEndpointCapabilities +allowedCapabilities` includes `supports-stick-moji-backs`, so a
  value in an iOS 17 device's client data is visible to iOS 18 senders.
- The three other constants the 18.6.2 plugin imports that iOS 17 lacks are unrelated: SendLaterMessages
  (scheduled send), SenderKey (`_relayLegacySatelliteMessage:`), Stewie (`_numberOfOffGridCapableDevicesForDestination:`).
- Implemented as the experimental setting (`Source/IDSHook.x` + `ETConvertIncomingNativeTapback` before BlastDoor).
- iOS 18 IMDaemonCore ships `IMDPlainTextTapbackInterpreter -interpretMessageItem:inChat:` and
  `IMDaemonCore.PlainTextEmojiTapbackParser` (MatchingInfo): Apple itself turns plain-text fallback
  ("Reacted 🔥 to “X”") back into tapbacks on receive.
- iOS 17 already renders emoji stickers on bubbles (`IMEmojiSticker`, `CKEmojiStickerTranscriptCell`),
  a possible display path for received emoji tapbacks.

## Plain-text fallback formats (phase 1)
- Source: iOS 18.0 `IMSharedUtilities.framework/IMSharedUtilities.loctable` (46 tables, 45 languages + LocProvenance).
- Keys: `Reacted %@ to "%@"` (text target; vi = `Đã tương tác %@ cho “%@”`, matches the device log),
  `Reacted %@ to an image|an attachment|a movie|an audio message|a contact|a location|an event|a Wallet pass|a Wallet order`,
  and the same set as `Removed %@ from …`. Sticker variants (`Reacted with a sticker to …`) are out of scope.
- Positional placeholders (quote before emoji) in hi, ja, kk, ko, tr, zh_CN, zh_HK, zh_TW.
- Some formats contain extra spaces or U+200C around placeholders (ja `“ %2$@ ”`, ar `‌%@‌`): matching must be lenient.
- Generated by `tools/gen_formats.py` → `Generated/Formats.plist` + `Generated/ETFormats.h` (compiled in).
  Currently limited to `en` and `vi` (en_AU/en_GB/en_IN are identical to en); `all` restores every language.
- Regex construction simulated in Python over all formats: 10800/10800 round-trips (emoji incl. ZWJ/keycap,
  quotes with inner quotes). Only cross-language ambiguity: pt_PT "Reagiu com “🔥” a …" also matches a format
  capturing "“🔥”", which the single-grapheme emoji check rejects.

## Message lookup in imagent
- iOS 17.1.1: `-[IMDMessageStore messagesInChat:earliestDate:limit:]` (absent on 16.3).
- iOS 16.3 + 17.1.1: `-[IMDMessageStore itemsWithHandles:onServices:limit:]`, `itemsWithRoomNames:onServices:limit:`;
  `IMDChat` has `guid`, `chatIdentifier`, `roomName`, `serviceName`, `style` ('+' group, '-' 1:1).

## Plan for receiving
1. Advertise `supports-emoji-tapbacks` in iOS 17 IDS registration (identityservicesd / IDSFoundation).
2. iOS 18 should then send real emoji tapbacks (expected `amt` 2006 + emoji key, to be logged).
3. BlastDoor 17 may reject unknown `amt`, so rewrite the raw payload in imagent before BlastDoor
   and keep the emoji ourselves.
Risk: advertising the capability before 3 works can make incoming emoji tapbacks disappear.

## Privacy switches (iOS 15-17, imagent)
Everything runs in imagent (`iMessage.imservice`, `MessageServiceSession` and the IMDaemonCore pipeline), so it works while
Messages is closed. Verified on iOS 16.3 and 17.1.1; the iOS 15 selectors come from the 15.0 headers only.
- **Read receipt**: `-[MessageServiceSession sendReadReceiptForMessage:toChatID:identifier:style:]`. Dropping the call is
  enough. The system "Send Read Receipts" switch of a chat (`__ck_sendReadReceipts`) is bidirectional: turning it off also
  hides the other person's Read from you, so a tweak switch is the only way to stop sending without losing theirs.
- **Delivered**: `sendDeliveryReceiptForMessageID:toID:deliveryContext:needsDeliveryReceipt:callerID:account:` and
  `_sendCertifiedDeliveryReceiptIfPossible:messageContext:guid:messageWasStored:needsDeliveryReceipt:failureReason:`
  (the iOS 15 variant has no `failureReason:`). Returning YES from the second makes the caller think it was sent. The
  sender shows "Delivered" as soon as ANY device on the recipient's Apple ID confirms, so other devices (Mac, iPad) keep
  sending theirs: the switch only silences this device. A possible transport-level IDS ack was not investigated.
- **Typing**: three `sendMessage:` variants (`toChat:`, `toChat:…account:`, `toChatID:identifier:`) where
  `isTypingOrCancelTypingMessage` is true.
- **Unsend** (iOS 16+): `IMEditMessageCommandProcessingPipelineComponent runIndividuallyWithInput:` receives one command
  for edit (editType 1) and unsend (editType 2); an unsend carries no `editedMessagePartBody`. The message is found by
  `editedMessageGUID`, so replacing that ivar with a random UUID makes the pipeline resolve nothing and nothing is wiped
  (edits are untouched). `IMDMessageStore storeEditedMessage:…` is never reached for a blocked unsend. The kept message
  is remembered in a plist (GUID + part index) that Messages reads to draw the "unsend" tag.
- Built-in flags exist (`ignoreEditMessageCommands`, `ignoreReadReceipts`) but they are not a per-feature switch.

### Which conversation does a hook call belong to?
Needed for per-conversation overrides; identifiers were compared through short hashed tags in the debug logs.
- Read receipt: `identifier:` is the chat identifier (`toChatID:` is nil); it equals ChatKit's `chat.chatIdentifier`, for
  1:1 chats and groups.
- Typing: `identifier:` (toChatID variant) or the `IMDChat` (toChat variants), same identifier.
- Unsend: `-chatForMessageGUID:` on `IMDMessageStore.sharedInstance` with the edited GUID (the message is stored).
- Delivered is the hard one: the first certified delivery receipt and the delivery receipt of a message go out BEFORE the
  message is in the database (the chat lookup returns nil), and the delivery receipt only carries the sender token. Solved
  by remembering GUID → chat identifier when the message leaves BlastDoor (`_blastDoorProcessingWithIMMessageItem:chat:…`
  already receives a resolved `chat`, before the first receipt); it hit in every test, 1:1 and group. The
  `IDSMessageContext` passed to the receipt also has `originalGUID`, a second key into the same map.

### Messages side (ChatKit)
- `CKDetailsController` (the "i" screen) is a table with a fixed list of sections, most of them empty for a given chat (12
  on iOS 16.3). Hide Alerts / Send Read Receipts / Share Focus Status are `CKDetailsChatOptionsCell` rows of one section.
  A row can be added in the nearest empty section above it by hooking the controller's own data source methods; the
  section is found at run time from the visible cells, none is hard-coded. Methods that `UITableView` calls while it
  computes its row data (e.g. the footer height) must not call back into `-[UITableView numberOfRowsInSection:]` (endless
  recursion, crashed on iOS 17): ask the controller instead.
- `CKTranscriptBalloonCell` can draw the "unsend" tag next to the bubble.
- In the Settings bundle, `PSListItemsController` with ad hoc specifiers crashed in `prepareSpecifiersMetadata`, and a
  `PSLinkCell` without a detail class is not tappable. The per-conversation page is a plain `UITableViewController` shared
  by Messages and Settings, hosted by a `PSListController` page.

## Open questions
- Wire key for the emoji in the iMessage payload (iOS 18 `iMessage.imservice`, filesystem image only).
- `associatedMessageType` value used by `IMEmojiTapback` (likely 2006 / 3006, unverified).
- What iOS 17 stores today when an iOS 18 user sends an emoji tapback (plain text fallback? type?).
