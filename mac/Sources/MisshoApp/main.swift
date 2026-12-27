import AppKit

#if DEBUG
let place = Trial.start().place // 試し用の組み立てでは、本物の設定に決して触れない
#else
let place = Place.standard
#endif
let delegate = AppDelegate(engine: Engine(place: place))
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.accessory) // Dock には出さない
#if DEBUG
Trial.listen(to: delegate)
#endif
NSApp.run()
