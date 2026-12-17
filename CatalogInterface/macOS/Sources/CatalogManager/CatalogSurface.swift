import AppKit
import RiveRuntime
import SwiftUI

struct CatalogSurfaceRepresentable: NSViewRepresentable {
    @ObservedObject var store: CatalogStore
    func makeNSView(context: Context) -> CatalogSurface { CatalogSurface(store: store) }
    func updateNSView(_ nsView: CatalogSurface, context: Context) { nsView.synchronize() }
}

@MainActor
final class CatalogSurface: NSView, RiveUIViewDelegate {
    let interfaceView = RiveUIView(rive: nil)
    let previewView = RiveUIView(rive: nil)
    let webPreviewView = CatalogWebPreviewView(frame: .zero)
    private let store: CatalogStore
    private weak var sizedWindow: NSWindow?

    init(store: CatalogStore) {
        self.store = store
        super.init(frame: .zero)
        wantsLayer = true
        interfaceView.wantsLayer = true
        interfaceView.delegate = self
        previewView.delegate = self
        previewView.isOpaque = false
        previewView.wantsLayer = true
        previewView.layer?.masksToBounds = true
        previewView.isHidden = true
        webPreviewView.wantsLayer = true
        webPreviewView.layer?.masksToBounds = true
        webPreviewView.isHidden = true
        webPreviewView.onError = { [weak store] message in
            store?.reportPreviewError(CatalogFailure(message: message))
        }
        store.webPreviewCommandHandler = { [weak webPreviewView] command in
            webPreviewView?.send(command)
        }
        addSubview(interfaceView)
        addSubview(previewView)
        addSubview(webPreviewView)
        synchronize()
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); synchronize() }
    func synchronize() {
        interfaceView.rive = store.interface
        previewView.rive = store.preview
        previewView.isHidden = (store.preview == nil || store.webEngine)
        webPreviewView.update(configuration: store.webPreviewConfig)
        webPreviewView.isHidden = (store.webPreviewConfig == nil || !store.webEngine)
        if store.interface != nil, let window, sizedWindow !== window {
            sizedWindow = window
            window.setContentSize(store.canvasSize)
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        positionPreviewView()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        interfaceView.frame = bounds
        positionPreviewView()
    }

    private func positionPreviewView() {
        let screen = store.rect("screen")
        let scale = min(bounds.width / store.canvasSize.width, bounds.height / store.canvasSize.height)
        guard scale > 0, screen.width > 0, screen.height > 0 else {
            previewView.frame = .zero
            webPreviewView.frame = .zero
            return
        }
        let origin = CGPoint(
            x: (bounds.width - store.canvasSize.width * scale) / 2,
            y: (bounds.height - store.canvasSize.height * scale) / 2
        )
        let targetFrame = CGRect(
            x: origin.x + screen.minX * scale,
            y: origin.y + (store.canvasSize.height - screen.maxY) * scale,
            width: screen.width * scale,
            height: screen.height * scale
        )
        previewView.frame = targetFrame
        previewView.layer?.cornerRadius = 16 * scale
        webPreviewView.frame = targetFrame
        webPreviewView.layer?.cornerRadius = 16 * scale
    }

    override func scrollWheel(with event: NSEvent) {
        let scale = min(bounds.width / store.canvasSize.width, bounds.height / store.canvasSize.height)
        guard scale > 0 else { return }
        let location = convert(event.locationInWindow, from: nil)
        let origin = CGPoint(x: (bounds.width - store.canvasSize.width * scale) / 2,
                             y: (bounds.height - store.canvasSize.height * scale) / 2)
        let point = CGPoint(x: (location.x - origin.x) / scale,
                            y: (bounds.height - location.y - origin.y) / scale)
        store.scroll(by: event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 20) / scale, at: point)
    }
    func view(_ view: RiveUIView, didReceiveError error: RiveUIViewError) {
        if view === previewView {
            store.reportPreviewError(error)
        } else {
            store.report(error)
        }
    }
}
