import BoardifyCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The profile at the foot of the sidebar: picture or initials, name and kind. It opens the
/// settings. Without a readable profile, for example offline, it still names the kind.
struct SidebarProfileFooter: View {
    let model: SidebarProfileModel
    let onOpen: () -> Void
    @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 28

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                avatar
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.boardifyInk)
                        .fixedSize(horizontal: false, vertical: true)
                    kindLabel
                        .font(.boardifyMeta)
                        .foregroundStyle(.boardifyInkSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Opaque, so list rows that scroll underneath do not show through the profile.
        .background(.boardifyPaper)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(.boardifyLine)
                .frame(height: BoardifyMetrics.hairline)
        }
        // The same words as the button to the system settings in the reminders; one catalog entry.
        .accessibilityLabel(Text("Einstellungen öffnen"))
        // The kind is shown as its own line; VoiceOver hears it with the name.
        .accessibilityValue(Text(verbatim: name == kindName ? name : "\(name), \(kindName)"))
        .accessibilityHint(Text("Zeigt Profil, Backup und weitere Einstellungen", comment: "Accessibility hint of the profile at the foot of the sidebar."))
    }

    private var name: String { model.presentedName }
    private var kindName: String { model.kindName }
    private var kindLabel: Text { model.kindLabel }

    private var avatar: some View {
        SidebarProfileAvatar(imageData: model.profile?.imageData, name: name, size: avatarSize)
    }
}

extension SidebarProfileModel {
    /// The profile's name; without a readable profile, for example offline, its kind.
    var presentedName: String {
        if let profile {
            return profile.presentedDisplayName(localizedSystemDefault: String(localized: "Lokales Profil"))
        }
        return kindName
    }

    var kindName: String {
        switch kind {
        case .local: String(localized: "Lokales Profil")
        case .apple: String(localized: "Apple-Profil")
        }
    }

    var kindLabel: Text {
        switch kind {
        case .local:
            Text("LOKALES PROFIL", comment: "Kind of the active profile at the foot of the sidebar, in capitals like every section label.")
        case .apple:
            Text("APPLE-PROFIL", comment: "Kind of the active profile at the foot of the sidebar, in capitals like every section label.")
        }
    }
}

/// The profile's picture, or its initials on ink.
struct SidebarProfileAvatar: View {
    let imageData: Data?
    let name: String
    let size: CGFloat

    var body: some View {
        if let image = imageData.flatMap(Self.image(from:)) {
            image
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.circle)
                .accessibilityHidden(true)
        } else {
            Text(verbatim: initials)
                .font(.caption.weight(.bold))
                .foregroundStyle(.boardifyPaper)
                .frame(width: size, height: size)
                .background(.boardifyInk, in: .circle)
                .accessibilityHidden(true)
        }
    }

    private var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    private static func image(from data: Data) -> Image? {
        #if canImport(UIKit)
        UIImage(data: data).map { Image(uiImage: $0) }
        #elseif canImport(AppKit)
        NSImage(data: data).map { Image(nsImage: $0) }
        #else
        nil
        #endif
    }
}
