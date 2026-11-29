import AppKit
import SwiftUI

extension Palette {
    /// "Busy, retrying": a passing state that still deserves a word.
    static let warn = Color(red: 0.54, green: 0.35, blue: 0.0)
    static let warnPale = Color(red: 1.0, green: 0.957, blue: 0.839)
}

/// The AI service's check, step by step (`AICheck`): settings and onboarding show the same list.
/// Every step that ran shows its result; the one that failed says why in one line and offers the
/// one thing that fixes it. All passed folds into one line (`AICheckSummary`).
struct AICheckSteps: View {
    @ObservedObject var model: AppModel
    @ObservedObject var ai: AIClient
    /// The settings have "Check again" beside the key already; onboarding needs it in the failed step.
    var recheckInStep = true
    /// The key field opens (settings: Change; onboarding: back to pasting).
    var changeKey: () -> Void

    private var check: AICheck { ai.aiCheck }
    private var service: String { ai.serviceLabel }
    private var host: String { ai.serviceHost }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(check.steps, id: \.id) { step in
                row(step)
                if step.id != check.steps.last?.id { Divider().padding(.leading, 30) }
            }
        }
    }

    private func row(_ step: AICheck.Step) -> some View {
        HStack(alignment: .top, spacing: 10) {
            icon(step.state).padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(AICheck.title(step.id, host: host)).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(step.state == .skipped || step.state == .untested ? Palette.tertiary : Palette.ink)
                if case .ok = step.state, step.id == .text {
                    Text(model.settings.textModel).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
                if step.state == .untested, step.id == .text, check.passed {
                    Text(L("Confirmed after the first meeting")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
                if isFailed(step.state) || step.state == .busy { problem(step.state) }
            }
            Spacer(minLength: 4)
            if case .ok(let s?) = step.state {
                Text(L("\(String(format: "%.1f", s)) s")).font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.tertiary)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func problem(_ state: AICheck.State) -> some View {
        let modelName = self.model.settings.textModel
        if let why = check.message(service: service, host: host, model: modelName) {
            Text(why).font(.system(size: 12)).foregroundStyle(state == .busy ? Palette.warn : Palette.error)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let proxy = check.proxyLine(service: service, host: host) {
            Text(proxy).font(.system(size: 12)).foregroundStyle(Palette.body)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.fill))
                .fixedSize(horizontal: false, vertical: true)
        }
        let acts = actions
        if !acts.isEmpty {
            HStack(spacing: 8) {
                ForEach(Array(acts.enumerated()), id: \.offset) { i, a in
                    SoftButton(a.title, dark: i == 0, action: a.run)
                }
            }
            .padding(.top, 2)
        }
    }

    private struct Action { let title: String; let run: () -> Void }

    /// One primary fix (dark) and at most one other.
    private var actions: [Action] {
        guard let f = check.failure else { return [] }
        let p = ai.provider
        let recheck = recheckInStep ? [Action(title: L("Check again")) { Task { await ai.check() } }] : []
        switch f.reason {
        case .unreachable where check.localNetworkDenied:
            return [Action(title: L("Open System Settings")) { model.openLocalNetworkSettings() }] + recheck
        case .unreachable, .blocked:
            if AIProvider.isNearby(host) { return recheck }
            return [Action(title: L("How to set up a proxy")) { NSWorkspace.shared.open(ProxyProbe.helpURL) }] + recheck
        case .invalidKey, .apiDisabled, .mgmtKey:
            var a = [Action(title: L("Change Key"), run: changeKey)]
            if let site = p.site { a.append(Action(title: L("Open \(p.name)")) { NSWorkspace.shared.open(site) }) }
            return a
        case .noCredit:
            return [Action(title: L("Add credits")) { NSWorkspace.shared.open(AICheckSteps.topUp(p)) }] + recheck
        case .noModel:
            guard let rec = p.textModels.first?.id, rec != model.settings.textModel else { return recheck }
            return [Action(title: L("Use recommended \(rec)")) { model.useRecommendedTextModel() }]
        case .serverError:
            return recheck
        case .badAddress, .noJSON, .busy:
            return []
        }
    }

    /// Where to add money: OpenRouter's credits page, else the service's own site.
    static func topUp(_ p: AIProvider) -> URL {
        p.id == .openrouter ? URL(string: "https://openrouter.ai/settings/credits")! : (p.site ?? URL(string: "https://openrouter.ai")!)
    }

    private func isFailed(_ s: AICheck.State) -> Bool { if case .fail = s { true } else { false } }

    @ViewBuilder private func icon(_ s: AICheck.State) -> some View {
        let (symbol, fg, bg): (String, Color, Color) = switch s {
        case .ok: ("checkmark", Palette.ok, Palette.okPale)
        case .fail: ("xmark", Palette.error, Palette.errorPale)
        case .busy: ("exclamationmark", Palette.warn, Palette.warnPale)
        case .running: ("ellipsis", Palette.accentInk, Palette.accentPale)
        case .skipped, .untested: ("minus", Palette.tertiary, Palette.fill)
        }
        Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(fg)
            .frame(width: 20, height: 20).background(Circle().fill(bg))
    }
}

/// The menu bar panel's line when the AI service needs the user (can't reach it, the key, money,
/// a model gone). Subtitles go on regardless (on-device recognition, Google), so it says so.
struct AIServiceStrip: View {
    @ObservedObject var model: AppModel
    @ObservedObject var ai: AIClient

    var body: some View {
        if let (title, detail) = words {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.accentInk)
                    Text(detail).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                SoftButton(L("Settings"), dark: true) { model.openSettings(.ai) }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Palette.accentPale))
        }
    }

    private var words: (String, String)? {
        let c = ai.aiCheck
        guard ai.hasKey, c.needsUser else { return nil }
        let name = ai.serviceLabel
        let stopped = L("Subtitles go on; notes and full-sentence translation pause")
        guard let f = c.failure else {
            return c.balanceLine(service: name).map { ($0, L("Notes stop when it runs out")) }
        }
        if f.reason == .unreachable || f.reason == .blocked {
            return (c.localNetworkDenied ? L("Dragonfly isn't allowed on the local network") : L("Can't reach \(name)"), stopped)
        }
        return Self.blocking(ai, textModel: model.settings.textModel).map { ($0, stopped) }
    }

    /// What stops the notes until you change something (not the network, not a busy service):
    /// also the menu bar's dot, beyond the panel.
    static func blocking(_ ai: AIClient, textModel: String) -> String? {
        guard ai.hasKey, let f = ai.aiCheck.failure else { return nil }
        let name = ai.serviceLabel
        switch f.reason {
        case .invalidKey, .apiDisabled, .mgmtKey: return L("The \(name) key doesn't work")
        case .noCredit: return L("Your \(name) balance has run out.")
        case .noModel: return L("\(name) doesn't have the model \(textModel).")
        case .badAddress, .noJSON: return L("AI service settings need a change")
        case .unreachable, .blocked, .busy, .serverError: return nil
        }
    }
}

/// All passed, in one line: "responds in about 1.8 s", or when the newest evidence came from a meeting,
/// "used in a meeting 12 min ago".
struct AICheckSummary {
    static func text(_ check: AICheck) -> String? {
        guard check.passed, !check.busy else { return nil }
        if check.passive, let at = check.at {
            let f = RelativeDateTimeFormatter()
            f.locale = uiLocale
            f.unitsStyle = .short
            return L("used in a meeting \(f.localizedString(for: at, relativeTo: Date()))")
        }
        for s in check.steps.reversed() { if case .ok(let sec?) = s.state { return L("responds in about \(String(format: "%.1f", sec)) s") } }
        return nil
    }
}
