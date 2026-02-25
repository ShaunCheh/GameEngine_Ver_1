#if os(iOS)
import Foundation
import GameController

/// iOS virtual controller (GCVirtualController) -> engine input bridge.
///
/// - Presents Apple's system on-screen controller.
/// - Maps selected controller elements to engine `pressedKeys` (key codes).
/// - Keeps all logic platform-contained (no changes to renderer/UI layers).
@available(iOS 15.0, *)
final class IOSVirtualControllerManager {

    struct KeyCodes: Equatable {
        var moveLeft: InputSystem.KeyCode
        var moveRight: InputSystem.KeyCode
        var moveForward: InputSystem.KeyCode
        var moveBackward: InputSystem.KeyCode
        var jump: InputSystem.KeyCode
        var toggleThirdPerson: InputSystem.KeyCode

        /// Default mapping uses the existing in-engine key codes already consumed by gameplay systems.
        /// (Historically these matched macOS key codes; on iOS they act as engine-internal action codes.)
        static let `default` = KeyCodes(
            moveLeft: 0,       // A
            moveRight: 2,      // D
            moveForward: 13,   // W
            moveBackward: 1,   // S
            jump: 49,          // Space
            toggleThirdPerson: 17 // T
        )
    }

    private let keyCodes: KeyCodes
    private let setKey: (InputSystem.KeyCode, Bool) -> Void
    private let publishInputDirty: (() -> Void)?

    private var virtualController: GCVirtualController?

    init(
        keyCodes: KeyCodes = .default,
        setKey: @escaping (InputSystem.KeyCode, Bool) -> Void,
        publishInputDirty: (() -> Void)? = nil
    ) {
        self.keyCodes = keyCodes
        self.setKey = setKey
        self.publishInputDirty = publishInputDirty
    }

    func connect() {
        // Avoid duplicating connections across view appear cycles.
        guard virtualController == nil else { return }

        let cfg = GCVirtualController.Configuration()
        cfg.elements = Set([
            GCInputDirectionPad,
            GCInputButtonA,
            GCInputButtonY,
        ])

        let vc = GCVirtualController(configuration: cfg)
        virtualController = vc

        vc.connect { [weak self] error in
            guard let self else { return }
            if let error {
                print("[IOSVirtualController] connect failed: \(error)")
                self.virtualController = nil
                return
            }
            self.bindHandlers()
        }
    }

    func disconnect() {
        clearAllMappedKeys()
        unbindHandlers()
        virtualController?.disconnect()
        virtualController = nil
    }

    func clearAllMappedKeys() {
        // Defensive: ensure we never leave a key "stuck" down across lifecycle transitions.
        setKey(keyCodes.moveLeft, false)
        setKey(keyCodes.moveRight, false)
        setKey(keyCodes.moveForward, false)
        setKey(keyCodes.moveBackward, false)
        setKey(keyCodes.jump, false)
        setKey(keyCodes.toggleThirdPerson, false)
        publishInputDirty?()
    }

    private func bindHandlers() {
        guard let controller = virtualController?.controller else { return }

        // Prefer extended gamepad if available.
        if let eg = controller.extendedGamepad {
            bind(dpad: eg.dpad)
            bind(button: eg.buttonA, key: keyCodes.jump)
            bind(button: eg.buttonY, key: keyCodes.toggleThirdPerson)
            return
        }

        // Fallback: micro gamepad (some environments may expose this profile).
        if let mg = controller.microGamepad {
            bind(dpad: mg.dpad)
            bind(button: mg.buttonA, key: keyCodes.jump)
            // microGamepad does not have buttonY; use X as a reasonable fallback.
            bind(button: mg.buttonX, key: keyCodes.toggleThirdPerson)
            return
        }

        print("[IOSVirtualController] unsupported controller profile (no extended/micro gamepad)")
    }

    private func unbindHandlers() {
        guard let controller = virtualController?.controller else { return }

        if let eg = controller.extendedGamepad {
            unbind(dpad: eg.dpad)
            unbind(button: eg.buttonA)
            unbind(button: eg.buttonY)
        }

        if let mg = controller.microGamepad {
            unbind(dpad: mg.dpad)
            unbind(button: mg.buttonA)
            unbind(button: mg.buttonX)
        }
    }

    private func bind(dpad: GCControllerDirectionPad) {
        bind(button: dpad.left, key: keyCodes.moveLeft)
        bind(button: dpad.right, key: keyCodes.moveRight)
        bind(button: dpad.up, key: keyCodes.moveForward)
        bind(button: dpad.down, key: keyCodes.moveBackward)
    }

    private func unbind(dpad: GCControllerDirectionPad) {
        unbind(button: dpad.left)
        unbind(button: dpad.right)
        unbind(button: dpad.up)
        unbind(button: dpad.down)
    }

    private func bind(button: GCControllerButtonInput, key: InputSystem.KeyCode) {
        button.pressedChangedHandler = { [weak self] _btn, _value, pressed in
            guard let self else { return }
            self.setKey(key, pressed)
            self.publishInputDirty?()
        }
    }

    private func unbind(button: GCControllerButtonInput) {
        button.pressedChangedHandler = nil
    }
}
#endif

