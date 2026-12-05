import SwiftUI

// The Starboard intro (M8): it picks up where the static launch screen stops and draws the mark
// from the splash design — three board columns settle onto the paper, then the signal star lands
// on the shortest one, the wordmark follows — and the whole thing fades into the app.
// Paper, ink and signal come from the tested palette. About 2 s incl. exit; a tap skips it.
// With Reduce Motion the finished mark is shown at once and only crossfades.

/// Stretches the whole timeline; 1 is the pace of the design file. The exit keeps its own length.
private let introPace: Double = 1.2

/// Shows the intro over the app once per window, so once per cold start on iPhone. The app
/// underneath loads meanwhile.
struct StarboardLaunchGate<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsIntro = true

    var body: some View {
        ZStack {
            content
                .accessibilityHidden(showsIntro)
            if showsIntro {
                StarboardIntroView(onFinished: finish)
                    // The intro grows a touch while it fades: we move "into" the app.
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 1.03)))
                    .zIndex(1)
            }
        }
    }

    /// Runs the exit exactly once, whether the timeline ended or the user tapped.
    private func finish() {
        guard showsIntro else { return }
        withAnimation(.easeIn(duration: reduceMotion ? 0.25 : 0.3)) {
            showsIntro = false
        }
    }
}

/// The animated mark and wordmark on paper.
struct StarboardIntroView: View {
    var onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playing = false
    @State private var finished = false

    /// How long the timeline runs before the gate takes over (the exit comes on top).
    private static let runtime: Duration = .milliseconds(Int(1400 * introPace))
    private static let reducedRuntime: Duration = .milliseconds(500)

    var body: some View {
        Group {
            if reduceMotion {
                IntroScene(pose: .settled)
            } else {
                Color.clear
                    .ignoresSafeArea()
                    .keyframeAnimator(initialValue: IntroPose.start, trigger: playing) { _, pose in
                        IntroScene(pose: pose)
                    } keyframes: { _ in
                        // Columns settle left to right, ease-out only — ink, no bounce.
                        KeyframeTrack(\.column0) {
                            SpringKeyframe(1, duration: 0.45 * introPace, spring: .smooth(duration: 0.45 * introPace))
                        }
                        KeyframeTrack(\.column1) {
                            LinearKeyframe(0, duration: 0.08 * introPace)
                            SpringKeyframe(1, duration: 0.45 * introPace, spring: .smooth(duration: 0.45 * introPace))
                        }
                        KeyframeTrack(\.column2) {
                            LinearKeyframe(0, duration: 0.16 * introPace)
                            SpringKeyframe(1, duration: 0.45 * introPace, spring: .smooth(duration: 0.45 * introPace))
                        }
                        // The signal sets in as the last column comes to rest and lands with the one
                        // spring of the piece.
                        KeyframeTrack(\.starOpacity) {
                            LinearKeyframe(0, duration: 0.55 * introPace)
                            LinearKeyframe(1, duration: 0.12 * introPace)
                        }
                        KeyframeTrack(\.starScale) {
                            LinearKeyframe(0.5, duration: 0.55 * introPace)
                            SpringKeyframe(1, duration: 0.5 * introPace, spring: Spring(duration: 0.4 * introPace, bounce: 0.35))
                        }
                        // The name rises while the signal still settles.
                        KeyframeTrack(\.wordmark) {
                            LinearKeyframe(0, duration: 0.72 * introPace)
                            SpringKeyframe(1, duration: 0.4 * introPace, spring: .smooth(duration: 0.4 * introPace))
                        }
                    }
            }
        }
        .contentShape(.rect)
        .onTapGesture(perform: finish)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Starboard"))
        .accessibilityAddTraits(.isImage)
        .task { await play() }
    }

    // MARK: - Timing

    /// Starts the timeline and hands over when it is done. A tap removes the view and cancels this.
    private func play() async {
        playing = true
        do {
            try await Task.sleep(for: reduceMotion ? Self.reducedRuntime : Self.runtime)
        } catch {
            return // The view went away; nothing left to hand over.
        }
        finish()
    }

