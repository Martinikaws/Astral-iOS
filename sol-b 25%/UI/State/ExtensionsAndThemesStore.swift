// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 5 store managing installed extensions (manifest discovery, enable/disable, permission grants,
// removal) and Custom Themes JSON files stored under `StorageDirectories.extensionsRoot`.

import Combine
import Foundation
import SwiftUI

struct InstalledExtensionItem: Identifiable, Equatable {
    let id: String
    let manifest: ExtensionManifest
    let directoryURL: URL
    var isEnabled: Bool
    var grantedActions: Set<String>
}

@MainActor
final class ExtensionsAndThemesStore: ObservableObject {
    @Published private(set) var extensions: [InstalledExtensionItem] = []
    @Published private(set) var customThemes: [CustomThemeDefinition] = []
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private var extensionsRoot: URL?
    private var preferences: PreferenceStore?
    private let fileManager: FileManager = .default

    private var themesDirectory: URL? {
        extensionsRoot?.appendingPathComponent("themes", isDirectory: true)
    }

    func attach(storage: AppStorageStore) {
        extensionsRoot = storage.coordinator.directories.extensionsRoot
        preferences = storage.coordinator.preferences
        reload()
    }

    func reload() {
        errorMessage = nil
        loadInstalledExtensions()
        loadCustomThemes()
    }

    // MARK: - Extensions

    private func loadInstalledExtensions() {
        guard let root = extensionsRoot, fileManager.fileExists(atPath: root.path) else {
            extensions = []
            return
        }
        guard let children = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            extensions = []
            return
        }

        var loaded: [InstalledExtensionItem] = []
        let decoder = JSONDecoder()
        for dir in children {
            guard dir.lastPathComponent != "themes" else { continue }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let manifestURL = dir.appendingPathComponent("manifest.json", isDirectory: false)
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(ExtensionManifest.self, from: data) else {
                continue
            }
            let enabled = preferences?.bool(
                forKey: "ext_enabled_\(manifest.id)",
                in: .settingsPrefs,
                default: false
            ) ?? false
            let granted = preferences?.stringSet(
                forKey: "ext_grants_\(manifest.id)",
                in: .settingsPrefs
            ) ?? []
            loaded.append(
                InstalledExtensionItem(
                    id: manifest.id,
                    manifest: manifest,
                    directoryURL: dir,
                    isEnabled: enabled,
                    grantedActions: granted
                )
            )
        }
        extensions = loaded.sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
    }

    func setExtensionEnabled(_ enabled: Bool, id: String) {
        guard let idx = extensions.firstIndex(where: { $0.id == id }) else { return }
        extensions[idx].isEnabled = enabled
        preferences?.setBool(enabled, forKey: "ext_enabled_\(id)", in: .settingsPrefs)
    }

    func grantAction(_ actionName: String, forExtensionID id: String, granted: Bool) {
        guard let idx = extensions.firstIndex(where: { $0.id == id }) else { return }
        if granted {
            extensions[idx].grantedActions.insert(actionName)
        } else {
            extensions[idx].grantedActions.remove(actionName)
        }
        preferences?.setStringSet(extensions[idx].grantedActions, forKey: "ext_grants_\(id)", in: .settingsPrefs)
    }

    func removeExtension(id: String) {
        guard let idx = extensions.firstIndex(where: { $0.id == id }) else { return }
        let item = extensions[idx]
        do {
            try fileManager.removeItem(at: item.directoryURL)
            preferences?.removeValue(forKey: "ext_enabled_\(id)", in: .settingsPrefs)
            preferences?.removeValue(forKey: "ext_grants_\(id)", in: .settingsPrefs)
            extensions.remove(at: idx)
            statusMessage = "Removed \(item.manifest.name)."
        } catch {
            errorMessage = "Could not remove \(item.manifest.name): \(error.localizedDescription)"
        }
    }

    // MARK: - Custom Themes

    private func loadCustomThemes() {
        guard let dir = themesDirectory, fileManager.fileExists(atPath: dir.path) else {
            customThemes = []
            return
        }
        guard let files = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            customThemes = []
            return
        }
        var loaded: [CustomThemeDefinition] = []
        for file in files where file.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: file),
               let parsed = try? CustomThemeParser.parse(data: data) {
                loaded.append(parsed)
            }
        }
        customThemes = loaded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func importCustomTheme(from url: URL) {
        errorMessage = nil
        statusMessage = nil
        guard let dir = themesDirectory else {
            errorMessage = "Storage directory is not ready yet."
            return
        }

        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        do {
            let data = try Data(contentsOf: url)
            let theme = try CustomThemeParser.parse(data: data)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let safeFileName = theme.id
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "..", with: "_")
                + ".json"
            let destination = dir.appendingPathComponent(safeFileName, isDirectory: false)
            let encoded = try JSONEncoder().encode(theme)
            try encoded.write(to: destination, options: [.atomic])
            loadCustomThemes()
            statusMessage = "Imported theme \"\(theme.name)\"."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeCustomTheme(_ theme: CustomThemeDefinition, lookStore: LookStore) {
        guard let dir = themesDirectory else { return }
        let safeFileName = theme.id
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            + ".json"
        let target = dir.appendingPathComponent(safeFileName, isDirectory: false)
        try? fileManager.removeItem(at: target)
        if lookStore.activeCustomTheme?.id == theme.id {
            lookStore.applyCustomTheme(nil)
        }
        loadCustomThemes()
        statusMessage = "Removed theme \"\(theme.name)\"."
    }
}
