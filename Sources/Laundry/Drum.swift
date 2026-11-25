import SwiftUI

/// Both the drop window and the settings icon sample the same physical state.
struct DrumCycle {
    struct Frame {
        var water: Double = 0
        var angle: Double = 0
        var foam: Double = 0
        var inlet: Double = 0
        var finished = false
    }

    private(set) var phase = Phase.idle
    private(set) var started = Date()
    private var initial = Frame()
    static let drainTime = 1.25

    mutating func transition(to next: Phase, at now: Date) {
        guard phase != next else { return }
        initial = frame(at: now)
        phase = next
        started = now
    }

    var stopTime: Date? {
        switch phase {
        case .scanning, .washing: return nil
        case .review: return started.addingTimeInterval(0.45)
        case .ready: return started.addingTimeInterval(Self.drainTime)
        case .idle, .failed: return started
        }
    }

    func frame(at now: Date, reducedMotion: Bool = false) -> Frame {
        let t = max(0, now.timeIntervalSince(started))
        func ease(_ duration: Double) -> Double {
            let x = min(1, t / duration)
            return x * x * (3 - 2 * x)
        }
        switch phase {
        case .idle, .failed:
            return Frame()
        case .scanning, .washing:
            let target = phase == .scanning ? 0.56 : 0.69
            if reducedMotion { return Frame(water: target) }
            let fill = ease(1.1)
            let speed = phase == .scanning ? 125.0 : 205.0
            let angle = initial.angle + speed * (t - 0.4 * (1 - exp(-t / 0.4)))
            return Frame(water: initial.water + (target - initial.water) * fill, angle: angle,
                         foam: initial.foam + (1 - initial.foam) * fill, inlet: sin(.pi * fill))
        case .review:
            let settle = ease(0.45)
            return Frame(water: initial.water, angle: reducedMotion ? 0 : initial.angle + 18 * settle,
                         foam: reducedMotion ? 0 : initial.foam * (1 - settle))
        case .ready:
            let drain = reducedMotion ? 1 : ease(Self.drainTime)
            let angle = initial.angle.truncatingRemainder(dividingBy: 360)
            let upright = angle > 180 ? 360.0 : 0.0
            return Frame(water: initial.water * (1 - drain), angle: angle + (upright - angle) * drain,
                         foam: initial.foam * (1 - drain), finished: drain == 1)
        }
    }
}

struct Drum: View {
    let cycle: DrumCycle
    let hovering: Bool
    var size: CGFloat = 60
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid

    @State private var settledStart: Date?

