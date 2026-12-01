import Foundation

struct NotchPendulumFrame {
    var joints: SIMD4<Float>
    var trail: [SIMD4<Float>]
}

/// Two coupled rigid rods, integrated independently of the display refresh rate.
/// Equal point masses; lengths 1 and 0.9; angles measured from vertical down.
/// Equations: https://www.myphysicslab.com/pendulum/double-pendulum-en.html
struct NotchPendulumMotion {
    static let step = 1.0 / 240
    static let maximumTrailCount = 96
    static let rodScale = 34.0
    private(set) var state: SIMD4<Double> // theta1, theta2, omega1, omega2
    private(set) var elapsed = 0.0
    private var remainder = 0.0
    private var sampleStep = 0
    private var history: [(time: Double, joints: SIMD4<Float>)] = []

    init(angles: SIMD2<Double> = SIMD2(0.46, -0.32)) {
        state = SIMD4(angles.x, angles.y, 0, 0)
    }

    static func targetEnergy(heat: Double) -> Double {
        2.6 + 48 * pow(min(1, max(0, heat.isFinite ? heat : 0)), 1.25)
    }

    var energy: Double { Self.energy(state) }

    private static func energy(_ s: SIMD4<Double>) -> Double {
        s.z*s.z + 0.405*s.w*s.w + 0.9*cos(s.x-s.y)*s.z*s.w
            + 19.62*(1-cos(s.x)) + 8.829*(1-cos(s.y))
    }

    private static func derivative(_ s: SIMD4<Double>, heat: Double, driven: Bool) -> SIMD4<Double> {
        let difference = s.x-s.y
        let coupling = 0.9*cos(difference)
        let first = -0.9*sin(difference)*s.w*s.w - 19.62*sin(s.x)
        let second = 0.9*sin(difference)*s.z*s.z - 8.829*sin(s.y)
        let determinant = 1.62-coupling*coupling
        // A bounded energy controller adds/removes momentum continuously. Token
        // changes never replace angles, reset a trajectory or stretch either rod.
        let target = targetEnergy(heat: heat)
        let feedback = driven ? min(1.25, max(-1.6, (target-energy(s))/max(3, target)*1.5)) : 0
        return SIMD4(s.z, s.w, (0.81*first-coupling*second)/determinant + feedback*s.z,
            (2*second-coupling*first)/determinant + feedback*s.w)
    }

    mutating func advance(by delta: Double, heat: Double, reduceMotion: Bool = false, driven: Bool = true) {
        guard !reduceMotion, delta.isFinite, delta > 0 else { return }
        let h = heat.isFinite ? min(1, max(0, heat)) : 0
        // Discard sleep/debugger gaps instead of doing unbounded catch-up work.
        remainder += min(0.1, delta)
        while remainder + 1e-12 >= Self.step {
            remainder = max(0, remainder-Self.step)
            let dt = Self.step * (0.52+0.68*h)
            let a = Self.derivative(state, heat: h, driven: driven)
            let b = Self.derivative(state+a*(dt/2), heat: h, driven: driven)
            let c = Self.derivative(state+b*(dt/2), heat: h, driven: driven)
            let d = Self.derivative(state+c*dt, heat: h, driven: driven)
            state += (a+2*b+2*c+d)*(dt/6)
            state.x = state.x.remainder(dividingBy: 2 * .pi)
            state.y = state.y.remainder(dividingBy: 2 * .pi)
            elapsed += Self.step
            sampleStep += 1
            if sampleStep == 4 {
                sampleStep = 0
                history.append((elapsed, joints))
                if history.count > Self.maximumTrailCount { history.removeFirst() }
            }
        }
    }

    var joints: SIMD4<Float> {
        let first = SIMD2(sin(state.x), cos(state.x)) * Self.rodScale
        let second = first + SIMD2(sin(state.y), cos(state.y)) * (Self.rodScale*0.9)
        return SIMD4(Float(first.x), Float(first.y), Float(second.x), Float(second.y))
    }

    func frame(heat: Double, reduceMotion: Bool = false) -> NotchPendulumFrame {
        let h = heat.isFinite ? min(1, max(0, heat)) : 0
        let duration = 0.22 + 1.30*h
        let trail = reduceMotion ? [] : history.filter { elapsed-$0.time <= duration }.map { $0.joints }
        return NotchPendulumFrame(joints: joints, trail: trail + [joints])
    }

    /// Deterministic stills only. Live views always retain their own simulation.
    static func preview(at time: Double, heat: Double, reduceMotion: Bool = false) -> NotchPendulumFrame {
        var simulation = Self()
        let duration = reduceMotion ? 0 : min(30, max(0, time.isFinite ? time : 0))
        for _ in 0..<Int((duration/step).rounded()) { simulation.advance(by: step, heat: heat) }
        return simulation.frame(heat: heat, reduceMotion: reduceMotion)
    }
}
