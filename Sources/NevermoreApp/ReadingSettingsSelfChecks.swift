import AppKit

/// Settings ▸ Reading follows a change made from the View menu, and each of
/// its controls writes only its own preference. The preferences are restored
/// afterwards.
@MainActor enum ReadingSettingsSelfChecks {
    static func run(app: AppDelegate) -> [(String, Bool)] {
        let defaults = UserDefaults.standard
        let savedCompact = defaults.object(forKey: "compactMessages"), savedSize = defaults.object(forKey: "fontSize")
        defer {
            if let savedCompact { defaults.set(savedCompact, forKey: "compactMessages") } else { defaults.removeObject(forKey: "compactMessages") }
            if let savedSize { defaults.set(savedSize, forKey: "fontSize") } else { defaults.removeObject(forKey: "fontSize") }
            // Render what the slider's action rendered, thread inspectors too.
            for window in app.windows {
                window.render()
                window.threadInspector?.render()
            }
        }
        defaults.set(false, forKey: "compactMessages")
        let settings = SettingsController(app: app)
        defer { settings.close() }
        // View ▸ Compact Message Spacing writes the preference, then reloads Settings.
        defaults.set(true, forKey: "compactMessages")
        settings.reloadReadingControls()
        let follows = settings.compact.state == .on
        // Even a checkbox that disagrees must not be written by the slider.
        // A stored size other than the slider's proves the action ran.
        settings.compact.state = .off
        defaults.set(14.0, forKey: "fontSize")
        settings.fontSize.doubleValue = 16
        let sent = settings.fontSize.sendAction(settings.fontSize.action, to: settings.fontSize.target)
        let ownKey = sent && defaults.bool(forKey: "compactMessages") && defaults.double(forKey: "fontSize") == 16
        return [("Settings ▸ Reading shows compact spacing chosen from the View menu", follows),
                ("moving the text size slider leaves compact spacing alone", ownKey)]
    }
}
