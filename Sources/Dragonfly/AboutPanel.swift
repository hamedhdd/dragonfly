import AppKit

/// "About Dragonfly": the standard About panel (icon, name, version and copyright come from Info.plist)
/// with a line about the app and links to the website, the project and its issues.
@MainActor
enum AboutPanel {
    static let website = URL(string: "https://silversky.ir/dragonfly")!
    static let issues = UpdateChecker.repository.appendingPathComponent("issues/new")

    static func show() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    private static var credits: NSAttributedString {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.paragraphSpacing = 6
        let plain: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: centered,
        ]
        let text = NSMutableAttributedString(string: L("Live bilingual subtitles and meeting notes from whatever your Mac is playing") + "\n", attributes: plain)
        let links = [("silversky.ir/dragonfly", website), ("GitHub", UpdateChecker.repository), (L("Report an Issue"), issues)]
        for (i, (title, url)) in links.enumerated() {
            if i > 0 { text.append(NSAttributedString(string: "  ·  ", attributes: plain)) }
            var linked = plain
            linked[.link] = url
            text.append(NSAttributedString(string: title, attributes: linked))
        }
        var note = plain
        note[.foregroundColor] = NSColor.secondaryLabelColor
        note[.font] = NSFont.systemFont(ofSize: 10)
        text.append(NSAttributedString(string: "\n" + L("Voiceprint model: WeSpeaker ResNet34-LM (VoxCeleb), CC BY 4.0"), attributes: note))
        if let dev = DevBuild.label {
            var secondary = plain
            secondary[.foregroundColor] = NSColor.secondaryLabelColor
            text.append(NSAttributedString(string: "\nDEV · \(dev)", attributes: secondary))
        }
        return text
    }
}
