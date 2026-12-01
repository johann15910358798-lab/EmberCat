import AppKit

/// Two independently editable light colours; the metal chassis stays graphite.
@MainActor
final class NotchPendulumControls: NSStackView, NSTextFieldDelegate {
    private var wells: [NSColorWell] = []
    private var fields: [NSTextField] = []
    private let status = NSTextField(labelWithString: "")
    var onChange: ((NotchPendulumConfiguration?) -> Void)?

    init(configuration: NotchPendulumConfiguration = .standard) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 9
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 860).isActive = true
        let hint = NSTextField(labelWithString: "两节独立配色，灯带、关节与各自光轨同步变化。")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        let reset = NSButton(title: "恢复冰蓝＋琥珀橙", target: self, action: #selector(resetColors))
        reset.controlSize = .small
        reset.setAccessibilityIdentifier("pendulum-colors-reset")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [hint, spacer, reset])
        header.widthAnchor.constraint(equalToConstant: 860).isActive = true
        addArrangedSubview(header)
        let rows = NSStackView()
        rows.spacing = 32
        for index in 0..<2 {
            let name = index == 0 ? "第一节 · 上摆" : "第二节 · 下摆"
            let label = NSTextField(labelWithString: name)
            label.font = .systemFont(ofSize: 13, weight: .medium)
            let well = NSColorWell()
            well.tag = index
            well.supportsAlpha = false
            well.colorWellStyle = .expanded
            well.target = self
            well.action = #selector(changeColor(_:))
            well.pulldownTarget = self
            well.pulldownAction = #selector(chooseColor(_:))
            well.setAccessibilityLabel(name + "颜色")
            well.setAccessibilityIdentifier("pendulum-color-" + String(index))
            well.widthAnchor.constraint(equalToConstant: 62).isActive = true
            well.heightAnchor.constraint(equalToConstant: 26).isActive = true
            let choose = NSButton(title: "选色…", target: self, action: #selector(chooseColor(_:)))
            choose.tag = index
            choose.controlSize = .small
            choose.setAccessibilityIdentifier("pendulum-choose-" + String(index))
            let field = NSTextField()
            field.delegate = self
            field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            field.widthAnchor.constraint(equalToConstant: 96).isActive = true
            field.setAccessibilityLabel(name + "十六进制颜色")
            field.setAccessibilityIdentifier("pendulum-hex-" + String(index))
            let row = NSStackView(views: [label, well, choose, field])
            row.spacing = 10
            row.heightAnchor.constraint(equalToConstant: 32).isActive = true
            rows.addArrangedSubview(row)
            wells.append(well)
            fields.append(field)
        }
        addArrangedSubview(rows)
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.setAccessibilityIdentifier("pendulum-colors-status")
        addArrangedSubview(status)
        reload(configuration)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func reload(_ configuration: NotchPendulumConfiguration) {
        for (index, hex) in [configuration.firstHex, configuration.secondHex].enumerated() {
            fields[index].stringValue = hex
            wells[index].color = NotchFlameBand(minimumSpeed: 0, hex: hex).color
        }
        status.stringValue = "即时预览，点击下方按钮保存。"
        status.textColor = .secondaryLabelColor
    }

    func deactivateColors() { wells.forEach { $0.deactivate() } }

    private func publish() {
        let hexes = fields.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        let draft = NotchPendulumConfiguration(firstHex: hexes[0], secondHex: hexes[1])
        if let error = draft.validationError {
            status.stringValue = error
            status.textColor = .systemRed
            onChange?(nil)
            return
        }
        for index in 0..<2 { wells[index].color = NotchFlameBand(minimumSpeed: 0, hex: hexes[index]).color }
        status.stringValue = "即时预览，点击下方按钮保存。"
        status.textColor = .secondaryLabelColor
        onChange?(draft)
    }

    func controlTextDidChange(_ obj: Notification) { publish() }

    @objc private func changeColor(_ sender: NSColorWell) {
        guard wells.indices.contains(sender.tag), let hex = NotchFlameBand.hex(for: sender.color) else { return }
        fields[sender.tag].stringValue = hex
        publish()
    }

    @objc private func chooseColor(_ sender: NSControl) {
        guard wells.indices.contains(sender.tag) else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSColorPanel.shared.title = sender.tag == 0 ? "第一节摆颜色" : "第二节摆颜色"
        NSColorPanel.shared.isContinuous = true
        wells[sender.tag].activate(true)
        NSColorPanel.shared.makeKeyAndOrderFront(nil)
    }

    @objc private func resetColors() {
        deactivateColors()
        reload(.standard)
        onChange?(.standard)
    }
}
