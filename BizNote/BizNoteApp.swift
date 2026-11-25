import SwiftUI
import SwiftData
import OSLog

@main
struct BizNoteApp: App {
    static let cloudKitContainerIdentifier = "iCloud.com.fakuku.biznote"

    @Environment(\.scenePhase) private var scenePhase
    let container: ModelContainer
    @AppStorage("appLanguage") private var appLanguage: String = "system"

    init() {
        CloudSyncSettings.registerDefaults()
        CloudSyncSettings.applyBackupPreference()
        EventModeSettings.registerDefaults()

        do {
            let schema = Schema([
                Note.self,
                BusinessCard.self,
                ExhibitionPreset.self,
                CustomCategory.self,
                EventVisitor.self
            ])
            let config = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: CloudSyncSettings.cloudKitDatabase(
                    containerIdentifier: Self.cloudKitContainerIdentifier
                )
            )
            container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("\(String(localized: "app.modelContainerFailure")): \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task(id: scenePhase) {
                    guard scenePhase == .active else { return }
                    let imageContainer = container
                    await Task.detached(priority: .utility) {
                        do {
                            try BusinessCard.backfillImageData(in: imageContainer)
                        } catch {
                            Logger().error("Business card image backfill failed: \(error.localizedDescription, privacy: .private)")
                        }
                    }.value
                }
                .environment(\.locale, effectiveLocale)
                .task { await AdService.shared.start() }
        }
        .modelContainer(container)
    }

    private var effectiveLocale: Locale {
        switch appLanguage {
        case "ko": return Locale(identifier: "ko")
        case "en": return Locale(identifier: "en")
        default:   return .autoupdatingCurrent
        }
    }
}
