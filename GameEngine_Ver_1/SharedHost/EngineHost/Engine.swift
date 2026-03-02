//
//  Engine.swift
//  GameEngine_Ver_1
//
//  Created by Shaun on 2026/1/7.
//

import Foundation // TimeInterval
import QuartzCore // CACurrentMediaTime
import MetalKit


final class Engine {
    private let input: InputFrameSampler

    private var lastTime: TimeInterval = CACurrentMediaTime()
    private var accumulator: Double = 0

    private let fixedDt: Double = 1.0 / 100.0 // 100Hz simulation tick
    private let maxRealDtClamp: Double = 0.1  // prevent huge dt after pause/breakpoint
    private let maxSimStepsPerRender: Int = 8 // prevent spiral of death

    private var renderFrameId: UInt64 = 0
    private var simTickId: UInt64 = 0

    init(input: InputFrameSampler = InputFrameSampler()) {
        self.input = input
    }

    func tickRenderFrame(now: TimeInterval) {
        print("===== Engine tickRenderFrame =====\n")
        var realDt = now - lastTime
        lastTime = now
        if realDt < 0 { realDt = 0 }
        if realDt > maxRealDtClamp { realDt = maxRealDtClamp }

        // 1) Render-input commit（用于低延迟的渲染侧消费，比如 camera look / UI 指针）
        renderFrameId &+= 1
        let renderSnap = input.commit(clock: .render, frameId: renderFrameId, timestamp: now)
        _ = renderSnap

        // Render-phase work goes here (camera look, etc.)

        accumulator += realDt
        var steps = 0
        while accumulator >= fixedDt && steps < maxSimStepsPerRender {
            steps += 1

            // 2) Sim-input commit（仿真尚未实现：当前仅对齐输入窗口的 drain 语义，先不消费 simSnap）
            simTickId &+= 1
            let simSnap = input.commit(clock: .sim, frameId: simTickId, timestamp: now)
            _ = simSnap

            // Fixed-step simulation work goes here
            accumulator -= fixedDt
        }

        // Render using current (or interpolated) state goes here
        // let alpha = min(max(accumulator / fixedDt, 0), 1) // optional interpolation factor
    }

    func onFocusLost() {
        input.resetAll()
    }
}

final class LegacyEngineLoop: NSObject, MTKViewDelegate {
    private let engine: Engine

    init(engine: Engine) {
        self.engine = engine
        super.init()
    }

    func draw(in view: MTKView) {
        engine.tickRenderFrame(now: CACurrentMediaTime())
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}
