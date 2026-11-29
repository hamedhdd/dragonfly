import SwiftUI

/// The panel's update strip, under the header while there is a newer release: install it, watch
/// it download, or read why installing in place failed (the release page was opened instead).
/// While a meeting is on it shrinks to one line, so it doesn't push the meeting's controls down.
struct UpdateBanner: View {
    @ObservedObject var updates: Updates
    @ObservedObject var model: AppModel

    var body: some View {
        if let update = updates.update {
            Group {
                if model.running && updates.progress == nil && updates.failure == nil {
                    HStack(spacing: 8) {
                        Circle().fill(Palette.accent).frame(width: 7, height: 7)
                        Text("Version \(update.version)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink)
                        Spacer()
                        SoftButton(L("Install"), onGrey: true) { updates.install(model: model) }
                    }
                } else {
                    full(update)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Palette.accentPale))
            .contextMenu { Button("Release Notes") { NSWorkspace.shared.open(update.url) } }
        }
    }

    private func full(_ update: UpdateChecker.Update) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(Palette.accent).frame(width: 7, height: 7)
                Text("Version \(update.version)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
            }
            Text(detail(update)).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let p = updates.progress {
                ProgressView(value: p).controlSize(.small).tint(Palette.accent).accessibilityLabel(L("Download progress"))
            } else {
                HStack(spacing: 12) {
                    SoftButton(updates.failure == nil ? L("Install and Reopen") : L("Retry"), dark: true) { updates.install(model: model) }
                    Button { NSWorkspace.shared.open(update.url) } label: {
                        Text("Release Notes").font(.system(size: 12)).foregroundStyle(Palette.accentInk)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func detail(_ update: UpdateChecker.Update) -> String {
        if let p = updates.progress { return L("Downloading \(Int(p * 100))%, reopens when done") }
        if let f = updates.failure { return L("Couldn’t update automatically: \(f). Opened the download page") }
        let size = update.size > 0 ? ByteCountFormatter.string(fromByteCount: Int64(update.size), countStyle: .file) + " · " : ""
        return size + L("Reopens after installing")
    }
}

/// Settings › , the app-wide rows: open at login and the version with a check button.
struct AppRows: View {
    @ObservedObject var updates: Updates
    @ObservedObject var loginItem: LoginItem
    let model: AppModel

    var body: some View {
        SettingsCard {
            SettingsRow(title: L("Open at Login"), detail: loginDetail) {
                Toggle("Open at Login", isOn: Binding(get: { loginItem.enabled }, set: { loginItem.set($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
            }
            SettingsRow(title: L("Show in Dock"), detail: L("Off: menu bar only, in the Dock just while a window is open")) {
                Toggle("Show in Dock", isOn: Binding(get: { model.settings.showInDock }, set: { model.settings.showInDock = $0 }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
            }
            SettingsRow(title: L("Version \(Updates.current)"), detail: checkDetail) {
                if updates.update != nil {
                    SoftButton(L("Install and Reopen"), dark: true) { updates.install(model: model) }
                        .disabled(updates.progress != nil)
                } else {
                    SoftButton(L("Check for Updates")) { updates.checkNow() }.disabled(updates.check == .checking)
                }
            }
            SettingsRow(title: L("Getting started"), divider: false) {
                SoftButton(L("Show Again")) { model.onboardingStep = 1; model.openOnboarding?() }
            }
        }
        .onAppear { loginItem.refresh() }
    }

    private var loginDetail: String {
        if let e = loginItem.error { return e }
        if loginItem.needsApproval { return L("Allow it in System Settings › General › Login Items") }
        return L("Waits in the menu bar, no windows")
    }

    private var checkDetail: String? {
        if let u = updates.update {
            if let p = updates.progress { return L("Downloading \(u.version): \(Int(p * 100))%") }
            if let f = updates.failure { return L("Couldn’t update automatically: \(f)") }
            return L("Version \(u.version) is available")
        }
        switch updates.check {
        case .checking: return L("Checking…")
        case .upToDate: return L("You’re up to date")
        case .failed: return L("GitHub can’t be reached; try again later")
        case .idle:
            guard let d = updates.lastChecked else { return nil }
            return L("Last checked \(dateText(d, Calendar.current.isDateInToday(d) ? "HHmm" : "MMMdHHmm"))")
        }
    }
}
