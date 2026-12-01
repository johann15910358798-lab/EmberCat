import AppKit

@MainActor
private final class PendulumCheckDelegate: NSObject, NSApplicationDelegate {
    private var preview: NotchFlamePreviewController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async {
            do {
                if CommandLine.arguments.contains("--interactive") {
                    let defaults = UserDefaults(suiteName: "EmberCat.PendulumInteractiveDraft")!
                    self.preview = try NotchFlamePreviewController(settings: NotchFlameSettings(defaults: defaults),
                        effect: .pendulum, isIsolatedDraft: true)
                    self.preview?.showWindow(nil)
                } else if let index = CommandLine.arguments.firstIndex(of: "--export"),
                          CommandLine.arguments.count > index+1 {
                    try exportPendulumPreview(to: URL(fileURLWithPath: CommandLine.arguments[index+1], isDirectory: true))
                    exit(0)
                } else {
                    try PendulumCheck.run()
                    exit(0)
                }
            } catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PendulumCheck {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        let delegate = PendulumCheckDelegate()
        NSApp.delegate = delegate
        withExtendedLifetime(delegate) { NSApp.run() }
    }

    @MainActor static func run() throws {
        func require(_ value: Bool, _ message: String) throws {
            if !value { throw NSError(domain: "EmberCat.PendulumCheck", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        func distance(_ a: SIMD4<Double>, _ b: SIMD4<Double>) -> Double {
            (0..<4).map { abs(a[$0]-b[$0]) }.max()!
        }
        func pump(_ seconds: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        func descendants(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }

        // The undriven integrator must conserve mechanical energy over many periods.
        var conservative = NotchPendulumMotion(angles: SIMD2(2.0, 2.2))
        let initialEnergy = conservative.energy
        for _ in 0..<14_400 { conservative.advance(by: 1/120, heat: 1, driven: false) }
        let drift = abs(conservative.energy-initialEnergy)/initialEnergy
        try require(drift < 0.0005, "Undriven energy drift exceeded 0.05%: \(drift)")
        var at30 = NotchPendulumMotion(), at60 = NotchPendulumMotion(), at120 = NotchPendulumMotion()
        for _ in 0..<600 { at30.advance(by: 1/30, heat: 0.8) }
        for _ in 0..<1200 { at60.advance(by: 1/60, heat: 0.8) }
        for _ in 0..<2400 { at120.advance(by: 1/120, heat: 0.8) }
        try require(distance(at30.state, at120.state) < 1e-9 && distance(at60.state, at120.state) < 1e-9,
            "Physics must agree at 30, 60 and 120 Hz")
        var neighbour = NotchPendulumMotion(angles: SIMD2(2.000001, 2.2))
        var reference = NotchPendulumMotion(angles: SIMD2(2.0, 2.2))
        for _ in 0..<3600 {
            neighbour.advance(by: 1/120, heat: 1, driven: false)
            reference.advance(by: 1/120, heat: 1, driven: false)
        }
        try require(distance(neighbour.state, reference.state) > 0.01, "High energy motion must be sensitive to initial conditions")

        var energies: [Double] = [], trailCounts: [Int] = []
        for heat in [0.0, 0.4, 1.0] {
            var motion = NotchPendulumMotion()
            var flipped = false
            for _ in 0..<3600 {
                motion.advance(by: 1/120, heat: heat)
                flipped = flipped || cos(motion.state.y) < -0.8
                let p = motion.joints
                try require(abs(hypot(p.x,p.y)-34) < 0.0001 && abs(hypot(p.z-p.x,p.w-p.y)-30.6) < 0.0001,
                    "Both links retain their lengths")
            }
            energies.append(motion.energy)
            trailCounts.append(motion.frame(heat: heat).trail.count)
            try require(abs(motion.energy-NotchPendulumMotion.targetEnergy(heat: heat)) < 0.4,
                "Continuous drive must settle near the requested energy")
            if heat == 1 { try require(flipped, "Fast input must produce full second-link turns") }
        }
        try require(energies[0] < energies[1] && energies[1] < energies[2], "Speed controls energy monotonically")
        try require(trailCounts[0] < trailCounts[1] && trailCounts[1] < trailCounts[2], "Speed controls trail duration")
        let frozen = at120.state, frozenTime = at120.elapsed
        at120.advance(by: 3, heat: 1, reduceMotion: true)
        try require(at120.state == frozen && at120.elapsed == frozenTime, "Reduced motion freezes simulation")
        try require(at120.frame(heat: 1, reduceMotion: true).trail.count <= 1, "Reduced motion removes the moving trail")
        at120.advance(by: .nan, heat: .nan)
        at120.advance(by: -.infinity, heat: 1)
        try require(at120.state == frozen, "Invalid elapsed time cannot corrupt simulation")
        at120.advance(by: 3600, heat: 1)
        try require(at120.elapsed-frozenTime <= 0.100001, "Sleep gaps cannot replay hours of physics")
        for index in 0..<72_000 {
            at120.advance(by: 1/120, heat: index/1200 % 2 == 0 ? 1 : 0)
            try require((0..<4).allSatisfy { at120.state[$0].isFinite } && at120.energy < 60,
                "Ten-minute alternating-load run must remain bounded")
        }
        for _ in 0..<2400 { at120.advance(by: 1/120, heat: 0) }
        try require(abs(at120.energy-2.6) < 0.15, "Returning to idle must shed accumulated energy")

        let renderer = try NotchFlameRenderer()
        let geometry = NotchFlameGeometry(notchWidth: 180, notchHeight: 32, effect: .pendulum)
        let colourPose = NotchPendulumMotion(angles: SIMD2(0.6,-1)).frame(heat: 0, reduceMotion: true)
        let normalColours = try renderer.image(geometry: geometry, time: 0, speed: 90, pendulumFrame: colourPose)
        let changedFirst = try renderer.image(geometry: geometry, time: 0, speed: 90, pendulumFrame: colourPose,
            pendulumConfiguration: .init(firstHex: "#44FF77", secondHex: NotchPendulumConfiguration.standard.secondHex))
        let normalBytes = Array(normalColours.dataProvider!.data! as Data)
        let changedBytes = Array(changedFirst.dataProvider!.data! as Data)
        func colourDifference(_ centre: SIMD2<Float>) -> Int {
            let x = Int((Float(geometry.notch.midX)+centre.x)*2)
            let y = Int((Float(geometry.notchHeight)+36+centre.y)*2)
            return (-4...4).reduce(0) { sum, dy in
                sum + (-4...4).reduce(0) { row, dx in
                    let offset = ((y+dy)*normalColours.width+x+dx)*4
                    return row + (0..<3).reduce(0) { $0+abs(Int(normalBytes[offset+$1])-Int(changedBytes[offset+$1])) }
                }
            }
        }
        let points = colourPose.joints
        try require(colourDifference(SIMD2(points.x/2,points.y/2)) > 200,
            "First colour visibly changes the first rod")
        try require(colourDifference(SIMD2((points.x+points.z)/2,(points.y+points.w)/2)) == 0,
            "First colour must not recolour the second rod")
        for width in [120.0, 180, 220] {
            let shape = NotchFlameGeometry(notchWidth: width, notchHeight: 32, effect: .pendulum)
            for speed in [0.0, 20, 90, 180] {
                let image = try renderer.image(geometry: shape, time: 6.3, speed: speed)
                let pixels = Array(image.dataProvider!.data! as Data)
                var lit = 0
                for y in 0..<image.height {
                    for x in 0..<image.width {
                        let i = (y*image.width+x)*4, alpha = Int(pixels[i+3])
                        try require(Int(max(pixels[i],pixels[i+1],pixels[i+2])) <= alpha+1, "Premultiplied alpha")
                        if x < 2 || x >= image.width-2 || y >= image.height-4 {
                            try require(alpha == 0, "Transparent side and bottom margins")
                        }
                        if y < 60 && x > image.width/2-30 && x < image.width/2+30 {
                            try require(alpha == 0, "Physical notch masks pendulum and trail")
                        }
                        if alpha > 64 { lit += 1 }
                    }
                }
                try require(lit > 100, "Pendulum remains visible, including zero-rate idle")
            }
        }
        let reducedA = try renderer.image(geometry: geometry, time: 0, speed: 180, reduceMotion: true)
        let reducedB = try renderer.image(geometry: geometry, time: 17, speed: 180, reduceMotion: true)
        try require(reducedA.dataProvider!.data! as Data == reducedB.dataProvider!.data! as Data,
            "Reduced-motion stills cannot animate through renderer time")

        let suite = "EmberCat.PendulumCheck.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = NotchFlameSettings(defaults: defaults)
        let preview = try NotchFlamePreviewController(settings: settings, renderer: renderer, effect: .pendulum)
        defer { preview.close() }
        preview.showWindow(nil)
        pump()
        let content = preview.window!.contentView!
        content.layoutSubtreeIfNeeded()
        let controls = descendants(content)
        let views = controls.compactMap { $0 as? NotchFlameMetalView }
        let slider = controls.first { $0.accessibilityIdentifier() == "flame-preview-speed" } as! NSSlider
        let apply = controls.first { $0.accessibilityIdentifier() == "notch-preview-apply-effect" } as! NSButton
        let hint = controls.first { $0.accessibilityIdentifier() == "notch-preview-scope" }!
        let firstHex = controls.first { $0.accessibilityIdentifier() == "pendulum-hex-0" } as! NSTextField
        let secondHex = controls.first { $0.accessibilityIdentifier() == "pendulum-hex-1" } as! NSTextField
        func edit(_ field: NSTextField, _ value: String) {
            field.stringValue = value
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        try require(content.bounds.contains(content.convert(hint.bounds, from: hint)), "Compact panel contains its final hint")
        try require(views.count == 3 && views.allSatisfy { $0.effect == .pendulum }, "Three native pendulum previews")
        slider.doubleValue = 0
        NSApp.sendAction(slider.action!, to: slider.target, from: slider)
        pump(0.8)
        let states = views.map { $0.pendulumMotion.state }
        pump()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(zip(views, states).allSatisfy { $0.0.pendulumMotion.state != $0.1 }, "Idle keeps moving in native views")
        }
        let poseBeforeColours = views.map { $0.pendulumMotion.state }
        edit(firstHex,"#aaeeff")
        edit(secondHex,"#ff9838")
        let colours = NotchPendulumConfiguration(firstHex: "#AAEEFF", secondHex: "#FF9838")
        try require(views.allSatisfy { $0.pendulumConfiguration == colours } && settings.pendulumConfiguration == .standard,
            "Colour edits affect previews until saved")
        try require(zip(views,poseBeforeColours).allSatisfy { $0.0.pendulumMotion.state == $0.1 }, "Recolouring preserves physical state")
        edit(firstHex,"#1")
        try require(!apply.isEnabled && views.allSatisfy { $0.pendulumConfiguration == colours }, "Incomplete hex keeps last valid preview and blocks save")
        edit(firstHex,"#FF9838")
        try require(!apply.isEnabled, "Identical colours cannot be saved")
        edit(firstHex,"#AAEEFF")
        try require(apply.isEnabled, "Valid independent colours enable save")
        let well = controls.first { $0.accessibilityIdentifier() == "pendulum-color-0" } as! NSColorWell
        well.color = NotchFlameBand(minimumSpeed: 0, hex: "#AAEEFF").color
        NSApp.sendAction(well.action!, to: well.target, from: well)
        try require(firstHex.stringValue == "#AAEEFF", "System colour well updates hex and draft")
        NSApp.sendAction(apply.action!, to: apply.target, from: apply)
        try require(settings.isEnabled && NotchFlameSettings(defaults: defaults).effect == .pendulum, "Save and reload effect selection")
        try require(NotchFlameSettings(defaults: defaults).pendulumConfiguration == colours, "Both colours survive settings reload")
        try require(!settings.setPendulumConfiguration(.init(firstHex: "bad", secondHex: "#FF9838")), "Invalid colour data cannot overwrite saved settings")
        edit(firstHex,"#11FF66")
        preview.close()
        try require(views.allSatisfy { !$0.isRendering }, "Closing preview stops every display link")
        preview.showWindow(nil)
        pump()
        try require(views.allSatisfy { $0.pendulumConfiguration == colours }, "Reopening discards unsaved colours and restores saved pair")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(views.allSatisfy(\.isRendering), "Reopening resumes idle")
        }
        let profile = NotchDisplayProfile(screenName: "fixture", screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            notchFrame: nil, scale: 2)
        let controller = NotchFlameController(settings: settings, currentDisplay: { profile })
        defer { controller.shutdown() }
        controller.update(speed: 180)
        pump()
        let panel = NSApp.windows.first { $0.title == "EmberCat · 混沌双摆" }
        try require(panel?.isVisible == true && panel?.ignoresMouseEvents == true, "Live overlay is visible and click-through")
        try require((panel?.contentView as? NotchFlameMetalView)?.pendulumConfiguration == colours, "Live overlay receives saved independent colours")
        settings.isEnabled = false
        pump()
        try require(panel?.isVisible == false, "Disabling effect removes live overlay")

        print("PASS: RK4 conservation, refresh-rate independence, chaos, speed response, 10-minute stability, alpha/notch masks, native preview/save/reopen, live overlay lifecycle")
        print("Energy drift: \(drift); steady energies: \(energies); trail counts: \(trailCounts)")
    }
}
