import ARKit

/// One disposable session per scan. Only progress and a finished avatar can
/// cross from the serial camera queue to the interface.
final class FaceScanner: NSObject, ARSessionDelegate {
  enum Event {
    case progress(Int, String)
    case finished(CustomFaceAsset)
    case failed(String)
  }

  private let queue = DispatchQueue(label:"com.swipetennis.face",qos:.userInitiated)
  private let session = ARSession()
  private var fit: CustomFaceFitting?
  private var sequence = FaceScanSequence()
  private var trackedID: UUID?
  private var lastInstruction = ""
  private var send: (@MainActor (Event) -> Void)?

  func start(model: AthleteModel, update: @escaping @MainActor (Event) -> Void) {
    queue.async { [self] in
      send = update
      do { fit = try CustomFaceFitting(model:model) }
      catch { fail("Couldn’t prepare this avatar. Try another player."); return }
      let configuration = ARFaceTrackingConfiguration()
      configuration.maximumNumberOfTrackedFaces = min(2,ARFaceTrackingConfiguration.supportedNumberOfTrackedFaces)
      configuration.isLightEstimationEnabled = false
      session.delegateQueue = queue
      session.delegate = self
      session.run(configuration)
      queue.asyncAfter(deadline:.now()+60) { [weak self] in
        self?.fail("Scan timed out. Start again in even light.")
      }
    }
  }

  func cancel() {
    queue.async { [self] in stop() }
  }

  private func stop() {
    session.delegate = nil
    session.pause()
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
    guard let fit else { return }
    let faces = frame.anchors.compactMap { $0 as? ARFaceAnchor }.filter(\.isTracked)
    guard faces.count == 1, let face = faces.first else {
      retryPose(faces.isEmpty ? "Bring your face into view" : "Only one face should be in view")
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
    guard sequence.accept(yaw:yaw,time:frame.timestamp) else {
      guide(sequence.instruction.rawValue)
      return
    }
    trackedID = face.identifier
    guide(sequence.prompt.rawValue)
    do {
      try fit.add(frame,face:face,yaw:yaw,front:sequence.count == 1)
      if sequence.count == 3 {
        session.pause()
        session.delegate = nil
        // Let the final ARFrame go before compressing the avatar.
        queue.async { [weak self] in self?.finish() }
      }
    } catch { fail("Couldn’t fit your face. Try again in even light with your whole face visible.") }
  }

  private func finish() {
    guard let fit else { return }
    do {
      publish(.finished(try fit.finish()))
      stop()
    } catch { fail("Couldn’t create the avatar. Start a fresh scan.") }
  }
}
