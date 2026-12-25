# Trail Mix for iPhone

A native iPhone companion to [Trail Mix](https://github.com/lostintangent/trail-mix), the mail client you host yourself. Built in SwiftUI for iOS 27.2 and later, including iPhone Duo.

This development build uses two sample accounts from Trail Mix’s demo provider. Search both inboxes, open a thread, preview a photo or PDF, and start a reply. Tap Edit to select multiple conversations and move them to Trash. In Trash, use Edit to restore them to their previous mailboxes. Drafts stay on this iPhone, even if the app closes while you type. Other sample changes, including flags, archive and trash, reset on launch.

Personal sign-in and sending are still to come. The sample makes no network requests.

## Run

Open `TrailMix.xcworkspace` in Xcode 27.3, choose the TrailMix scheme and select an iPhone simulator. No server or credentials are needed.

Run `swift test` to check the Mailroom types, inbox and draft store. Use Product → Test in Xcode for the iPhone flows, including terminating and relaunching the app mid-reply. See [AGENTS.md](AGENTS.md) for project conventions and mail safety.

## Test with a demo Mailroom

The Swift package can talk to Trail Mix’s [native API](https://github.com/lostintangent/trail-mix/blob/main/src/features/mailroom/client/contract.ts). The installed app still opens its bundled sample. Regular tests run offline.

With a separate Trail Mix development server running on localhost and `DEMO_MAILBOX` enabled, run `TRAIL_MIX_DEMO=5732 swift test` with its port. Both accounts must use the demo provider. The tests repeat a save and a Send, undo twice, then check a separate simulated delivery to the same account. They move only the two copies of that test message to Trash and restore them.

For a single check on the rate-limited public demo, use `TRAIL_MIX_DEMO=public swift test --filter readsMailAndReplays`. It opens a new visitor session, exercises the Outbox and cancels the send. No mail leaves the demo.
