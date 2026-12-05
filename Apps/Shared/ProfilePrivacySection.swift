import SwiftUI

/// „Datenschutz“ in the profile surface: where the data lives and what the system surfaces of
/// this device show. It summarizes the published privacy policy.
struct ProfilePrivacySection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            paragraph(Text(
                "Starboard hat keinen eigenen Server, kein Tracking und keine Werbung.",
                comment: "Privacy summary on the profile surface: no server of its own, no tracking, no ads."
            ))
            paragraph(Text(
                "Im lokalen Profil speichert Starboard alle Daten nur auf diesem Gerät.",
                comment: "Privacy summary on the profile surface: in the local profile Starboard itself stores data only on the device."
            ))
            paragraph(Text(
                "Im Apple-Profil liegen Projekte, Aufgaben, Notizen, Termine und Anhänge zusätzlich in deinem privaten iCloud-Speicher bei Apple. Der Entwickler von Starboard hat darauf keinen Zugriff.",
                comment: "Privacy summary on the profile surface: the Apple profile syncs through the user's private iCloud database, which the developer cannot read."
            ))
            paragraph(Text(
                "Widget, Spotlight, Siri und Kurzbefehle erhalten Titel von Aufgaben, Projekten und Notizen. Für diese Dienste gelten die Datenschutzbestimmungen von Apple. Mitteilungen nennen nur Zahlen.",
                comment: "Privacy summary on the profile surface: which system services receive titles, and that notifications carry counts only."
            ))
            paragraph(Text(
                "Backups sind unverschlüsselte ZIP-Dateien, die du selbst sicherst. Bewahre sie so sorgfältig auf wie die Daten selbst.",
                comment: "Privacy summary on the profile surface: exported backups are not encrypted."
            ))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func paragraph(_ text: Text) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(.boardifyInkSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
#Preview("Profil – Datenschutz") {
    ProfilePrivacySection()
        .padding()
        .frame(width: 480)
        .background(.boardifyPaper)
}
#endif
