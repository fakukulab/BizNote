import SwiftUI
import SwiftData

struct SidebarView: View {
    @Binding var selection: SidebarDestination?
    @Environment(\.modelContext) private var context
    @Query private var allNotes: [Note]
    @Query(sort: \CustomCategory.createdAt) private var customCategories: [CustomCategory]
    @State private var showAddNoteList = false

    var body: some View {
        let counts = noteCounts
        List(selection: $selection) {
            Section(String(localized: "sidebar.smartFolders")) {
                ForEach(SmartFolder.allCases) { smartFolder in
                    smartFolderRow(smartFolder)
                }
                Label(String(localized: "nav.businessCardManagement"), systemImage: "person.crop.rectangle")
                    .tag(SidebarDestination.businessCards)
            }

            Section(String(localized: "sidebar.eventList")) {
                Label(String(localized: "nav.event"), systemImage: "building.columns")
                    .tag(SidebarDestination.exhibitions)
            }

            Section {
                Label(String(localized: "nav.eventMode", defaultValue: "행사 모드"), systemImage: "sparkles.tv")
                    .tag(SidebarDestination.eventMode)
            }

            Section(String(localized: "sidebar.noteList")) {
                ForEach(NoteCategory.allCases) { category in
                    categoryRow(.builtin(category), count: counts[.builtin(category), default: 0])
                }
                ForEach(customCategories) { category in
                    categoryRow(.custom(category), count: counts[.custom(category), default: 0])
                }
            }

            Section {
                Label(String(localized: "nav.settings"), systemImage: "gearshape")
                    .tag(SidebarDestination.settings)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("BizNote")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(
                    String(localized: "noteList.addNote", defaultValue: "Note"),
                    systemImage: "plus"
                ) {
                    showAddNoteList = true
                }
            }
        }
        .sheet(isPresented: $showAddNoteList) {
            NavigationStack {
                NoteCategoryEditor(
                    category: nil,
                    addTitle: String(localized: "settings.addNote", defaultValue: "Add Note")
                ) { newCategory in
                    context.insert(newCategory)
                    try? context.save()
                }
            }
        }
    }

    @ViewBuilder
    private func smartFolderRow(_ smartFolder: SmartFolder) -> some View {
        Label(smartFolder.localizedName, systemImage: smartFolder.systemIconName)
            .tag(SidebarDestination.smartFolder(smartFolder))
    }

    @ViewBuilder
    private func categoryRow(_ category: NoteCategorySelection, count: Int) -> some View {
        Label {
            Text(category.localizedName)
        } icon: {
            Image(systemName: category.systemIconName)
                .foregroundStyle(category.accentColor)
        }
        .badge(count)
        .tag(SidebarDestination.category(category))
    }

    /// Note counts per category, computed once per render instead of once per row.
    private var noteCounts: [NoteCategorySelection: Int] {
        allNotes.reduce(into: [:]) { counts, note in
            counts[note.categorySelection, default: 0] += 1
        }
    }
}
