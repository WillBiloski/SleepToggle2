import Cocoa

// Bootstrap only — all behavior lives in AppDelegate and its collaborators
// (SleepController, TimerManager, BatteryMonitor, HotkeyManager,
// PreferencesWindow), each in its own file under Sources/.

let appDelegate = AppDelegate()
let application = NSApplication.shared
application.delegate = appDelegate
application.run()
