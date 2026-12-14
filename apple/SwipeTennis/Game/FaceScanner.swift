import ARKit
import CoreImage
import UIKit

/// A disposable session with one transient, mirrored viewfinder. The only
/// image returned to the editor for saving is the fitted skin.
final class FaceScanner: NSObject, ARSessionDelegate {
  enum Event {
    case progress(Int, String)
    case finished(PlayerDraft)
    case failed(String)
  }

  private let queue = DispatchQueue(label:"com.swipetennis.face",qos:.userInitiated)
  private let session = ARSession()
  private let renderer = CIContext(options:[.cacheIntermediates:false])
  private let displaySlot = DispatchSemaphore(value:1)
  private var lastPreview = -Double.infinity
  private var orientation: UIInterfaceOrientation = .unknown
  @MainActor weak var viewfinder: FaceViewfinder?
  private var fit: CustomFaceFitting?
  private var sequence = FaceScanSequence()
  private var trackedID: UUID?
  private var lastInstruction = ""
  private var send: (@MainActor (Event) -> Void)?

  func start(update: @escaping @MainActor (Event) -> Void) {
    queue.async { [self] in
      send = update
      fit = CustomFaceFitting()
      let configuration = ARFaceTrackingConfiguration()
      configuration.maximumNumberOfTrackedFaces = min(2,ARFaceTrackingConfiguration.supportedNumberOfTrackedFaces)
      configuration.isLightEstimationEnabled = false
      session.delegateQueue = queue
      session.delegate = self
      session.run(configuration)
      queue.asyncAfter(deadline:.now()+60) { [weak self] in
        guard let self, send != nil else { return }
        if sequence.count > 0 { finish() }
        else { fail("Scan timed out. Try a selfie or restart in even light.") }
      }
    }
  }

  func orient(_ newOrientation: UIInterfaceOrientation) {
    queue.async { [self] in
      guard orientation != newOrientation else { return }
      orientation = newOrientation
      sequence.resetHold()
    }
  }

  func useFrontScan() {
    queue.async { [weak self] in
      guard let self, sequence.count > 0, send != nil else { return }
      finish()
    }
  }

  func cancel() {
    queue.async { [self] in stop() }
  }

  private func stop() {
    session.delegate = nil
    session.pause()
    renderer.clearCaches()
    fit = nil
    send = nil
  }

  private func publish(_ event: Event) {
    guard let send else { return }
    DispatchQueue.main.async { send(event) }
  }

  private func fail(_ message: String) {
    guard send != nil else { return }
    publish(.failed(message))
    stop()
  }

  private func guide(_ message: String) {
    guard lastInstruction != message else { return }
    lastInstruction = message
    publish(.progress(sequence.count,message))
  }

  private func retryPose(_ message: String) {
    sequence.resetHold()
    guide(message)
  }

  func sessionWasInterrupted(_ session: ARSession) {
    fail("The camera was interrupted. Start a fresh scan.")
  }

  func session(_ session: ARSession, didFailWithError error: Error) {
    fail("The front camera is unavailable. Close other camera apps and try again.")
  }

