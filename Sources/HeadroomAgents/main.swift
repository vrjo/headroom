import AppKit

// Reine AppKit-Menüleisten-App, bewusst ohne SwiftUI (Konzept §2).
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let controller = AgentsController()
controller.start()
application.run()
