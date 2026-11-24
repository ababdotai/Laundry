import SwiftUI

/// A document sits behind the porthole. Its position and the water follow the real session.
struct Drum: View {
    let phase: Phase
    let hovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var running: Bool { phase == .scanning || phase == .washing }
    private var fill: CGFloat {
        switch phase {
        case .idle: return hovering ? 0.53 : 0.27
        case .scanning: return 0.42
        case .review: return 0.30
        case .washing: return 0.62
        case .ready: return 0.19
        case .failed: return 0.14
        }
    }

    var body: some View {
        let celebrate = phase == .ready && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !running || reduceMotion)) { timeline in
            let t = running && !reduceMotion ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1800) : 0
            ZStack {
                Circle().fill(LinearGradient(colors: [.white.opacity(0.95), Color(white: 0.66),
                                                      Color(white: 0.89), Color(white: 0.49)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().strokeBorder(.black.opacity(0.17), lineWidth: 0.6))
                ZStack {
                    Circle().fill(RadialGradient(colors: [Color(red: 0.13, green: 0.41, blue: 0.48),
                                                          Color(red: 0.055, green: 0.18, blue: 0.23)],
                                                 center: .topLeading, startRadius: 0, endRadius: 62))
                    ForEach(0..<3) { i in
                        Capsule().fill(.white.opacity(0.19)).frame(width: 8, height: 2)
                            .offset(y: -21).rotationEffect(.degrees(Double(i)*120 + t*36 + 12))
                    }
                    Image(systemName: phase == .failed ? "exclamationmark" : "doc.text.fill")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.19), radius: 1.5, y: 1)
                        .rotationEffect(.degrees(phase == .ready ? 0 : (hovering ? 8 : -10) + 5*sin(t*2)))
                        .offset(y: hovering ? 2 : -1)
                    Water(level: fill + 0.055, cycle: t*2.4 + 1.8)
                        .fill(Color(red: 0.55, green: 0.95, blue: 0.94).opacity(0.34))
                    Water(level: fill, cycle: t*2.4)
                        .fill(LinearGradient(colors: [Color(red: 0.46, green: 0.94, blue: 0.87).opacity(0.9),
                                                      Color(red: 0.09, green: 0.59, blue: 0.65).opacity(0.95)],
                                             startPoint: .top, endPoint: .bottom))
                    ForEach(0..<3) { i in
                        let radius = CGFloat(i == 1 ? 4 : 2.5)
                        Circle().strokeBorder(.white.opacity(0.57), lineWidth: 0.65)
                            .frame(width: radius, height: radius)
                            .offset(x: [-10.0, 8, 14][i], y: 17 + 3 * sin(t*2 + Double(i)))
                    }
                    Circle().trim(from: 0.56, to: 0.76)
                        .stroke(.white.opacity(0.46), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                        .padding(3)
                }
                .clipShape(Circle()).padding(4)
                if phase == .ready {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .black))
                        .foregroundStyle(.white).frame(width: 17, height: 17)
                        .background(Color(red: 0.04, green: 0.45, blue: 0.39), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1))
                        .offset(x: 20, y: 19)
                }
            }
        }
        .keyframeAnimator(initialValue: 0.0, trigger: celebrate) { content, tilt in
            content.rotationEffect(.degrees(celebrate ? tilt : 0))
        } keyframes: { _ in
            CubicKeyframe(-7, duration: 0.10)
            CubicKeyframe(4, duration: 0.14)
            CubicKeyframe(0, duration: 0.18)
        }
        .frame(width: 60, height: 60)
        .shadow(color: .black.opacity(0.15), radius: 2, y: 2)
        .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: hovering)
        .accessibilityHidden(true)
    }
}

private struct Water: Shape {
    var level: CGFloat
    var cycle: Double
    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }
    func path(in r: CGRect) -> Path {
        var path = Path()
        let y = r.height * (1 - level)
        path.move(to: CGPoint(x: 0, y: r.maxY))
        for x in stride(from: 0, through: r.width + 1, by: 1) {
            let angle = Double(x/r.width) * 2 * .pi + cycle
            path.addLine(to: CGPoint(x: x, y: y + 2.2 * sin(angle)))
        }
        path.addLine(to: CGPoint(x: r.maxX + 1, y: r.maxY))
        path.closeSubpath()
        return path
    }
}
