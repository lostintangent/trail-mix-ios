# Trail Mix for iPhone

A native iPhone companion to [Trail Mix](https://github.com/lostintangent/trail-mix), the mail client you host yourself. Built in SwiftUI for iOS 27.2 and later, including iPhone Duo.

## Connect

Choose **Sign In** for the prefilled `trl.mx` server or enter the HTTPS address of another Trail Mix deployment. The server must enable [Managed OAuth](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/managed-oauth/) and allow the exact redirect URI `https://app.trl.mx/oauth/callback`. Every deployment uses this address to return to the app. Complete sign-in in the system browser sheet. The app stores the grant in this iPhone’s Keychain.

On relaunch the latest Inbox page appears with its saved sender pictures. You can filter, select mail and switch folders immediately. The app checks your sign-in in the background before fetching message bodies or sending changes. If you tap Undo Delete before that check finishes, the move never leaves your phone. If the connection fails, unsent changes roll back and the saved Inbox remains available for reading previews. Reconnect and tap **Try Again** to resume. When the grant expires, sign in again.

**Sign Out** removes the saved Inbox, sender pictures and grant from the phone and attempts to revoke the grant on the server. Your local drafts stay on this phone and reappear only when you sign in to the same Mailroom.

## Read and organize mail

When the Inbox first has unread mail, choose **Allow** in the iOS notifications prompt to show a Home Screen badge. Trail Mix requests only badges. The number counts unread messages across all Inboxes, even when a search or a single account is open. It updates as mail syncs while the app is open and when you return. New mail arriving while the app is closed won’t update it until then. To change this later, open **Settings → Notifications → Trail Mix → Badges**.

When you return to the unified Inbox, the last page appears immediately while new mail loads. Pending moves stay hidden, and Undo Delete restores the row. Pull down to reload the visible list. Switch accounts and folders from Mailboxes, filter unread mail, search, or open a repository bundle. In a combined mailbox the color on each avatar identifies the account. A blue dot to the left marks unread mail. Opening a conversation marks it read immediately. If you’re filtering for unread mail, the conversation stays open and leaves the list. Swipe right for read status and flags. Swipe left for Archive or Trash, or swipe all the way left to move a conversation to Trash. Long-press a conversation or bundle for the same actions. Changes appear immediately. After moving mail to Trash from the list or reader, tap **Undo Delete** within three seconds to put it back. Edit selects rows for a confirmed move to Trash. Restore moves them back to their source folders when known in this session, or to Inbox otherwise. On a personal deployment these actions change real mail.

Open **Mailboxes → Junk** to see spam across all accounts or just the selected account. Long-press a conversation and choose **Move to Inbox** if it landed there by mistake.

Search starts in the selected mailbox and account. The unified Inbox starts in **All Mail** so you can find archived conversations, too. Tap Search to choose between the mailbox and **All Mail** before you type. You can switch at any time without losing your words. Matching word beginnings appear in yellow in subjects and previews. Long previews shift to show the first match. If your server predates mailbox search, choose **All Mail** to search everywhere.

The reader shows plain text and uses the web app’s HTML sanitizer and layout styles. On a phone, text in flexible tables wraps to keep receipt details in view. Long unbroken headlines wrap without shrinking the rest of the message. The reader scales tables with fixed columns to keep amounts together. For mail that still runs wide at half size, you can scroll sideways. You can tap HTTP and HTTPS links in plain text, including quoted replies. In Dark Mode it uses the web reader’s color rules for light backgrounds and text, preserving photos, strong colors and senders you’ve chosen to keep on light paper. It loads embedded images from the message. Tap **Load Images** to see pictures in this message only. To remember the sender across devices, tap the arrow beside **Load Images** and choose **Always Load from This Sender**. That choice applies only to the account that received the message. The app fetches those images through the deployment’s proxy. The reader silently blocks tracking pixels, even when you allow remote images. **Unsubscribe** appears when the Mailroom verifies a one-click offer. Tapping it asks the Mailroom to leave that list. Sender pictures use Mailroom avatar keys and fall back to initials.

A paperclip beside the date marks each message with attached files, even when the reply is collapsed. Expand the reply and tap a filename. Trail Mix asks iOS Quick Look to preview it, including CSV files, photos, PDFs and office documents. If Quick Look can’t preview the file, you can save it to Files. Inline pictures such as signature logos stay in the message and don’t get separate buttons.

## Write and send

When iOS opens an email link in Trail Mix, review the recipients, subject and message before you send. If you’re already writing, you can keep working or open the new message and leave the first one in Drafts. Trail Mix rejects links that include Bcc recipients.

Choose **Compose**, **Reply**, **Forward** or **Mailboxes → Drafts**. Forward keeps the original message, including its inline images, below your note. Tap the **paperclip** and choose **Photo Library** for photos and videos or **Attach Files** for documents. You can select several at a time. A message can have up to 100 attachments, with up to 25 MB of new files per save or send. Swipe across the files below the message to review their names and sizes. Tap the × on a file to leave it out.

Start typing a name or email in To or Cc. Tap a suggestion or press Return to accept the first one. Each completed recipient appears as a pill. Tap its × to remove it, or press Delete in an empty field to remove the last pill. When no suggestions are showing, Next or Return moves to the next visible field and keeps the keyboard open. You can also enter addresses separated by commas. Suggestions come from the same Mailroom history as the web app and show a picture when the Mailroom supplies one.

Every edit stays on this iPhone, isolated by deployment and Mailroom. If you’ve written text or added a file, **Close** offers **Save Draft** and **Delete Draft**. Otherwise, **Close** discards the draft even with a subject or recipients. **Save Draft** closes the composer and updates the draft count immediately. You can reopen and edit the draft while it syncs to the account’s Drafts folder. If the save fails, the draft and its files stay on this iPhone. Swipe left or long-press a row in Drafts to delete it. Deleting a saved draft moves that copy to Trash. The badge on **Mailboxes** counts the drafts you can reopen on this phone under **Drafts**. It does not import drafts written on other devices.

Tap the blue **↑** to send. Review the From, To and Cc fields first. The composer closes immediately. Tap the floating **Undo Send** button within five seconds to return to the message with its attachments. The Mailroom schedules delivery ten seconds after the original tap. Check **Mailboxes → Sent** for the filed copy. If the mail server refuses delivery, **Review → Return to Draft** brings back the original message.

Sending requires a live connection. The app checks the Mailroom before submitting a message, saves the request on the device, and uses its original identifier to recover an interrupted request. The Mailroom handles delivery even when you leave the app. If your session lapses, sign back into the same Mailroom to resume. You can’t schedule a later delivery from the app yet.

## Run

To appear under **Settings → Apps → Default Apps → Email**, the installed build must be signed with Apple’s [Default Mail Client entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.mail-client). The developer team’s Account Holder can [request access](https://developer.apple.com/contact/request/default-mail-client) for the app’s bundle ID. Once approved, enable the capability for the App ID, refresh the provisioning profile and set `com.apple.developer.mail-client` to true in the app’s entitlements. Ordinary builds register `mailto:` without requiring this approval.

Open `TrailMix.xcworkspace` in Xcode 27.3, choose the TrailMix scheme and select an iPhone simulator. Reading mail requires a Trail Mix deployment with Managed OAuth enabled.

For device builds, Xcode needs a provisioning profile with Associated Domains. The publisher’s site association file must list the signed app’s identifier under `webcredentials` for iOS to return the sign-in to the app.

Run `swift test` to check the Mailroom types, inbox and draft store. Use Product → Test in Xcode on iPhone Duo for the full UI suite, including terminating and relaunching the app mid-reply. See [AGENTS.md](AGENTS.md) for project conventions and mail safety.

The app bundles Trail Mix’s HTML reader and DOMPurify. It never downloads executable code from a deployment. To reproduce the bundle, check out the revision at the top of `WebReader.js` in a clean copy of the web app and install dependencies from its lockfile. When updating to a newer revision, check the host requirements in [AGENTS.md](AGENTS.md) and run the matching sample messages and layout tests in WebKit.

```sh
Scripts/reader.sh /path/to/trail-mix
TRAIL_MIX_READER=/path/to/trail-mix swift test --filter 'webReaderCorpus|digestKeepsRoom|aLongHeadline|wideMailScales|receiptWraps|fixedColumnsScale'
```

## Test with a demo Mailroom

The Swift package uses Trail Mix’s [native API](https://github.com/lostintangent/trail-mix/blob/main/src/features/mailroom/client/contract.ts). Regular package tests run offline. UI tests that open mail require a clean local demo server on port 5732 with the seeded stories. They change only simulated mail.

With a separate Trail Mix development server running on localhost and `DEMO_MAILBOX` enabled, run `TRAIL_MIX_DEMO=5732 swift test` with its port. Both accounts must use the demo provider. The tests check that Inbox and Sent show different matching messages from one conversation, verify forwarding with and without a PDF, repeat a save and a Send, undo twice, then check a separate simulated delivery to the same account. They restore the test message from Trash and Junk.
