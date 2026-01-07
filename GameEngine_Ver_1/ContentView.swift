//
//  ContentView.swift
//  GameEngine_Ver_1
//
//  说明：
//  - iOS / iPadOS / visionOS：使用 UIKit + UIViewController（不依赖 SwiftUI）
//  - macOS：使用 AppKit + NSViewController（不依赖 SwiftUI）
//
//  Created by Shaun on 2026/1/7.
//

#if canImport(UIKit) && !os(watchOS)
import UIKit

final class RootViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = "Hello, world!"
        label.font = .systemFont(ofSize: 24, weight: .semibold)
        label.textColor = .label
        label.numberOfLines = 0
        label.textAlignment = .center

        view.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }
}
#endif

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
