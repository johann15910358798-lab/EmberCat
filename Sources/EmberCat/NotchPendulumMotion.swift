import Foundation

struct NotchPendulumFrame {
    var joints: SIMD4<Float>
    var trail: [SIMD4<Float>]
}

/// Two uniform rigid bodies with eccentric bearings, not point masses on massless rods.
/// In units of rodScale: first arm [-0.35, 1.15], bearing at 0.8;
/// second arm [-0.5, 1.05] about that bearing. Both masses are 1.
/// M = [[I1 + m2*a², m2*a*c2*cos(d)], [same, I2]], with I about each bearing.
/// Angles are measured from the gravity direction. Screen y grows down, so the
/// rotated physical world has gravity (0, -g), towards the top of the screen.
struct NotchPendulumMotion {
    static let step = 1.0 / 120
    static let maximumTrailCount = 64
    static let rodScale = 34.0
    static let jointDistance = 0.8
    static let secondTip = 1.05
    private static let inertia1 = 1.5*1.5/12 + 0.4*0.4 + 0.8*0.8
    private static let inertia2 = 1.55*1.55/12 + 0.275*0.275
    private static let coupling = 0.8*0.275
    private static let gravity1 = 9.81*(0.4+0.8)
    private static let gravity2 = 9.81*0.275
    private(set) var state: SIMD4<Double> // theta1, theta2, omega1, omega2
    private(set) var elapsed = 0.0
    private var remainder = 0.0
    private var sampleStep = 0
    private var history = [SIMD4<Float>](repeating: .zero, count: maximumTrailCount)
    private var historyIndex = 0
    private var historyCount = 0

    init(angles: SIMD2<Double> = SIMD2(0.85, -0.65)) {
        state = SIMD4(angles.x, angles.y, 0, 0)
    }

    static func targetEnergy(heat: Double) -> Double {
        // The first arm must lift both bodies. Its turnover barrier is much
        // higher than the outer arm's; retain enough energy for either to turn.
        27 + 8 * pow(min(1, max(0, heat.isFinite ? heat : 0)), 0.65)
    }

    var energy: Double { Self.energy(state) }

    private static func energy(_ s: SIMD4<Double>) -> Double {
        0.5*inertia1*s.z*s.z + 0.5*inertia2*s.w*s.w + coupling*cos(s.x-s.y)*s.z*s.w
            + gravity1*(1-cos(s.x)) + gravity2*(1-cos(s.y))
    }

    private static func derivative(_ s: SIMD4<Double>, target: Double, driven: Bool) -> SIMD4<Double> {
        let difference = s.x-s.y
        let c = coupling*cos(difference), torque = coupling*sin(difference)
        let first = -torque*s.w*s.w - gravity1*sin(s.x)
        let second = torque*s.z*s.z - gravity2*sin(s.y)
        let determinant = inertia1*inertia2-c*c
        // Energy stays near the separatrix at active speeds, where irregular
        // exchanges, reversals and tumbles occur. Never reset angles or add noise.
        let feedback = driven ? min(1.6, max(-1.6, (target-energy(s))/max(2, target)*2)) : 0
        return SIMD4(s.z, s.w, (inertia2*first-c*second)/determinant + feedback*s.z,
            (inertia1*second-c*first)/determinant + feedback*s.w)
    }

    mutating func advance(by delta: Double, heat: Double, reduceMotion: Bool = false, driven: Bool = true) {
        guard !reduceMotion, delta.isFinite, delta > 0 else { return }
        let h = heat.isFinite ? min(1, max(0, heat)) : 0
        let target = Self.targetEnergy(heat: h)
        remainder += min(0.1, delta)
        while remainder + 1e-12 >= Self.step {
            remainder = max(0, remainder-Self.step)
            let dt = Self.step * (0.32+0.78*h)
            let a = Self.derivative(state, target: target, driven: driven)
            let b = Self.derivative(state+a*(dt/2), target: target, driven: driven)
            let c = Self.derivative(state+b*(dt/2), target: target, driven: driven)
            let d = Self.derivative(state+c*dt, target: target, driven: driven)
            state += (a+2*b+2*c+d)*(dt/6)
            state.x = state.x.remainder(dividingBy: 2 * .pi)
            state.y = state.y.remainder(dividingBy: 2 * .pi)
            elapsed += Self.step
            sampleStep += 1
            if sampleStep == 3 {
                sampleStep = 0
                history[historyIndex] = tips
                historyIndex = (historyIndex+1) % Self.maximumTrailCount
                historyCount = min(Self.maximumTrailCount, historyCount+1)
            }
        }
    }

    var joints: SIMD4<Float> {
        let first = SIMD2(sin(state.x), -cos(state.x)) * (Self.rodScale*Self.jointDistance)
        let second = first + SIMD2(sin(state.y), -cos(state.y)) * (Self.rodScale*Self.secondTip)
        return SIMD4(Float(first.x), Float(first.y), Float(second.x), Float(second.y))
    }

    private var tips: SIMD4<Float> {
        let p = joints
        return SIMD4(p.x*1.15/0.8, p.y*1.15/0.8, p.z, p.w)
    }

    func frame(heat: Double, reduceMotion: Bool = false) -> NotchPendulumFrame {
        let h = heat.isFinite ? min(1, max(0, heat)) : 0
        let count = reduceMotion ? 0 : min(historyCount, Int((0.2+1.3*h)*40))
        var trail: [SIMD4<Float>] = []
        trail.reserveCapacity(count+1)
        for offset in 0..<count {
            trail.append(history[(historyIndex-count+offset+Self.maximumTrailCount) % Self.maximumTrailCount])
        }
        trail.append(tips)
        return NotchPendulumFrame(joints: joints, trail: trail)
    }

    /// Deterministic stills only. Live views always retain their own simulation.
    static func preview(at time: Double, heat: Double, reduceMotion: Bool = false) -> NotchPendulumFrame {
        var simulation = Self()
        let duration = reduceMotion ? 0 : min(30, max(0, time.isFinite ? time : 0))
        for _ in 0..<Int((duration/step).rounded()) { simulation.advance(by: step, heat: heat) }
        return simulation.frame(heat: heat, reduceMotion: reduceMotion)
    }
}