    /// Hands over exactly once, whether the timeline ended or the user tapped.
    private func finish() {
        guard !finished else { return }
        finished = true
        onFinished()
    }
}

/// Paper, mark and wordmark for a given pose. A view of its own, because the keyframe animator
/// builds its content outside the main actor.
private struct IntroScene: View {
    let pose: IntroPose

    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkSize: CGFloat = 36

    private let markSize: CGFloat = 112

    nonisolated init(pose: IntroPose) {
        self.pose = pose
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.boardifyPaper)
                .ignoresSafeArea()
            VStack(spacing: 22) {
                StarboardMark(pose: pose, size: markSize)
                Text(verbatim: "Starboard")
                    .font(.system(size: wordmarkSize, weight: .semibold))
                    .tracking(-0.8)
                    .foregroundStyle(.boardifyInk)
                    .opacity(pose.wordmark)
                    .offset(y: (1 - pose.wordmark) * 8)
            }
            .padding(.bottom, 40)
        }
    }
}

/// The Starboard mark: three ink columns and the signal star. Drawn in the 120-unit space of the
/// design file and scaled to `size`; the geometry matches the app icon.
struct StarboardMark: View {
    private let pose: IntroPose
    private let size: CGFloat

    /// The finished mark, as on the icon.
    nonisolated init(size: CGFloat) {
        self.init(pose: .settled, size: size)
    }

    /// A moment of the intro; only opacity, offset and the star's scale follow the pose.
    fileprivate nonisolated init(pose: IntroPose, size: CGFloat) {
        self.pose = pose
        self.size = size
    }

    var body: some View {
        let unit = size / 120
        ZStack(alignment: .topLeading) {
            ForEach(IntroColumn.all) { column in
                let progress = pose.progress(for: column)
                RoundedRectangle(cornerRadius: 7 * unit, style: .continuous)
                    .fill(.boardifyInk)
                    .frame(width: 22 * unit, height: column.height * unit)
                    .position(x: (column.x + 11) * unit, y: (column.y + column.height / 2) * unit)
                    .offset(y: (1 - progress) * 12 * unit)
                    .opacity(progress)
            }
            SparkleShape()
                .fill(.boardifySignal)
                .frame(width: 44 * unit, height: 44 * unit)
                .scaleEffect(pose.starScale)
                .opacity(pose.starOpacity)
                .position(x: 87 * unit, y: 44 * unit)
        }
        .frame(width: size, height: size)
    }
}

/// One value for the whole timeline; every track of the keyframe animator writes into it.
private struct IntroPose: Sendable {
    /// 0 = still below its place and invisible, 1 = in place.
    var column0: CGFloat = 0
    var column1: CGFloat = 0
    var column2: CGFloat = 0
    var starScale: CGFloat = 0.5
    var starOpacity: CGFloat = 0
    /// 0 = hidden and 8 pt low, 1 = in place.
    var wordmark: CGFloat = 0

    static let start = IntroPose()
    static let settled = IntroPose(
        column0: 1, column1: 1, column2: 1,
        starScale: 1, starOpacity: 1,
        wordmark: 1
    )

    func progress(for column: IntroColumn) -> CGFloat {
        switch column.id {
        case 0: column0
        case 1: column1
        default: column2
        }
    }
}

private struct IntroColumn: Identifiable {
    let id: Int
    let x: CGFloat
    let y: CGFloat
    let height: CGFloat

    static let all = [
        IntroColumn(id: 0, x: 14, y: 48, height: 58),
        IntroColumn(id: 1, x: 45, y: 26, height: 80),
        IntroColumn(id: 2, x: 76, y: 70, height: 36),
    ]
}

/// The four-point signal star of the Starboard mark.
struct SparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY), control: center)
        path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY), control: center)
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.midY), control: center)
        path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: center)
        path.closeSubpath()
        return path
    }
}

#Preview("Intro") {
    StarboardLaunchGate {
        Text(verbatim: "App")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.boardifyCard)
    }
}
