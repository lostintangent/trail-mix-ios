import Mailbox
import SwiftData
import SwiftUI

@main
struct TrailMixApp: App {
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
                MailboxView().modelContainer(container)
            case .failure:
                ContentUnavailableView(
                    "Couldn’t Open Drafts", systemImage: "doc.badge.ellipsis",
                    description: Text("Check the available space on your iPhone and try again."))
            }
        }
    }
}
