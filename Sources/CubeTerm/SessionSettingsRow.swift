import AppKit

/// Switch the editor for one face without rewriting its normal startup command.
@MainActor
final class SessionSettingsRow {
    let face: Face
    let command = NSTextField()
    let enabled = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let destination = NSTextField()
    let name = NSTextField()
    let mouse = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let ssh = NSTextField(labelWithString: "SSH")
    private var hasEditedProfile = false

    init(face: Face, y: CGFloat, parent: NSView, delegate: NSTextFieldDelegate) {
        self.face = face
        let label = NSTextField(labelWithString: face.rawValue)
        label.frame = CGRect(x: 22, y: y + 2, width: 60, height: 19)
        enabled.frame = CGRect(x: 101, y: y + 2, width: 20, height: 20)
        command.frame = CGRect(x: 150, y: y, width: 275, height: 24)
        ssh.font = .systemFont(ofSize: 11, weight: .medium)
        ssh.textColor = .secondaryLabelColor
        ssh.frame = CGRect(x: 151, y: y + 3, width: 30, height: 17)
        destination.frame = CGRect(x: 181, y: y, width: 244, height: 24)
        name.frame = CGRect(x: 435, y: y, width: 134, height: 24)
        mouse.frame = CGRect(x: 594, y: y + 2, width: 20, height: 20)
        parent.addSubview(label)
        parent.addSubview(ssh)
        for (control, key, description) in [
            (enabled as NSControl, "tmux", "Use tmux"), (command, "startup", "Startup command"),
            (destination, "target", "SSH destination"), (name, "session", "tmux session name"),
            (mouse, "mouse", "Enable tmux mouse support")
        ] {
            control.identifier = NSUserInterfaceItemIdentifier("\(key).\(face.rawValue)")
            control.setAccessibilityLabel("\(face.rawValue) · \(description)")
            if let input = control as? NSTextField {
                input.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
                input.usesSingleLineMode = true
                input.cell?.isScrollable = true
                input.delegate = delegate
            }
            parent.addSubview(control)
        }
        command.placeholderString = face == .front ? "e.g. ssh user@host" : "No command"
        destination.placeholderString = "Leave blank for this Mac"
        destination.toolTip = "Enter an SSH alias or user@host. For ports and keys, use an alias in ~/.ssh/config."
        enabled.toolTip = "Start or reattach to tmux. Your regular command is saved while tmux is on."
        mouse.toolTip = "Enable mouse support in this session. Drag to resize panes, Option-drag to copy."
    }

    func load(_ commands: StartupCommands) {
        command.stringValue = commands[face] ?? ""
        let profile = commands.tmux[face]
        enabled.state = profile == nil ? .off : .on
        destination.stringValue = profile?.destination ?? ""
        name.stringValue = profile?.name ?? ""
        mouse.state = profile?.mouse == true ? .on : .off
        hasEditedProfile = profile != nil
        updateMode()
    }

    func updateMode() {
        let useTmux = enabled.state == .on
        if useTmux && !hasEditedProfile {
            destination.stringValue = TmuxProfile.suggestedDestination(for: command.stringValue)
            hasEditedProfile = true
        }
        command.isHidden = useTmux
        destination.isHidden = !useTmux
        ssh.isHidden = !useTmux
        name.isEnabled = useTmux
        name.placeholderString = useTmux ? TmuxProfile.defaultName(face) : ""
        mouse.isEnabled = useTmux
    }

    var validationError: String? {
        guard StartupCommands.isValid(command.stringValue) else {
            return "\(face.rawValue) needs a single command line without control characters."
        }
        guard enabled.state == .on else { return nil }
        if !name.stringValue.isEmpty && !TmuxProfile.validName(name.stringValue) {
            return "\(face.rawValue) needs a session name of up to 64 letters, digits, underscores or hyphens. Avoid a leading hyphen."
        }
        if !TmuxProfile.validDestination(destination.stringValue) {
            return "\(face.rawValue) needs an SSH alias or user@host. Leave it blank for this Mac."
        }
        return nil
    }

    var profile: TmuxProfile? {
        guard enabled.state == .on else { return nil }
        return TmuxProfile(face: face, name: name.stringValue, destination: destination.stringValue, mouse: mouse.state == .on)
    }
}
