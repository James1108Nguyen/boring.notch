//
//  SettingsNavigation.swift
//  boringNotch
//
//  A way for the rest of the app to ask the Settings window to open on a tab.
//  Kept out of SettingsView.swift to leave that upstream file as small as possible.
//

import Observation

/// A request, from outside the Settings window, to open on a given tab (the
/// Noise control slot sends people to Earbuds). `SettingsView` takes the
/// request and clears it, so a later open starts wherever the user left off.
@MainActor
@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    var requestedTab: SettingsTab?
}
