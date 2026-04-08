import CoreGraphics
import Foundation

/// Host-provided per-frame context for a concrete game runtime.
///
/// Boundary:
/// - Host (`GameEngine`) owns platform integration, sampling and core services.
/// - Game (`GameRuntime`) owns scene organization (SceneStack), routing, and per-frame gameplay decisions.
struct GameHostFrameContext {
    let display: PresentationSystem.DisplayState
    let viewportLayout: ViewportSystem.ViewportLayout
    let rawInput: InputSystem.InputSnapshot

    /// Centralized asset system (Scheme C).
    let assets: AssetManager

    let ui: ImmediateUI
    let fontAtlas: CoreTextFontAtlas

    /// Platform request: orientation lock (immediate effect).
    let requestOrientationLock: (PresentationSystem.OrientationLock) -> Void

    /// Platform request: pointer capture (immediate effect).
    let requestPointerCapture: (PresentationSystem.PointerCaptureMode) -> Void

    /// Request a GPU-based pick on the next render submission.
    ///
    /// Note: results are delivered asynchronously and can be retrieved in a later frame via `takeLatestPickResults`.
    let requestPick: (RenderPickRequest) -> Void

    /// Retrieve and clear all completed pick results (if any).
    let takeLatestPickResults: () -> [RenderPickResult]
}

/// The root object that represents a concrete game runtime built on the engine.
///
/// Responsibilities:
/// - Own scene organization (SceneStack), menus, routing, and global gameplay state.
/// - Consume host input/presentation facts and produce a renderer-facing `RenderFrame` per tick.
protocol GameRuntime: AnyObject {
    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame
    func onFocusLost()
}
