import SwiftUI
#if DEBUG && os(iOS) && targetEnvironment(simulator)
import UIKit
#endif

// Hot reload for coding agents (Debug only, iOS simulator only).
//
// The app links nothing for it. The agents' hot-reload tool (not part of this repository) injects its
// own library (InjectionLite plus a shim) into the process via `DYLD_INSERT_LIBRARIES` at launch.
// This file only listens to two notifications from that library and redraws afterwards:
// `INJECTION_BUNDLE_NOTIFICATION` (InjectionLite, after every loaded patch) and `HotReloadStatus`
// (shim: timing and compile errors for the status pill). Without the environment variable
// `HOT_RELOAD_ACTIVE=1` nothing happens; in every other build `hotReloadHost()` and
// `HotReload.observe()` are no-ops.

extension View {
    /// Window root: starts observing and shows the status pill at the top. Without
    /// `HOT_RELOAD_ACTIVE=1` the content stays unchanged, also in Debug simulator builds.
    @ViewBuilder
    func hotReloadHost() -> some View {
        #if DEBUG && os(iOS) && targetEnvironment(simulator)
        if HotReloadMonitor.isActive {
            modifier(HotReloadHostModifier())
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// Makes a screen re-evaluate its `body` after every hot reload without losing state.
///
/// Write `let _ = HotReload.observe()` as the first line of a non-private view's `body`. InjectionLite
/// only swaps symbols the module exports: the `body` of private views is not replaced, but the enclosing
/// non-private view's is, and re-evaluating it rebuilds the private subviews from the new code. A tool
/// for implementation work; remove it before the pull request.
enum HotReload {
    @MainActor
    @discardableResult
    static func observe() -> Int {
        #if DEBUG && os(iOS) && targetEnvironment(simulator)
        HotReloadMonitor.shared.generation
        #else
        0
        #endif
    }
}

#if DEBUG && os(iOS) && targetEnvironment(simulator)

/// Holds the process's hot-reload state. Observes only when the launch tool set `HOT_RELOAD_ACTIVE=1`.
@MainActor
@Observable
final class HotReloadMonitor {
    static let shared = HotReloadMonitor()

    enum Status: Equatable {
        case compiling(file: String)
        case reloaded(file: String, seconds: Double)
        case failed(file: String, message: String)
    }

    /// Increases with every loaded patch.
    private(set) var generation = 0
    private(set) var status: Status?

    @ObservationIgnored private var isStarted = false
    /// Increases with every status change. A success's hide timer only clears its own status, so a
    /// compile error reported afterwards stays visible.
    @ObservationIgnored private var statusRevision = 0
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    /// How long a success stays visible; tests use shorter values.
    @ObservationIgnored var successDisplayDuration: Duration = .seconds(2)

    static var isActive: Bool {
        ProcessInfo.processInfo.environment["HOT_RELOAD_ACTIVE"] == "1"
    }

    func startIfNeeded() {
        guard !isStarted, Self.isActive else { return }
        isStarted = true
        let center = NotificationCenter.default
        center.addObserver(
            forName: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { HotReloadMonitor.shared.didLoadPatch() }
        }
        center.addObserver(forName: Notification.Name("HotReloadStatus"), object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            let event = info["event"] as? String ?? ""
            let file = info["file"] as? String ?? ""
            let millis = info["ms"] as? Int ?? 0
            let message = (info["errors"] as? [String])?.first ?? info["message"] as? String ?? ""
            MainActor.assumeIsolated {
                HotReloadMonitor.shared.apply(event: event, file: file, millis: millis, message: message)
            }
        }
    }

    func clearStatus() {
        setStatus(nil)
    }

    func apply(event: String, file: String, millis: Int, message: String) {
        let name = (file as NSString).lastPathComponent
        switch event {
        case "compile_start": setStatus(.compiling(file: name))
        case "reloaded": setStatus(.reloaded(file: name, seconds: Double(millis) / 1000))
        case "compile_failed", "load_failed": setStatus(.failed(file: name, message: message))
        default: break
        }
    }

    /// The only write path for `status`. A success hides after `successDisplayDuration`; failures stay
    /// until tapped or the next run. The check sits at the write: the timer clears only while its
    /// revision is still current.
    private func setStatus(_ newStatus: Status?) {
        statusRevision += 1
        status = newStatus
        hideTask?.cancel()
        hideTask = nil
        guard case .reloaded = newStatus else { return }
        let revision = statusRevision
        let delay = successDisplayDuration
        hideTask = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            guard let self, self.statusRevision == revision else { return }
            self.setStatus(nil)
        }
    }

    private func didLoadPatch() {
        generation += 1
        refreshVisibleViews()
    }

    /// UIKit side: lays out and redraws all visible windows and controllers. Controllers with a
    /// `hotReloadRender` method also get it called.
    private func refreshVisibleViews() {
        let renderHook = NSSelectorFromString("hotReloadRender")
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where !window.isHidden {
                var pending: [UIViewController] = window.rootViewController.map { [$0] } ?? []
                while let controller = pending.popLast() {
                    if controller.isViewLoaded {
                        controller.view.setNeedsLayout()
                        controller.view.setNeedsDisplay()
                    }
                    if controller.responds(to: renderHook) {
                        controller.perform(renderHook)
                    }
                    pending.append(contentsOf: controller.children)
                    if let presented = controller.presentedViewController { pending.append(presented) }
                }
                window.setNeedsLayout()
                window.layoutIfNeeded()
            }
        }
    }
}

private struct HotReloadHostModifier: ViewModifier {
    private let monitor = HotReloadMonitor.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let status = monitor.status {
                    HotReloadStatusPill(status: status) { monitor.clearStatus() }
                        .padding(.top, HotReloadPillMetrics.top)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: monitor.status)
            .task { monitor.startIfNeeded() }
    }
}

/// Pill measures on the 4 pt grid of Design.md.
private enum HotReloadPillMetrics {
    static let top: CGFloat = 4
    static let spacing: CGFloat = 8
    static let innerHorizontal: CGFloat = 12
    static let innerVertical: CGFloat = 8
    static let outerHorizontal: CGFloat = 16
}

/// Small pill at the top edge. A developer tool, so intentionally not localized.
private struct HotReloadStatusPill: View {
    let status: HotReloadMonitor.Status
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: HotReloadPillMetrics.spacing) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .lineLimit(isFailure ? 4 : 1)
                .truncationMode(.tail)
        }
        .font(.caption.monospaced())
        .padding(.horizontal, HotReloadPillMetrics.innerHorizontal)
        .padding(.vertical, HotReloadPillMetrics.innerVertical)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, HotReloadPillMetrics.outerHorizontal)
        .allowsHitTesting(isFailure)
        .onTapGesture(perform: dismiss)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "Hot Reload: \(text)"))
    }

    private var isFailure: Bool {
        if case .failed = status { return true }
        return false
    }

    private var symbol: String {
        switch status {
        case .compiling: "arrow.triangle.2.circlepath"
        case .reloaded: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch status {
        case .compiling: .secondary
        case .reloaded: .green
        case .failed: .orange
        }
    }

    private var text: String {
        switch status {
        case .compiling(let file): "kompiliert … \(file)"
        case .reloaded(let file, let seconds):
            "neu geladen · \(seconds.formatted(.number.precision(.fractionLength(2)))) s · \(file)"
        case .failed(let file, let message): "\(file): \(message)"
        }
    }
}

#endif
