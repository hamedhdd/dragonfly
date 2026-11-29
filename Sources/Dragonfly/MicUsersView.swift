import AppKit
import SwiftUI

extension MicUser.State {
    var isOther: Bool { if case .otherMic = self { true } else { false } }
}

/// The app's own icon, so the row reads at a glance.
struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 28

    var body: some View {
        Image(nsImage: Self.icon(bundleID)).resizable().frame(width: size, height: size)
    }

    private static func icon(_ bundleID: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }
}

/// : the steps for one app, with its microphone checked live so the user sees it turn green.
struct MicGuideView: View {
    @ObservedObject var model: AppModel
    let bundleID: String
    let name: String
    let close: () -> Void

    /// The app's state now; idle once it closes its microphone.
    private var state: MicUser.State {
        model.micUsers.first { $0.bundleID == bundleID }?.state ?? .idle
    }

    private var micName: String { model.virtualMic?.name ?? "BlackHole 2ch" }

    /// Only apps whose menus we've checked get exact steps; the rest get the plain instruction.
    private var steps: [String] {
        let tune = L("Also turn off automatic mic volume and noise suppression so the translation sounds clearer")
        switch bundleID {
        case "com.tencent.meeting", "us.zoom.xos":
            return [L("In the meeting, click the ⌃ next to the microphone icon"), L("Under Select a Microphone, choose \(micName)"), tune]
        // Browsers: the meeting page picks its own mic; Chrome can also set a default for every site.
        case "com.google.Chrome":
            // With the system mic switched, a page left on "default" needs nothing; one set to a
            // specific mic still has to be changed in the page.
            return [model.settings.autoSystemMic ? L("In the meeting page's audio settings, choose \(micName) or \"Default\" as the microphone")
                                                 : L("In the meeting page's audio settings, set the microphone to \(micName)"),
                    L("To make it the default for every site: Chrome Settings › Privacy and security › Site settings › Microphone"), tune]
        case "com.apple.Safari", "com.microsoft.edgemac", "company.thebrowser.Browser":
            return [L("In the meeting page's audio settings, set the microphone to \(micName)"), tune]
        default:
            return [L("Open \(name)'s audio settings"), L("Set the microphone to \(micName)"), tune]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                AppIcon(bundleID: bundleID, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the virtual mic in \(name)").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("Change it once and it sticks for your next meetings").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(i + 1)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink)
                            .frame(width: 22, height: 22).background(Circle().fill(Palette.fill))
                        Text(step).font(.system(size: 13)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            status
            Text("With the virtual mic, they hear only the translation, not your own voice.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.accentPale))
            HStack(spacing: 10) {
                Spacer()
                if state == .virtualMic {
                    SoftButton(L("Done"), dark: true, action: close)
                } else {
                    SoftButton(L("Not now"), action: close)
                    SoftButton(L("Open \(name)"), dark: true) { model.openApp(bundleID) }
                }
            }
        }
        .padding(24)
        .frame(width: 440, alignment: .leading)
    }

    @ViewBuilder
    private var status: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(name)'s microphone now").font(.system(size: 12)).foregroundStyle(Palette.secondary)
            switch state {
            case .virtualMic:
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.ok)
                    Text("\(micName): they hear the translation").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ok)
                }
            case .otherMic(let mic):
                HStack(spacing: 10) {
                    Text(mic.isEmpty ? L("Another mic") : mic).font(.system(size: 13)).foregroundStyle(Palette.accentInk)
                    Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                    Text(micName).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                }
                Text("This turns green once it's right").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
            case .idle:
                Text("Mic not in use. It shows here once you join a meeting").font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(state == .virtualMic ? Palette.okPale : Palette.fill))
    }
}
