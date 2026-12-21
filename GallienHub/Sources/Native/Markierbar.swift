import SwiftUI
import UIKit

/// Schalter wie in den iOS-Einstellungen: grün, wenn an.
/// Die App färbt Bedienelemente sonst weiß — an einem Schalter sieht „an“ dann wie „aus“ aus.
struct AppleSchalter: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) {
            configuration.label.tint(.white)
        }
        .toggleStyle(.switch)
        .tint(.green)
    }
}

/// Text, in dem man wie in Notizen einzelne Stellen markieren und kopieren kann.
/// SwiftUI-Text lässt sich auf dem iPhone nur als Ganzes kopieren.
struct MarkierbarerText: UIViewRepresentable {
    enum Stil { case ausgabe, protokoll }

    let text: String
    var stil: Stil = .ausgabe

    func makeUIView(context: Context) -> UITextView {
        let ansicht = UITextView()
        ansicht.isEditable = false
        ansicht.isSelectable = true
        ansicht.isScrollEnabled = false
        ansicht.backgroundColor = .clear
        ansicht.textContainerInset = .zero
        ansicht.textContainer.lineFragmentPadding = 0
        ansicht.adjustsFontForContentSizeCategory = true
        ansicht.dataDetectorTypes = []
        ansicht.textColor = .secondaryLabel
        ansicht.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        ansicht.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return ansicht
    }

    func updateUIView(_ ansicht: UITextView, context: Context) {
        let stufe: UIFont.TextStyle = stil == .protokoll ? .caption2 : .caption1
        let schrift = UIFont.monospacedSystemFont(ofSize: stil == .protokoll ? 11 : 12, weight: .regular)
        ansicht.font = UIFontMetrics(forTextStyle: stufe).scaledFont(for: schrift)
        if ansicht.text != text { ansicht.text = text }
    }

    func sizeThatFits(_ vorschlag: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let breite = vorschlag.width, breite.isFinite, breite > 0 else { return nil }
        let hoehe = uiView.sizeThatFits(CGSize(width: breite, height: .greatestFiniteMagnitude)).height
        return CGSize(width: breite, height: ceil(hoehe))
    }
}
