import Foundation

/// Host-provided per-frame context for MotionEditor runtimes.
///
/// Boundary:
/// - Host (`MotionEditorEngine`) owns platform integration, sampling and core services.
/// - Runtime (`MotionEditorRuntime`) owns editor state and produces a renderer-facing `RenderFrame` per tick.
struct MotionEditorHostFrameContext {
    let display: PresentationSystem.DisplayState
    let viewportLayout: ViewportSystem.ViewportLayout
    let rawInput: InputSystem.InputSnapshot

    /// Centralized asset system (Scheme C).
    let assets: AssetManager

    /// Tool UI state/event queue (native UIView/NSView panels feed into this).
    let tools: MotionEditorToolState

    /// Platform request: pointer capture (immediate effect).
    let requestPointerCapture: (PresentationSystem.PointerCaptureMode) -> Void

    /// Request a GPU-based pick on the next render submission.
    let requestPick: (RenderPickRequest) -> Void

    /// Retrieve and clear all completed pick results (if any).
    let takeLatestPickResults: () -> [RenderPickResult]
}

/// MotionEditor runtime interface.
///
/// Notes:
/// - The host guarantees input sampling + service lifetimes.
/// - Implementations must treat `onFocusLost()` as a cue to reset editor interaction state.
protocol MotionEditorRuntime: AnyObject {
    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame
    func onFocusLost()
}

