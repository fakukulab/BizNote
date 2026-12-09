import SwiftUI
import UIKit
import LocalAuthentication

enum EventModeTab: Hashable {
    case collection
    case visitorList
    case settings
}

/// What the staff navigation buttons need from the container. It is only present in the
/// environment while the staff area is unlocked.
struct EventModeStaffNavigation {
    var currentTab: EventModeTab
    var show: (EventModeTab) -> Void
    var exit: () -> Void
}

extension EnvironmentValues {
    @Entry var eventModeStaffNavigation: EventModeStaffNavigation?
}

/// The staff screen switcher, as one segmented control centered in the navigation bar so it
/// shares the bar with each screen's own actions and search.
struct EventModeStaffToolbar: ToolbarContent {
    let navigation: EventModeStaffNavigation

    private enum Item: Hashable {
        case screen(EventModeTab)
        case exit
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(
                String(localized: "eventMode.tab.picker", defaultValue: "화면 전환"),
                selection: Binding<Item>(
                    get: { .screen(navigation.currentTab) },
                    set: { item in
                        switch item {
                        case .screen(let tab): navigation.show(tab)
                        // Exit isn't a destination: it asks for confirmation, and the
                        // highlight stays on the current screen (the getter ignores it).
                        case .exit: navigation.exit()
                        }
                    }
                )
            ) {
                Text(String(localized: "eventMode.staff.screen", defaultValue: "Screen"))
                    .tag(Item.screen(.collection))
                Text(String(localized: "eventMode.staff.visitor", defaultValue: "Visitor"))
                    .tag(Item.screen(.visitorList))
                Text(String(localized: "eventMode.staff.settings", defaultValue: "Settings"))
                    .tag(Item.screen(.settings))
                Text(String(localized: "eventMode.staff.exit", defaultValue: "Exit"))
                    .tag(Item.exit)
            }
            .pickerStyle(.segmented)
            .font(.subheadline)
            .fixedSize()
        }
    }
}

struct EventModeContainerView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var preset: ExhibitionPreset

    @State private var tab: EventModeTab = .collection
    @State private var isStaffUnlocked = false
    @State private var showPINPrompt = false
    @State private var showExitConfirm = false

    var body: some View {
        ZStack {
            Group {
                switch tab {
                case .collection:
                    EventModeCollectionView(preset: preset)
                case .visitorList:
                    NavigationStack { EventModeVisitorListView(preset: preset) }
                case .settings:
                    NavigationStack { EventModeSettingsView() }
                }
            }
            // Staff navigation lives in each screen's own navigation bar, on the same row
            // as that screen's actions and search, so nothing is drawn over it.
            .environment(\.eventModeStaffNavigation, isStaffUnlocked ? staffNavigation : nil)

            cornerUnlockTrigger
        }
        .onChange(of: tab) { _, newTab in
            if newTab == .collection {
                isStaffUnlocked = false
            }
        }
        .statusBarHidden(!isStaffUnlocked)
        .persistentSystemOverlays(.hidden)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $showPINPrompt) {
            EventModePINPromptView { success in
                showPINPrompt = false
                guard success else { return }
                isStaffUnlocked = true
                tab = .visitorList
            }
        }
        // An alert is shown centered on screen, unlike a confirmation dialog, which is
        // anchored to the control that triggered it.
        .alert(
            String(localized: "eventMode.exit.title", defaultValue: "행사 모드를 종료할까요?"),
            isPresented: $showExitConfirm
        ) {
            Button(String(localized: "eventMode.staff.exit", defaultValue: "Exit"), role: .destructive) {
                dismiss()
            }
            Button(String(localized: "action.cancel"), role: .cancel) {}
        }
    }

    private var staffNavigation: EventModeStaffNavigation {
        EventModeStaffNavigation(
            currentTab: tab,
            show: { tab = $0 },
            exit: { showExitConfirm = true }
        )
    }

    private var cornerUnlockTrigger: some View {
        VStack {
            HStack {
                Spacer()
                // Deliberately faint so visitors don't notice it, but a recognizable "info"
                // shape (rather than a fully invisible hotspot) so staff can reliably find
                // and tap it without having to memorize an exact blind spot.
                Image(systemName: "info.circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.gray.opacity(0.45))
                    .frame(width: 72, height: 72)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        handleCornerUnlock()
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(String(localized: "eventMode.staff.unlock", defaultValue: "담당자 잠금 해제"))
            }
            Spacer()
        }
        .opacity(isStaffUnlocked ? 0 : 1)
        .allowsHitTesting(!isStaffUnlocked)
    }

    private func handleCornerUnlock() {
        guard let pin = EventModeSettings.staffPIN, !pin.isEmpty else {
            isStaffUnlocked = true
            tab = .visitorList
            return
        }

        if EventModeSettings.isBiometricUnlockEnabled {
            attemptBiometricUnlock()
        } else {
            showPINPrompt = true
        }
    }

    private func attemptBiometricUnlock() {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            showPINPrompt = true
            return
        }

        let reason = String(localized: "eventMode.biometric.reason", defaultValue: "담당자 화면 잠금을 해제합니다")
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, _ in
            Task { @MainActor in
                if success {
                    isStaffUnlocked = true
                    tab = .visitorList
                } else {
                    showPINPrompt = true
                }
            }
        }
    }
}
