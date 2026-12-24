import SwiftUI
import UIKit

enum SodaOrientationController {
    static var supportedMask: UIInterfaceOrientationMask = .allButUpsideDown
}

final class SodaApplicationDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        SodaOrientationController.supportedMask
    }
}
