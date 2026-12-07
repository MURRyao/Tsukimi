import AppKit
import CoreGraphics
import ScreenCaptureKit

protocol RegionSelectionService {
    func selectRegion() async throws -> CGRect
}

@available(macOS 14.0, *)
final class NativeScreenCaptureService: ScreenCaptureService {
    private let storage: FileStorageService
    private let regionSelectionService: RegionSelectionService
    private let fallback: ScreenCaptureService?

    init(
        storage: FileStorageService,
        regionSelectionService: RegionSelectionService = OverlayRegionSelectionService(),
        fallback: ScreenCaptureService? = nil
    ) {
        self.storage = storage
        self.regionSelectionService = regionSelectionService
        self.fallback = fallback
    }

    func captureArea() async throws -> ScreenCaptureResult {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenCaptureError.screenRecordingPermissionRequired
        }

        let selectedRect = try await regionSelectionService.selectRegion()
        try? await Task.sleep(for: .milliseconds(90))

        do {
            return try await capture(selectedRect: selectedRect)
        } catch {
            if let fallback {
                return try await fallback.captureArea(rect: selectedRect)
            }

            throw error
        }
    }

    private func capture(selectedRect: CGRect) async throws -> ScreenCaptureResult {
        let rect = selectedRect.standardized
        guard rect.width >= 1, rect.height >= 1 else {
            throw ScreenCaptureError.cancelled
        }

        let displayIDs = NSScreen.screens.compactMap { screen -> CGDirectDisplayID? in
            guard let displayID = screen.displayID else { return nil }
            let intersection = screen.frame.intersection(rect)
            guard intersection.width > 0, intersection.height > 0 else { return nil }
            return displayID
        }

        guard !displayIDs.isEmpty else {
            throw ScreenCaptureError.nativeCaptureFailed
        }

        let captureRect = convertToSCKSpace(rect)

        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { displayIDs.contains($0.displayID) }) else {
            throw ScreenCaptureError.nativeCaptureFailed
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        let intersection = display.frame.intersection(captureRect)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            throw ScreenCaptureError.nativeCaptureFailed
        }
        config.sourceRect = CGRect(
            x: intersection.minX - display.frame.minX,
            y: intersection.minY - display.frame.minY,
            width: intersection.width,
            height: intersection.height
        )
        let pixelScale = CGFloat(filter.pointPixelScale)
        config.width = max(1, Int((intersection.width * pixelScale).rounded()))
        config.height = max(1, Int((intersection.height * pixelScale).rounded()))

        let outputImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let pngData = NSBitmapImageRep(cgImage: outputImage).representation(using: .png, properties: [:]) else {
            throw ScreenCaptureError.nativeCaptureFailed
        }

        let outputURL = try storage.makeScreenshotFileURL()
        try pngData.write(to: outputURL, options: .atomic)
        let scale = CGFloat(outputImage.width) / intersection.width

        return ScreenCaptureResult(
            fileURL: outputURL,
            backend: .native,
            pixelSize: CGSize(width: outputImage.width, height: outputImage.height),
            scale: scale,
            displayIDs: displayIDs,
            selectedRect: rect
        )
    }

    private func convertToSCKSpace(_ appKitRect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return convertAppKitRectToSCKSpace(appKitRect, primaryHeight: primaryHeight)
    }
}

final class OverlayRegionSelectionService: RegionSelectionService {
    private var activeController: CaptureSelectionOverlayController?

    func selectRegion() async throws -> CGRect {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let controller = CaptureSelectionOverlayController { [weak self] result in
                    self?.activeController = nil
                    continuation.resume(with: result)
                }
                activeController = controller
                controller.show()
            }
        } onCancel: {
            Task { @MainActor in
                activeController?.cancel()
                activeController = nil
            }
        }
    }
}

private final class CaptureSelectionOverlayController {
    private let completion: (Result<CGRect, Error>) -> Void
    private var windows: [CaptureSelectionWindow] = []
    private var isFinished = false

    init(completion: @escaping (Result<CGRect, Error>) -> Void) {
        self.completion = completion
    }

    func show() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            finish(.failure(ScreenCaptureError.nativeCaptureFailed))
            return
        }

        windows = screens.map(makeWindow)

        for window in windows {
            window.orderFrontRegardless()
        }

        let activeWindow = windows.first { window in
            window.frame.contains(NSEvent.mouseLocation)
        } ?? windows.first
        activeWindow?.makeKeyAndOrderFront(nil)
    }

    func cancel() {
        finish(.failure(ScreenCaptureError.cancelled))
    }

    private func makeWindow(for screen: NSScreen) -> CaptureSelectionWindow {
        let screenFrame = screen.frame
        let selectionView = CaptureSelectionView(frame: CGRect(origin: .zero, size: screenFrame.size))
        selectionView.onComplete = { [weak self] rect in
            guard rect.width >= 4, rect.height >= 4 else {
                self?.finish(.failure(ScreenCaptureError.cancelled))
                return
            }

            self?.finish(.success(rect.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)))
        }
        selectionView.onCancel = { [weak self] in
            self?.finish(.failure(ScreenCaptureError.cancelled))
        }

        let window = CaptureSelectionWindow(
            contentRect: screenFrame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.backgroundColor = .clear
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.contentView = selectionView
        window.hasShadow = false
        window.isOpaque = false
        window.level = .screenSaver
        window.titleVisibility = .hidden
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true

        window.makeFirstResponder(selectionView)
        return window
    }

    private func finish(_ result: Result<CGRect, Error>) {
        guard !isFinished else { return }
        isFinished = true
        for window in windows {
            window.orderOut(nil)
        }
        windows = []
        completion(result)
    }
}

private final class CaptureSelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class CaptureSelectionView: NSView {
    var onComplete: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.34).setFill()
        bounds.fill()

        guard let selectionRect else { return }

        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.setBlendMode(.clear)
            context.fill(selectionRect)
            context.restoreGState()
        }

        NSColor.white.withAlphaComponent(0.92).setStroke()
        let border = NSBezierPath(roundedRect: selectionRect, xRadius: 3, yRadius: 3)
        border.lineWidth = 1.5
        border.stroke()

        NSColor.systemGreen.withAlphaComponent(0.95).setStroke()
        let accent = NSBezierPath(roundedRect: selectionRect.insetBy(dx: -1, dy: -1), xRadius: 4, yRadius: 4)
        accent.lineWidth = 1
        accent.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        guard let selectionRect else {
            onCancel?()
            return
        }

        onComplete?(selectionRect)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }

    private var selectionRect: CGRect? {
        guard let startPoint, let currentPoint else { return nil }
        return CGRect(
            x: min(startPoint.x, currentPoint.x),
            y: min(startPoint.y, currentPoint.y),
            width: abs(currentPoint.x - startPoint.x),
            height: abs(currentPoint.y - startPoint.y)
        )
    }
}

func convertAppKitRectToSCKSpace(_ appKitRect: CGRect, primaryHeight: CGFloat) -> CGRect {
    CGRect(
        x: appKitRect.minX,
        y: primaryHeight - appKitRect.maxY,
        width: appKitRect.width,
        height: appKitRect.height
    )
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
