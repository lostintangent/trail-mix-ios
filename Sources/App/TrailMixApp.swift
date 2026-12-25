import Mailbox
import SwiftData
import SwiftUI

@main
struct TrailMixApp: App {
    // A cache miss must never prevent the draft store from opening.
    private let inbox: InboxCache? = try? {
        var name = "Inbox"
        #if DEBUG
        if let test = UserDefaults.standard.string(forKey: "TestDraftStore"), UUID(uuidString: test) != nil {
            name = test
        }
        #endif
        let folder = URL.cachesDirectory.appending(path: "Mail", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        return try InboxCache(at: folder.appending(path: name + ".store"))
    }()

    private let drafts: Result<ModelContainer, Error> = Result {
        #if DEBUG
        // A UI test relaunches its own on-disk store without reading anyone else's drafts.
        if let name = UserDefaults.standard.string(forKey: "TestDraftStore"), UUID(uuidString: name) != nil {
            let config = ModelConfiguration(name, cloudKitDatabase: .none)
            return try ModelContainer(for: Draft.self, configurations: config)
        }
        #endif
        return try ModelContainer(for: Draft.self, configurations: ModelConfiguration(cloudKitDatabase: .none))
    }

    var body: some Scene {
        WindowGroup {
            switch drafts {
            case .success(let container):
                MailboxView(cache: inbox).modelContainer(container)
            case .failure:
                ContentUnavailableView(
                    "Couldn’t Open Drafts", systemImage: "doc.badge.ellipsis",
                    description: Text("Check the available space on your iPhone and try again."))
            }
        }
    }
}
