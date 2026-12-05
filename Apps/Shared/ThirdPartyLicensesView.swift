import BoardifyCore
import SwiftUI

/// „Open-Source-Lizenzen“ from „Über Starboard“: first Starboard itself with its license and
/// the way to its source code, then the open-source code inside the app, each with its full
/// license text, as the MIT and BSD licenses ask for every copy of the app.
struct ThirdPartyLicensesView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        BoardifySheet(
            title: Text("Open-Source-Lizenzen", comment: "Title of the sheet that shows the license of the app and the open-source licenses of the code inside it."),
            confirmTitle: "Fertig",
            onConfirm: { dismiss() }
        ) {
            VStack(alignment: .leading, spacing: 24) {
                AppLicenseEntry()

                Text(
                    "Starboard enthält Code aus diesen Open-Source-Projekten. Ihre Lizenzen verlangen, dass ihr Text jeder Kopie der App beiliegt.",
                    comment: "Introduction on the licenses sheet, above the list of open-source projects."
                )
                .font(.callout)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)

                ForEach(ThirdPartyLicense.all) { license in
                    ThirdPartyLicenseEntry(license: license)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 480, idealHeight: 640)
        #endif
    }
}

/// Starboard's own license: GPL-3.0-or-later without the name and the app icon, and the link to
/// the public source code with its address written out, so it can be typed elsewhere.
private struct AppLicenseEntry: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "Starboard")
                .font(.headline)
                .foregroundStyle(.boardifyInk)
                .accessibilityAddTraits(.isHeader)
            Text("Lizenz: \(AppLicense.licenseName)", comment: "Line under a project name on the licenses sheet; the placeholder is the license, such as MIT.")
                .font(.footnote)
                .foregroundStyle(.boardifyInkSecondary)
            Text(
                "Starboard ist freie Software: Du darfst die App nach der GNU General Public License, Version 3 oder später, nutzen, verändern und weitergeben. Ausgenommen sind der Name „Starboard“ und das App-Icon: Eine veränderte Fassung braucht einen eigenen Namen und ein eigenes Icon.",
                comment: "Explanation of the app's own license on the licenses sheet. Starboard is the app name and stays untranslated."
            )
            .font(.footnote)
            .foregroundStyle(.boardifyInk)
            .fixedSize(horizontal: false, vertical: true)
            if let sourceURL = AppLicense.sourceURL {
                Link(destination: sourceURL) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quellcode auf GitHub", comment: "Link on the licenses sheet that opens the app's source code on GitHub.")
                            .font(.footnote.weight(.semibold))
                            .underline()
                        Text(verbatim: AppLicense.sourceAddress)
                            .font(.footnote)
                            .foregroundStyle(.boardifyInkSecondary)
                    }
                    // A wrapped address at large text sizes stays flush left like the rest.
                    .multilineTextAlignment(.leading)
                }
                .foregroundStyle(.boardifyInk)
                .accessibilityHint(Text("Öffnet den Quellcode im Browser.", comment: "VoiceOver hint of the source code link on the licenses sheet."))
                #if os(macOS)
                .pointerStyle(.link)
                #endif
            }
        }
    }
}

private struct ThirdPartyLicenseEntry: View {
    let license: ThirdPartyLicense

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: license.displayName)
                .font(.headline)
                .foregroundStyle(.boardifyInk)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Lizenz: \(license.licenseName)", comment: "Line under a project name on the licenses sheet; the placeholder is the license, such as MIT.")
                    .font(.footnote)
                    .foregroundStyle(.boardifyInkSecondary)
                if let projectURL = license.projectURL {
                    Link(destination: projectURL) {
                        Text("Projektseite", comment: "Link on the licenses sheet that opens the project's website.")
                            .font(.footnote.weight(.semibold))
                            .underline()
                    }
                    .foregroundStyle(.boardifyInk)
                    .accessibilityHint(Text("Öffnet die Projektseite im Browser.", comment: "VoiceOver hint of the project link on the licenses sheet."))
                    #if os(macOS)
                    .pointerStyle(.link)
                    #endif
                }
            }
            // Flowed into paragraphs: the files are hard-wrapped for a terminal.
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(LicenseText.paragraphs(of: license.text).enumerated()), id: \.offset) { _, paragraph in
                    Text(verbatim: paragraph)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.footnote)
            .foregroundStyle(.boardifyInk)
            .textSelection(.enabled)
            .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.boardifySurface2, in: .rect(cornerRadius: 8))
        }
    }
}

#if DEBUG
#Preview("Open-Source-Lizenzen") {
    ThirdPartyLicensesView()
}

#Preview("Licenses – English, large text") {
    ThirdPartyLicensesView()
        .environment(\.locale, Locale(identifier: "en"))
        .dynamicTypeSize(.accessibility2)
}
#endif
