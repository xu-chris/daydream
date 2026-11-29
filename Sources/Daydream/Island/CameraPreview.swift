@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// A brief bright frame around the camera picture each time something was captured.
struct CaptureFlash: View {
    var count: Int
    @State private var lit = false

    var body: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(.white, lineWidth: 3)
            .opacity(lit ? 0.9 : 0)
            .allowsHitTesting(false)
            .onChange(of: count) {
                lit = true
                withAnimation(.easeOut(duration: 0.35)) { lit = false }
            }
            .accessibilityHidden(true)
    }
}
