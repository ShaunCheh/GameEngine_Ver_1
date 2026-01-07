//
//  IOSPlatformInputBackend.swift
//  GameEngine_Ver_1
//
//  Created by Shaun on 2026/1/7.
//

#if os(iOS)
import UIKit

public final class iOSPlatformBackend: NSObject, PPlatformInputBackend {
    private weak var sink: InputEventSink?
    private weak var view: UIView?

    // 记录每根手指上一次位置，用于计算 delta（如果你选择输出 pointerDelta）
    private var lastTouchPos: [Int: CGPoint] = [:]

    public init(view: UIView, sink: InputEventSink) {
        self.view = view
        self.sink = sink
        super.init()

        // 让 view 接收触摸
        view.isMultipleTouchEnabled = true
    }

    public func start() { /* iOS: 触摸事件由 responder 链驱动 */ }
    public func stop()  { }

    public func onFocusLost() { lastTouchPos.removeAll() }
    public func onFocusGained() { }

    // 由一个自定义 GameView 调用这些方法更常见（见下）
    fileprivate func handleTouchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = touch.hash
            let p = touch.location(in: view)
            lastTouchPos[id] = p
            sink?.ingest(event: .touchBegan(id: id, x: Double(p.x), y: Double(p.y), timestamp: touch.timestamp))
        }
    }

    fileprivate func handleTouchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = touch.hash

            // coalesced touches: 一次 move 事件内可能包含多个更高频采样点
            let samples = (event?.coalescedTouches(for: touch)) ?? [touch]

            for sample in samples {
                let p = sample.location(in: view)
                sink?.ingest(event: .touchMoved(id: id, x: Double(p.x), y: Double(p.y), timestamp: sample.timestamp))
            }
        }
    }

    fileprivate func handleTouchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = touch.hash
            let p = touch.location(in: view)
            lastTouchPos[id] = nil
            sink?.ingest(event: .touchEnded(id: id, x: Double(p.x), y: Double(p.y), timestamp: touch.timestamp))
        }
    }
}
#endif