    var body: some View {
        let settled = settledStart == cycle.started
        let paused = reduceMotion || settled || cycle.phase == .idle || cycle.phase == .failed
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: paused)) { tick in
            let sampleTime = settled ? (cycle.stopTime ?? tick.date) : tick.date
            let state = cycle.frame(at: sampleTime, reducedMotion: reduceMotion)
            Canvas { context, bounds in
                let diameter = min(bounds.width, bounds.height)
                context.scaleBy(x: diameter / 60, y: diameter / 60)
                let rim = CGRect(x: 1, y: 1, width: 58, height: 58)
                let port = CGRect(x: 5, y: 5, width: 50, height: 50)
                let circle = Path(ellipseIn: port)
                context.fill(Path(ellipseIn: rim), with: .linearGradient(
                    Gradient(colors: [.white, Color(white: 0.58), Color(white: 0.88)]),
                    startPoint: .zero, endPoint: CGPoint(x: 50, y: 58)))
                context.fill(circle, with: .linearGradient(Gradient(colors: [
                    Color(red: 0.17, green: 0.40, blue: 0.46), Color(red: 0.035, green: 0.16, blue: 0.20)
                ]), startPoint: CGPoint(x: 18, y: 5), endPoint: CGPoint(x: 42, y: 55)))
                var glass = context
                glass.clip(to: circle)
                drawRotor(in: glass, angle: state.angle)
                if state.water > 0 { drawWater(in: glass, port: port, state: state) }
                context.stroke(circle, with: .color(.white.opacity(hovering ? 0.85 : 0.25)), lineWidth: 1)
                if state.finished { drawCheckmark(in: context) }
            }
            .foregroundStyle(.white)
        }
        .task(id: cycle.started) {
            guard let stop = cycle.stopTime else { return }
            // A display tick can miss the exact end of a drain. Draw its terminal frame explicitly.
            let remaining = stop.timeIntervalSinceNow
            if remaining > 0 {
                do { try await Task.sleep(for: .seconds(remaining)) }
                catch { return }
            }
            settledStart = cycle.started
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
        .accessibilityHidden(true)
    }

    private func drawRotor(in glass: GraphicsContext, angle: Double) {
        var rotor = glass
        rotor.translateBy(x: 30, y: 30)
        rotor.rotate(by: .degrees(angle))
        for _ in 0..<3 {
            var vane = Path()
            vane.addArc(center: .zero, radius: 20.5, startAngle: .degrees(0), endAngle: .degrees(37), clockwise: false)
            rotor.stroke(vane, with: .color(.white.opacity(0.48)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            rotor.rotate(by: .degrees(120))
        }
        let symbol = cycle.phase == .failed ? "exclamationmark" : "doc.text.fill"
        var document = rotor.resolve(Image(systemName: symbol))
        document.shading = .color(.white)
        rotor.draw(document, in: CGRect(x: -8, y: -11, width: 16, height: 22))
    }

    private func drawWater(in glass: GraphicsContext, port: CGRect, state: DrumCycle.Frame) {
        let y = port.maxY - port.height * state.water
        let turn = state.angle * .pi / 180
        func wave(_ top: CGFloat, _ offset: Double) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: 3, y: 57))
            let amplitude = min(2.2, state.water * 12)
            for x in stride(from: 3, through: 57, by: 2) {
                path.addLine(to: CGPoint(x: Double(x), y: top + amplitude * sin(Double(x) / 7 + turn + offset)))
            }
            path.addLine(to: CGPoint(x: 57, y: 57))
            path.closeSubpath()
            return path
        }
        glass.fill(wave(y - 1, 1.9), with: .color(.mint.opacity(0.48)))
        glass.fill(wave(y, 0), with: .linearGradient(Gradient(colors: [
            Color(red: 0.38, green: 0.88, blue: 0.81).opacity(solid ? 1 : 0.84),
            Color(red: 0.05, green: 0.52, blue: 0.60)
        ]), startPoint: CGPoint(x: 30, y: y), endPoint: CGPoint(x: 30, y: 56)))
        if state.inlet > 0.02 {
            var stream = Path()
            stream.move(to: CGPoint(x: 18, y: 5))
            stream.addQuadCurve(to: CGPoint(x: 22, y: y),
                                control: CGPoint(x: 24, y: 15))
            glass.stroke(stream, with: .color(.mint.opacity(state.inlet * 0.85)),
                         style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        if state.foam > 0 {
            for i in 0..<9 {
                let rise = (Double(i) * 0.37 + state.angle / 240).truncatingRemainder(dividingBy: 1)
                let x = 12 + Double(i * 13 % 37) + 1.4 * sin(turn + Double(i))
                let h = port.maxY - rise * (port.maxY - y)
                let r = 1.15 + Double(i % 3) * 0.55
                let bubble = Path(ellipseIn: CGRect(x: x-r, y: h-r, width: 2*r, height: 2*r))
                glass.stroke(bubble, with: .color(.white.opacity(state.foam * sin(.pi * rise) * 0.95)), lineWidth: 0.9)
            }
        }
    }

    private func drawCheckmark(in context: GraphicsContext) {
        let seal = CGRect(x: 41, y: 41, width: 17, height: 17)
        context.fill(Path(ellipseIn: seal), with: .color(Color(red: 0.04, green: 0.45, blue: 0.39)))
        var mark = Path()
        mark.move(to: CGPoint(x: 45.5, y: 49.5))
        mark.addLine(to: CGPoint(x: 48.5, y: 52))
        mark.addLine(to: CGPoint(x: 53.5, y: 46.5))
        context.stroke(mark, with: .color(.white), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
    }
}
