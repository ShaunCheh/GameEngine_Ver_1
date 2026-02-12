//
//  PresentationCore.swift
//  GameEngine_Ver_1
//
//  Created by ShaunCheh on 10/1/2026.
//

import Foundation
import UIKit


struct EdgeInsets2D: Equatable {
    var top: CGFloat=0,
        left: CGFloat=0,
        bottom: CGFloat=0,
        right: CGFloat=0
}

enum Orientation2D: Equatable {
    case unkown, portrait, landscape
}

struct DisplayState: Equatable {
    var windowLogicalSize: CGSize
    var scale: CGFloat
    var safeAreaInsets: EdgeInsets2D
    var orientation: Orientation2D
}

final class PresentationSystem {
    private(set) var state: DisplayState
    
    init(state: DisplayState) {
        self.state = state
    }
    
    func update(_ newState: DisplayState) {
        guard newState != state else { return }
        let old = state
        state = newState
        print("new state\(state)")
    }
}


// MARK: Protocol
enum RequestResult { case ok, unsupported, failed(String) }
enum OrientationLock { case unlock, portraitOnly, landscapeOnly }
protocol OrientationHost: AnyObject {
    func requestSupportOrientationsUpdate()
}
protocol iOSPresentationBackend: AnyObject {
    func bind(view: UIView, orientationHost: OrientationHost?)
    func unbind()
    
    func onViewDidLayout()
    
    func requestOrientationLock(_ lock: OrientationLock) -> RequestResult
}


// MARK: iOS backend

final class DefaultiOSPresentationBackend: iOSPresentationBackend {
    private weak var view: UIView?
    private weak var orientationHost: OrientationHost?
    private let presentationSystem: PresentationSystem
    
    init(presentationSystem: PresentationSystem) {
        self.presentationSystem = presentationSystem
    }
    
    func bind(view: UIView, orientationHost: OrientationHost?) {
        self.view = view
        self.orientationHost = orientationHost
        resampleAndUpdate()
    }
    
    func unbind() {
        view = nil
        orientationHost = nil
    }
    
    func onViewDidLayout() {
        resampleAndUpdate()
    }
    
    func requestOrientationLock(_ lock: OrientationLock) -> RequestResult {
        guard let ws = (view?.window?.windowScene) else { return .failed("No UIWindowScene")}
        
        orientationHost?.requestSupportOrientationsUpdate()
        
        if #available(iOS 16.0, *) {
            return .ok
        } else {
            return .unsupported
        }
    }
    
    private func resampleAndUpdate() {
        guard let view else { return }
        let logical = view.bounds.size
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let safe = view.safeAreaInsets
        
        let o: Orientation2D = {
            let ws = view.window?.windowScene
            switch ws?.interfaceOrientation {
            case .some(.portrait), .some(.portraitUpsideDown):  return .portrait
            case .some(.landscapeLeft), .some(.landscapeRight): return .landscape
            default: return .unkown
            }
        }()
        
        let state = DisplayState(
            windowLogicalSize: logical,
            scale: scale,
            safeAreaInsets: .init(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right),
            orientation: o
        )
        
        presentationSystem.update(state)
    }
}
