import CoreGraphics
import Foundation

/// Host-provided per-frame context for a concrete game instance.
///
/// Boundary:
/// - Host (`EngineRuntime`) owns platform integration, sampling and core services.
/// - Game (`GameInstance`) owns scene organization (SceneStack), routing, and per-frame gameplay decisions.
struct GameHostFrameContext {
    let display: PresentationSystem.DisplayState
    let viewportLayout: ViewportSystem.ViewportLayout
    let rawInput: InputSystem.InputSnapshot

    let ui: ImmediateUI
    let fontAtlas: CoreTextFontAtlas

    /// Platform request: orientation lock (immediate effect).
    let requestOrientationLock: (PresentationSystem.OrientationLock) -> Void

    /// Platform request: pointer capture (immediate effect).
    let requestPointerCapture: (PresentationSystem.PointerCaptureMode) -> Void

    /// Request a GPU-based pick on the next render submission.
    ///
    /// Note: result is delivered asynchronously and can be retrieved in a later frame via `takeLatestPickResult`.
    let requestPick: (RenderPickRequest) -> Void

    /// Retrieve and clear the latest completed pick result (if any).
    let takeLatestPickResult: () -> RenderPickResult?
}

/// The root object that represents a concrete game built on the engine.
///
/// Responsibilities:
/// - Own scene organization (SceneStack), menus, routing, and global gameplay state.
/// - Consume host input/presentation facts and produce a renderer-facing `RenderFrame` per tick.
protocol GameInstance: AnyObject {
    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame
    func onFocusLost()
}