  func session(_ session: ARSession, didUpdate frame: ARFrame) {
    guard let fit, sequence.count < 3, orientation != .unknown,
          frame.timestamp-lastPreview >= 1.0/20, displaySlot.wait(timeout:.now()) == .success else { return }
    lastPreview = frame.timestamp
    let faces = frame.anchors.compactMap { $0 as? ARFaceAnchor }.filter(\.isTracked)
    let display = Self.previewTransform(frame,orientation:orientation)
    let pose = faces.count == 1 ? Self.pose(frame,face:faces[0],display:display) : nil
    let image = preview(frame,display:display)
    defer {
      let guide = sequence.guide, progress = sequence.progress
      DispatchQueue.main.async { [weak self, displaySlot] in
        defer { displaySlot.signal() }
        guard guide.step < 3 else { return }
        self?.viewfinder?.show(image,nose:pose?.nose,guide:guide,progress:progress)
      }
    }
    guard let image, let pose, let face = faces.first else {
      retryPose(faces.count > 1 ? "Only one face should be in view" : "Bring your face into view")
      return
    }
    guard trackedID == nil || trackedID == face.identifier else {
      fail("Face tracking changed. Start a fresh scan.")
      return
    }
    let camera = (face.transform.inverse * frame.camera.transform).columns.3
    guard camera.z > 0.22 else { retryPose("Move the phone a little farther away"); return }
    guard camera.z < 0.65 else { retryPose("Bring the phone closer"); return }
    guard abs(camera.y) < camera.z*0.25 else { retryPose("Hold the phone at eye level"); return }
    let expression = face.blendShapes
    guard (expression[.jawOpen]?.floatValue ?? 0) < 0.16,
          (expression[.eyeBlinkLeft]?.floatValue ?? 0) < 0.45,
          (expression[.eyeBlinkRight]?.floatValue ?? 0) < 0.45 else {
      retryPose("Relax your mouth and open your eyes")
      return
    }
    let yaw = atan2(camera.x,camera.z)
    guard abs(yaw) <= 0.62 else { retryPose("Turn back a little toward the camera"); return }
    let screenYaw = pose.facingLeft ? -abs(yaw) : abs(yaw)
    guard sequence.accept(yaw:screenYaw,nose:pose.nose,time:frame.timestamp,eyeSpan:pose.eyeSpan) else {
      guide(sequence.instruction.rawValue)
      return
    }
    trackedID = face.identifier
    if sequence.count == 3 {
      DispatchQueue.main.async { [weak self] in self?.viewfinder?.clear() }
    }
    do {
      try fit.add(frame,face:face,yaw:yaw,frontalImage:sequence.count == 1 ? image : nil)
      guide(sequence.prompt.rawValue)
      if sequence.count == 3 {
        session.pause()
        session.delegate = nil
        // Let the final ARFrame go before compressing the avatar.
        queue.async { [weak self] in self?.finish() }
      }
    } catch {
      // A failed side pass must not throw away an already usable front.
      if sequence.count > 1 { finish() }
      else { fail("Couldn’t fit the scan. Try a selfie or choose a clear photo instead.") }
    }
  }

  // Use the same crop, orientation and reflection for the camera pixels
  // and the projected nose. ARKit can already mirror the front camera.
  private static func previewTransform(_ frame: ARFrame, orientation: UIInterfaceOrientation) -> CGAffineTransform {
    let display = frame.displayTransform(for:orientation,viewportSize:CGSize(width:512,height:512))
    if display.a*display.d-display.b*display.c < 0 { return display }
    return display.concatenating(CGAffineTransform(a:-1,b:0,c:0,d:1,tx:1,ty:0))
  }

  private func preview(_ frame: ARFrame, display: CGAffineTransform) -> CGImage? {
    let image = CIImage(cvPixelBuffer:frame.capturedImage)
    // Core Image's origin is at the lower left. ARKit uses the upper left.
    let normalize = CGAffineTransform(a:1/image.extent.width,b:0,c:0,d:-1/image.extent.height,tx:0,ty:1)
    let output = CGAffineTransform(a:512,b:0,c:0,d:-512,tx:0,ty:512)
    let crop = image.transformed(by:normalize.concatenating(display).concatenating(output))
    return renderer.createCGImage(crop,from:CGRect(x:0,y:0,width:512,height:512))
  }

  private static func pose(_ frame: ARFrame, face: ARFaceAnchor,
                           display: CGAffineTransform) -> (nose: CGPoint, facingLeft: Bool, eyeSpan: CGFloat)? {
    let eyes = (face.leftEyeTransform.columns.3 + face.rightEyeTransform.columns.3)*0.5
    let spacing = simd_distance(face.leftEyeTransform.columns.3,face.rightEyeTransform.columns.3)
    guard spacing > 0 else { return nil }
    var tip: SIMD3<Float>?
    for p in face.geometry.vertices where abs(p.x-eyes.x) < 0.16*spacing {
      let down = (eyes.y-p.y)/spacing
      if (0.18...0.80).contains(down), p.z > (tip?.z ?? -.infinity) { tip = p }
    }
    guard let tip else { return nil }
    let camera = frame.camera
    let transform = camera.transform.inverse * face.transform
    func project(_ position: SIMD4<Float>) -> CGPoint {
      let p = transform*position
      let uv = camera.intrinsics * SIMD3(p.x,-p.y,-p.z)
      return CGPoint(x:CGFloat(uv.x/uv.z)/camera.imageResolution.width,
                     y:CGFloat(uv.y/uv.z)/camera.imageResolution.height).applying(display)
    }
    let nose = project(SIMD4(tip,1))
    let behind = project(SIMD4(eyes.x,tip.y,eyes.z,1))
    let left = project(face.leftEyeTransform.columns.3)
    let right = project(face.rightEyeTransform.columns.3)
    return (nose,nose.x < behind.x,hypot(left.x-right.x,left.y-right.y))
  }

  private func finish() {
    guard let fit else { return }
    do {
      publish(.finished(try fit.finish()))
      stop()
    } catch { fail("Couldn’t create the avatar. Start a fresh scan.") }
  }
}
