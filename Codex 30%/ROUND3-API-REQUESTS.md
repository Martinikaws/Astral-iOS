# Round 3 API requests (appended by Sonnet worker 1, 2026-12-15)
- Agy1 `UI/Screens/SettingsView.swift`: add `NavigationLink("Equalizer", destination: EqualizerPanelView(pref: <EqualizerPref instance>))` and `NavigationLink("Transitions", destination: TransitionSettingsView(settings: <AppSettings instance>))` (views in `UI/Round3/`; both need the live shared instances, no new ones).
- Agy1 `UI/Player/NowPlayingSheetView.swift` track menu: present `MediaInfoCreditsView(data: MediaInfoData(title:subtitle:info:credits:))` filled from the current track (a "Media info and credits" row).
