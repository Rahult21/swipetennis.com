import SwiftUI

@main struct SwipeTennisApp: App {
  init() { CourtVisualAids.register() }
  var body: some Scene { WindowGroup { RaulCourtPreview().ignoresSafeArea().statusBarHidden(true) } }
}
