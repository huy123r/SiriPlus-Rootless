import UIKit
import SwiftUI
import Comet

final class RootListController: CMViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        self.setup(content: SPRootView())
        self.title = "SiriPlus"
    }
}
