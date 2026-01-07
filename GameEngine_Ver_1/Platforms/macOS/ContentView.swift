//
//  ContentView.swift
//  GameEngine_Ver_1
//
//  macOS：
//  - 纯 AppKit 内容控制器（不依赖 SwiftUI）
//  - 提供 preferredContentSize，避免窗口内容区尺寸塌缩
//
//  Created by Shaun on 2026/1/7.
//

#if os(macOS)
import AppKit

final class MainViewController: NSViewController {
    override func loadView() {
        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 540))
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view = rootView
        preferredContentSize = NSSize(width: 960, height: 540)

        let label = NSTextField(labelWithString: "Hello, world!")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        label.textColor = NSColor.labelColor

        rootView.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: rootView.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: rootView.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: rootView.trailingAnchor, constant: -24),
        ])
    }
}
#endif


