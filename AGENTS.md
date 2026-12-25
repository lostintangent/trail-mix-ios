# Trail Mix for iPhone

Keep this a native iPhone app. Prefer system navigation, controls, materials, typography, gestures and accessibility. Account stamps identify mailboxes. Reserve the airmail stripe for a message leaving the mailbox.

## Mail safety

- The contract comes from [Trail Mix’s main branch](https://github.com/lostintangent/trail-mix/tree/main/src/features/mailroom/client). Read its AGENTS.md and the mail vocabulary under `src/features/mail/core`. Bring contract questions to the Trail Mix lead. Never edit that repository here.
- Only the member’s Mailroom talks to mail servers. Queries give snapshots. A hint says what to refetch. Refetch visible snapshots on every socket open.
- Identify mail by account, folder path, UIDVALIDITY and UID. Never infer folder roles from display names.
- Save edits on the phone as they happen. Keep each member’s work isolated by deployment origin and Mailroom cache identity. Never drop work on expiration or a failed save. Keep the save or Send identifier through retries and honor the server’s Undo window. No offline send queue.
- Test with sample or demo mail only. Never log message content, credentials, or session data. Treat message HTML and remote resources as untrusted.

## Development

Use Xcode 27.3, Swift 6 and an iOS 27.2 minimum. If Command Line Tools are selected, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in your shell. Leave the system selection alone.

The root package follows GistPad. Shared modules in `Sources/Shared` do not import features. Features in `Sources/Features` own their UI and state. Match folder names to Swift modules and mirror them under `Tests`. Use Swift Testing for logic and XCUITest for the small set of flows that need the running app. Run `swift test` from the root.

The [sample mailbox](Sources/Features/Mailbox/Sample) uses the demo provider’s stories, illustrations and files at [a28daa2](https://github.com/lostintangent/trail-mix/tree/a28daa2fea727a1ac4c3f939db8e166e2c7ad8c6/src/features/providers/demo). Its threads hold the summary, messages newest first and corresponding text bodies. Only the sample shifts dates for display.
