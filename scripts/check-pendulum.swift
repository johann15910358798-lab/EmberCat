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
                } else if let index = CommandLine.arguments.firstIndex(of: "--benchmark"),
                          CommandLine.arguments.count > index+1 {
                    try PendulumCheck.benchmark(to: CommandLine.arguments[index+1])
                    exit(0)
                } else {
                    try PendulumCheck.run()
                    exit(0)
                }
            } catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        CommandLine.arguments.contains("--interactive")
    }
}

@main
struct PendulumCheck {
    @MainActor static func benchmark(to path: String) throws {
        func pump(_ seconds: Double) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                autoreleasepool { RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.1))) }
            }
        }
        func cpu() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec)/1_000_000
        }
        func footprint() -> Double {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info)/MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return result == KERN_SUCCESS ? Double(info.phys_footprint)/1_048_576 : -1
        }
        let renderer = try NotchFlameRenderer()
        var records: [[String: Any]] = []
        for count in [1, 3] {
            let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: count*220, height: 190),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            var views: [NotchFlameMetalView] = []
            for index in 0..<count {
                let view = try NotchFlameMetalView(geometry: .init(notchWidth: 180, notchHeight: 32, effect: .pendulum),
                    renderer: renderer, isPreview: count > 1, reduceMotion: { false })
                view.frame.origin = CGPoint(x: index*220, y: 0)
                window.contentView!.addSubview(view)
                views.append(view)
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            for speed in [0.0, 180] {
                views.forEach { $0.setSpeed(speed) }
                pump(2)
                let firstCPU = cpu(), start = ProcessInfo.processInfo.systemUptime
                let frames = views.map(\.renderedFrameCount)
                let firstMemory = footprint()
                pump(8)
                let elapsed = ProcessInfo.processInfo.systemUptime-start
                records.append(["views": count, "speed": speed, "seconds": elapsed,
                    "cpuPercent": (cpu()-firstCPU)/elapsed*100,
                    "footprintMiB": footprint(), "memoryGrowthMiB": footprint()-firstMemory,
                    "fpsPerView": zip(views,frames).map { Double($0.0.renderedFrameCount-$0.1)/elapsed },
                    "requestedFPS": views.map(\.preferredFramesPerSecond)])
            }
            window.orderOut(nil)
            pump(1)
            let hiddenCPU = cpu(), hiddenFrames = views.map(\.renderedFrameCount)
            pump(2)
            records.append(["views": count, "hidden": true, "cpuPercent": (cpu()-hiddenCPU)/2*100,
                "frames": zip(views,hiddenFrames).map { $0.0.renderedFrameCount-$0.1 }])
            views.forEach { $0.stop(); $0.removeFromSuperview() }
            window.close()
        }
        let data = try JSONSerialization.data(withJSONObject: ["scenarios": records,
            "screenHz": NSScreen.main?.maximumFramesPerSecond ?? 0,
            "scale": NSScreen.main?.backingScaleFactor ?? 0], options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: path))
        print(String(decoding: data, as: UTF8.self))
    }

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

        // A small displacement falls towards the top of the screen, not down
        // from a hanging cable. Verify actual motion with the drive disabled.
        var gravity = NotchPendulumMotion(angles: SIMD2(0.3,0.3))
        let initialTipY = gravity.joints.w
        for _ in 0..<30 { gravity.advance(by: 1/120, heat: 1, driven: false) }
        try require(gravity.joints.y < 0 && gravity.joints.w < initialTipY,
            "Gravity accelerates displaced arms upwards on screen")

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

        // Verify chaos under the actual driven default pose, not just a special undriven seed.
        var drivenA = NotchPendulumMotion(), drivenB = NotchPendulumMotion(angles: SIMD2(0.850001,-0.65))
        var turns = [0,0], reversals = [0,0], previousDirection = [0.0,0.0]
        var rotation = [0.0,0.0], lastTurn = [0.0,0.0]
        for _ in 0..<3600 {
            let previous = drivenA.state
            drivenA.advance(by: 1/120, heat: 1)
            drivenB.advance(by: 1/120, heat: 1)
            for arm in 0..<2 {
                // Unwrap continuously: crossing the -pi/pi boundary alone is
                // not evidence of a complete revolution.
                rotation[arm] += (drivenA.state[arm]-previous[arm]).remainder(dividingBy: 2 * .pi)
                if abs(rotation[arm]-lastTurn[arm]) >= 2 * .pi {
                    turns[arm] += 1
                    lastTurn[arm] = rotation[arm]
                }
                let velocity = drivenA.state[arm+2]
                if abs(velocity) > 0.5 {
                    let direction = velocity > 0 ? 1.0 : -1.0
                    if previousDirection[arm] != 0 && direction != previousDirection[arm] { reversals[arm] += 1 }
                    previousDirection[arm] = direction
                }
            }
        }
        try require(turns.allSatisfy { $0 >= 2 } && reversals.allSatisfy { $0 >= 2 },
            "Both arms must complete full revolutions AND reverse under active drive")
        print("Active 30-second full turns: \(turns); reversals: \(reversals)")
        try require(distance(drivenA.state, drivenB.state) > 0.1, "Driven default motion must retain sensitivity to initial conditions")

        var energies: [Double] = [], trailCounts: [Int] = []
        for heat in [0.0, 0.4, 1.0] {
            var motion = NotchPendulumMotion()
            var completeTurns = [false,false], travel = [0.0,0.0]
            for _ in 0..<7200 {
                let previous = motion.state
                motion.advance(by: 1/120, heat: heat)
                for arm in 0..<2 {
                    travel[arm] += (motion.state[arm]-previous[arm]).remainder(dividingBy: 2 * .pi)
                    completeTurns[arm] = completeTurns[arm] || abs(travel[arm]) >= 2 * .pi
                }
                let p = motion.joints
                try require(abs(hypot(p.x,p.y)-27.2) < 0.0001 && abs(hypot(p.z-p.x,p.w-p.y)-35.7) < 0.0001,
                    "Eccentric bearings retain their rigid offsets")
            }
            energies.append(motion.energy)
            trailCounts.append(motion.frame(heat: heat).trail.count)
            try require(abs(motion.energy-NotchPendulumMotion.targetEnergy(heat: heat)) < 0.4,
                "Continuous drive must settle near the requested energy")
            try require(completeTurns.allSatisfy { $0 }, "Both arms can complete a full revolution at every speed, including idle")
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
        try require(abs(at120.energy-NotchPendulumMotion.targetEnergy(heat: 0)) < 0.15, "Returning to idle settles to sustained slow tumbling")

        let renderer = try NotchFlameRenderer()
        let geometry = NotchFlameGeometry(notchWidth: 180, notchHeight: 32, effect: .pendulum)
        let colourPose = NotchPendulumMotion(angles: SIMD2(.pi-0.6,.pi+1)).frame(heat: 0, reduceMotion: true)
        let normalColours = try renderer.image(geometry: geometry, time: 0, speed: 90, pendulumFrame: colourPose)
        let changedFirst = try renderer.image(geometry: geometry, time: 0, speed: 90, pendulumFrame: colourPose,
            pendulumConfiguration: .init(firstHex: "#44FF77", secondHex: NotchPendulumConfiguration.standard.secondHex))
        let normalBytes = Array(normalColours.dataProvider!.data! as Data)
        let changedBytes = Array(changedFirst.dataProvider!.data! as Data)
        func colourDifference(_ centre: SIMD2<Float>) -> Int {
            let x = Int((Float(geometry.notch.midX)+centre.x*Float(geometry.pendulumVisualScale))*2)
            let y = Int((Float(geometry.pendulumPivot.y)+centre.y*Float(geometry.pendulumVisualScale))*2)
            return (-2...2).reduce(0) { sum, dy in
                sum + (-2...2).reduce(0) { row, dx in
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
        let sideways = NotchPendulumMotion(angles: SIMD2(.pi/2,.pi/2)).frame(heat: 0, reduceMotion: true)
        let supported = try renderer.image(geometry: geometry, time: 0, speed: 0, pendulumFrame: sideways)
        let supportBytes = Array(supported.dataProvider!.data! as Data)
        let supportX = Int(geometry.pendulumPivot.x*2)
        // A fixed straight support continuously joins the notch and bearing.
        for y in Int((geometry.notchHeight+3)*2)..<Int((geometry.pendulumPivot.y-4)*2) {
            let visibleWidth = ((supportX-3)...(supportX+3)).filter {
                supportBytes[(y*supported.width+$0)*4+3] > 15
            }.count
            try require(visibleWidth >= 1, "Straight support must remain visibly connected to the notch")
        }
        for width in [120.0, 180, 220] {
            let shape = NotchFlameGeometry(notchWidth: width, notchHeight: 32, effect: .pendulum)
            // Check the entire two-angle configuration space, rather than a few
            // stills that can miss the outer tip's closest approach to the notch.
            for first in stride(from: 0.0, to: 2*Double.pi, by: Double.pi/18) {
                for second in stride(from: 0.0, to: 2*Double.pi, by: Double.pi/18) {
                    let points = NotchPendulumMotion(angles: SIMD2(first,second)).joints
                    let centres = [SIMD2<Float>.zero,
                        SIMD2(points.x,points.y)*(-0.35/0.8),
                        SIMD2(points.x,points.y)*(1.15/0.8),
                        SIMD2(points.x,points.y),
                        SIMD2(points.x,points.y)-(SIMD2(points.z,points.w)-SIMD2(points.x,points.y))*(0.5/1.05),
                        SIMD2(points.z,points.w)]
                    for centre in centres {
                        let x = shape.pendulumPivot.x+CGFloat(centre.x)*shape.pendulumVisualScale
                        let y = shape.pendulumPivot.y+CGFloat(centre.y)*shape.pendulumVisualScale
                        let margin = 10*shape.pendulumVisualScale
                        try require(y-margin >= shape.notchHeight+3.99
                            && x-margin > 4 && x+margin < shape.size.width-4
                            && y+margin < shape.size.height-5,
                            "Every arm, hub and glow fits outside the notch throughout full rotations")
                    }
                }
            }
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

        // The shared renderer releases other effects' textures when switching.
        // Recreate them and compare actual GPU output, including hamster atlases.
        for effect in [NotchEffectStyle.matrix, .lightning] {
            let other = NotchFlameGeometry(notchWidth: 180, notchHeight: 32, effect: effect)
            let before = try renderer.image(geometry: other, time: 4.2, speed: 90)
            _ = try renderer.image(geometry: geometry, time: 4.2, speed: 90)
            let after = try renderer.image(geometry: other, time: 4.2, speed: 90)
            try require(before.dataProvider!.data! as Data == after.dataProvider!.data! as Data,
                "Switching away and back recreates identical \(effect.rawValue) textures")
        }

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
        try require(views.allSatisfy { $0.preferredFramesPerSecond <= 30 }, "Three previews cap work even at high output")
        slider.doubleValue = 0
        NSApp.sendAction(slider.action!, to: slider.target, from: slider)
        pump(0.8)
        try require(views.allSatisfy { $0.preferredFramesPerSecond <= 30 }, "Idle pendulums cap cadence at 30 Hz")
        views.forEach { $0.refreshDisplay(maximumFramesPerSecond: 120) }
        try require(views.allSatisfy { $0.preferredFramesPerSecond <= 30 }, "ProMotion does not triple idle work")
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
        preview.window!.orderOut(nil)
        pump()
        let hiddenFrames = views.map(\.renderedFrameCount)
        pump()
        try require(views.allSatisfy { !$0.isRendering }
            && zip(views,hiddenFrames).allSatisfy { $0.0.renderedFrameCount == $0.1 },
            "Hidden previews stop display links and frame submission")
        preview.window!.makeKeyAndOrderFront(nil)
        pump()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(views.allSatisfy(\.isRendering), "Showing the window resumes paused previews")
        }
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
