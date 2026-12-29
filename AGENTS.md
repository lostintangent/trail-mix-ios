# Trail Mix for iPhone

Design for standard iPhones and both postures of iPhone Duo. Keep selection and the active composer above the adaptive navigation columns. Use Duo as the main test device and spot-check the common paths on a standard iPhone. Prefer system navigation, controls, materials, typography, gestures and accessibility. Use account stamps on avatars only when the view spans multiple accounts. Unread dots are independent. Reserve the airmail stripe for a message leaving the mailbox.

## Mail safety

- The contract comes from [Trail Mix’s main branch](https://github.com/lostintangent/trail-mix/tree/main/src/features/mailroom/client). Read its AGENTS.md and the mail vocabulary under `src/features/mail/core`. Bring contract questions to the Trail Mix lead. Never edit that repository here.
- Keep the Access callback `mx.trl.trailmix:/oauth/callback` fixed across releases. Operators allow that exact URI. Reuse the public client ID per deployment origin and issuer. Bump the registration cache version when the metadata changes. During interactive sign-in, if authorization or code exchange returns `invalid_client` or `unauthorized_client`, forget only that registration and retry once with a new registration, state and PKCE verifier. Never register during background refresh. Keep the grant in the device-only Keychain.
- Only the member’s Mailroom talks to mail servers. Queries give snapshots. A hint says what to refetch. Refetch visible snapshots on every socket open.
- Show the scope picker as soon as Search opens. Default to the selected mailbox and account, starting in All Mail from the unified Inbox. Keep the query when switching scopes. Require each search page to echo the requested `within` before displaying it. Merge role folders by descending date and conversation ID, up to 1,000 search results. Highlight word prefixes in subjects and previews using the web reader’s search rules.
- Use the latest verified folder totals for the Home Screen badge. Sum unread messages across all Inbox roles independently of the visible list and filter. Never publish a count from the saved page. Clear it on expiration and sign-out.
- Identify mail by account, folder path, UIDVALIDITY and UID. Never infer folder roles from display names. Show the Junk role across accounts and per account, with Move to Inbox for misfiled conversations.
- Save edits on the phone as they happen. Close discards an empty or whitespace-only body without asking. Hide a deleted draft immediately. Move only its saved reference to Trash and retain its local text until the Mailroom accepts the move. Keep each member’s work isolated by deployment origin and Mailroom cache identity. Never drop work on expiration or a failed save. Send the last save and press in one request. Persist each save, Send or Undo before asking, keep its identifier through retries and honor the ten-second Undo window from the tap. No offline send queue.
- Recompute `waited` in milliseconds from the original tap on every Send attempt. Ask iOS for background time during handoff. Hide the draft from its list and count while sending. Undo can arrive before Send. If Undo is refused, reconcile using the original press. Refer to attachments already on the server by `{in, id}`.
- Use the last non-draft in the Mailroom’s oldest-first conversation for reader actions. Resolve ties from each new snapshot. Refetch open recipient suggestions on an `avatars` hint, even if the member hasn’t typed again.
- Test with sample or demo mail only. Never log message content, credentials, or session data. Treat message HTML and remote resources as untrusted.
- Cache only the latest unified Inbox page and its small avatar thumbnails in a separate disposable SwiftData store. Restore both into the live list using the saved grant’s origin and Mailroom identity. Make Edit, filtering, selection and navigation available on first display. Project gestures through MailStore immediately. Wait for identity confirmation before fetching bodies, downloading pictures, resuming drafts or sending changes. Undo during that wait cancels the pending move. On connection failure, roll back pending gestures and show the saved Inbox offline. Clear the page and pictures on sign-out or identity change. Restore the same page immediately on returning to the unified Inbox. Keep the server snapshot intact. MailStore projects accepted changes still awaiting the index, then pending gestures in order. Each change sets an explicit state. Replaying it must be idempotent, and refusing it removes just that change. Persist confirmed changes even when another folder is open, and refresh in the background. Apply the unread filter to loaded rows immediately while the Mailroom refreshes.
- Bundle the web reader with `Scripts/reader.sh` and check its sample messages in WebKit as described in the README. Keep mail in a sandboxed frame. Only Swift resolves document-local image handles. Block trackers silently, including after Load Images. Only Always Load from This Sender calls allowImages for the receiving account and sender. Let fixed tables reflow before scaling wide mail, without adding gutters to nested cells. Check that a long unbroken headline wraps without shrinking the message or pushing thumbnails offscreen. When refreshing the reader to 3640930b or later, export `markNarrow` alongside `frameDocument` and call `markNarrow(root, available)` on every fit before measuring the frame. Use the host width, including when resizing the same message. Style Unsubscribe like an attachment button. The Mailroom alone verifies one-click unsubscribe offers and posts them. Send only the message reference.

## Development

Use Xcode 27.3, Swift 6 and an iOS 27.2 minimum. If Command Line Tools are selected, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in your shell. Leave the system selection alone.

The root package follows GistPad. Shared modules in `Sources/Shared` do not import features. Features in `Sources/Features` own their UI and state. Match folder names to Swift modules and mirror them under `Tests`. Keep one representation for each operation. Use the Mailroom’s answers directly for server decisions such as matching, ranking and choosing avatar keys. Share the same action across swipes, menus and the reader, and the same recipient parser across completion and Send. Use Swift Testing for logic and XCUITest for the small set of flows that need the running app. Run `swift test` from the root.

The app opens the saved Mailroom or offers Sign In. Keep the demo provider on the test server and all fixture mail in test targets. Display the selected folder with just the account name or All Accounts below it. Keep native Edit on the left and use pull to refresh, including on empty lists. Use native SwiftUI toolbar items for every toolbar action. Put Mailboxes and Filter Unread in primary actions and the reader’s Reply and Forward buttons in the bottom bar. Let the system adapt to the available space. Swipe actions show icons only, with accessible labels. A full left swipe moves to Trash. Offer the same actions on long press. Apply moves and flags immediately, keep Edit responsive, and offer a floating glass Undo Delete button for three seconds. Opening a conversation marks it read immediately. Keep the reader available when the row leaves Unread. Refreshing or folding never issues a second read. Preserve action order for overlapping rows and reconcile with Mailroom snapshots. Keep Select All and Deselect All beside the title. Show the count of local drafts on Mailboxes and open Drafts from its menu. Keep the inbox list for conversations and bundles. Leave the account name out of the reader’s navigation bar. Keep the reader subject at headline size. In plain text and quotes, link explicit HTTP and HTTPS URLs as in the web reader’s PlainText.tsx. Keep the rest literal. Reuse the web reader’s color rules on sanitized HTML and honor the account’s light-paper senders. For To and Cc, show the Mailroom’s ranked suggestions in a scrollable glass list between the field and keyboard. Use only the avatar key the Mailroom returns, with initials as the fallback. Keep previously entered recipients intact. Show completed addresses as removable pills. With the software keyboard open, Next accepts the first suggestion or advances to the next visible field without dismissing the keyboard. Use native single-line fields for To, Cc and Subject. Return accepts the first open suggestion or advances to the next visible field.

The [test fixture](Tests/Features/MailboxTests/Fixtures/Mailbox.json) contains stories from the [demo provider](https://github.com/lostintangent/trail-mix/tree/a28daa2fea727a1ac4c3f939db8e166e2c7ad8c6/src/features/providers/demo). Never ship its mailbox or shift server dates. Start each UI suite with a fresh isolated local demo on port 5732. Run the phones one at a time when they share a Mailroom. One phone can move a conversation while the other opens it. Run connected package tests afterward or on a separate demo, since their deliveries change the Inbox.

## Build and verify

Open `TrailMix.xcworkspace`, which includes the root package and `TrailMix.xcodeproj`. Use `xcrun xcodeproj` for project changes. The app target in `Sources/App` owns its icon, signing and SwiftData container. `Tests/UI` uses a fresh on-disk store and Keychain entry for each test so a relaunch sees just that test’s edits.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
xcodebuild -workspace TrailMix.xcworkspace -scheme TrailMix \
  -destination "platform=iOS Simulator,id=$DUO_ID" \
  -derivedDataPath DerivedData -parallel-testing-enabled NO test
```

Run the UI suite on iPhone Duo in both appearances. Select the cover or open display in Device Hub before testing. Check that opening and folding the Duo keeps the conversation and the current reply. Changing a framebuffer’s power state does not change posture.

For toolbar changes, check repeated Search openings on the Duo cover on both iOS 27.2 and 27.3. Automatic title alignment differs between them. The native picker should stay centered over the field at its natural width and leave the accessibility tree when Search closes. Outside Search, keep the system mailbox title and account subtitle. Check that they scroll away and return before and after searching.

On a standard phone such as iPhone 18 Pro, reuse just the three happy paths for reading mail, completing recipients and undoing Send. Use the Duo build above. No separate iPhone Air suite or run is needed.

```sh
xcodebuild -workspace TrailMix.xcworkspace -scheme TrailMix \
  -destination "platform=iOS Simulator,id=$IPHONE_ID" \
  -derivedDataPath DerivedData -parallel-testing-enabled NO \
  -only-testing:TrailMixUITests/MailboxUITests/testSharedInbox \
  -only-testing:TrailMixUITests/MailboxUITests/testCompleteRecipients \
  -only-testing:TrailMixUITests/MailboxUITests/testUndoSendRestoresTheSameDraft \
  test-without-building
```

For a direct development install, use the same workspace and scheme with `-configuration Release -destination 'generic/platform=iOS' -derivedDataPath DerivedData -allowProvisioningUpdates build`. Install `DerivedData/Build/Products/Release-iphoneos/TrailMix.app` with `xcrun devicectl device install app --device "$DEVICE_ID"` and verify the bundle version on the paired device. Keep device identifiers and provisioning material out of source control.
