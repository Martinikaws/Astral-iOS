// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// iOS 15.0+ Voice Search controller and sheet UI.
// Guards `Speech.framework` behind `#if canImport(Speech)` and verifies that both
// `NSSpeechRecognitionUsageDescription` and `NSMicrophoneUsageDescription` exist in `Info.plist`
// before requesting system authorization (avoiding iOS TCC SIGABRT when build permissions are pending).

import AVFoundation
import Combine
import Foundation
import SwiftUI
#if canImport(Speech)
import Speech
#endif

enum VoiceSearchState: Equatable, Sendable {
    case idle
    case requestingPermission
    case listening(transcript: String)
    case permissionDenied(reason: String)
    case unavailable(reason: String)
    case failed(message: String)

    var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    var currentTranscript: String {
        if case .listening(let transcript) = self { return transcript }
        return ""
    }
}

@MainActor
final class VoiceSearchController: ObservableObject {
    @Published private(set) var state: VoiceSearchState = .idle

    #if canImport(Speech)
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    #endif

    init() {}

    /// Checks whether the app bundle declares the required iOS privacy usage strings before
    /// invoking TCC authorization APIs.
    static var hasRequiredPrivacyDescriptions: Bool {
        let speechKey = Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String
        let micKey = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        let hasSpeech = !(speechKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasMic = !(micKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasSpeech && hasMic
    }

    func startListening() {
        stopListening(resetToIdle: false)

        #if canImport(Speech)
        guard Self.hasRequiredPrivacyDescriptions else {
            state = .unavailable(
                reason: "Voice search requires Speech Recognition and Microphone permissions in the app build configuration."
            )
            return
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable else {
            state = .unavailable(
                reason: "Speech recognition is currently unavailable on this device or for your current language."
            )
            return
        }

        state = .requestingPermission

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch authStatus {
                case .authorized:
                    self.requestMicrophoneAndBegin(recognizer: recognizer)
                case .denied:
                    self.state = .permissionDenied(
                        reason: "Speech recognition permission was denied. Enable it in iOS Settings to use voice search."
                    )
                case .restricted:
                    self.state = .unavailable(
                        reason: "Speech recognition is restricted on this device."
                    )
                case .notDetermined:
                    self.state = .permissionDenied(
                        reason: "Speech recognition permission was not granted."
                    )
                @unknown default:
                    self.state = .unavailable(reason: "Speech recognition is unavailable.")
                }
            }
        }
        #else
        state = .unavailable(
            reason: "Voice search is not supported on this build."
        )
        #endif
    }

    func stopListening(resetToIdle: Bool = true) {
        #if canImport(Speech)
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif

        if resetToIdle {
            state = .idle
        }
    }

    #if canImport(Speech)
    private func requestMicrophoneAndBegin(recognizer: SFSpeechRecognizer) {
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard granted else {
                    self.state = .permissionDenied(
                        reason: "Microphone access was denied. Enable Microphone in iOS Settings to use voice search."
                    )
                    return
                }
                self.beginRecognitionSession(recognizer: recognizer)
            }
        }
    }

    private func beginRecognitionSession(recognizer: SFSpeechRecognizer) {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true

            let inputNode = engine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
                request.append(buffer)
            }

            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.recognitionRequest = request
            self.state = .listening(transcript: "")

            self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        self.state = .listening(transcript: text)
                        if result.isFinal {
                            self.stopListening(resetToIdle: false)
                        }
                    } else if let error {
                        // Ignore cancellation triggered by our own stopListening().
                        if self.state.isListening {
                            self.stopListening(resetToIdle: false)
                            self.state = .failed(message: error.localizedDescription)
                        }
                    }
                }
            }
        } catch {
            stopListening(resetToIdle: false)
            state = .failed(message: "Could not start the microphone for voice search.")
        }
    }
    #endif
}

@MainActor
struct VoiceSearchSheetView: View {
    let onCommitQuery: @MainActor (String) -> Void

    @StateObject private var controller = VoiceSearchController()
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                VStack(spacing: tokens.spacingLarge) {
                    Spacer(minLength: 12)

                    statusIcon

                    VStack(spacing: tokens.spacingSmall) {
                        Text(headlineText)
                            .font(.title3)
                            .astralTitleStyle(tokens: tokens)
                            .foregroundColor(tokens.primaryText)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)

                        Text(detailText)
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, tokens.spacingMedium)
                    }

                    actionButtons

                    Spacer(minLength: 12)
                }
                .padding(tokens.spacingLarge)
            }
            .navigationTitle("Voice Search")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        controller.stopListening()
                        dismiss()
                    }
                    .foregroundColor(tokens.accent)
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear {
            controller.startListening()
        }
        .onDisappear {
            controller.stopListening()
        }
    }

    private var statusIcon: some View {
        let iconName: String
        switch controller.state {
        case .listening:
            iconName = "waveform.circle.fill"
        case .permissionDenied:
            iconName = "mic.slash.circle.fill"
        case .unavailable, .failed:
            iconName = "exclamationmark.circle.fill"
        case .idle, .requestingPermission:
            iconName = "mic.circle.fill"
        }

        return Image(systemName: iconName)
            .font(.system(size: 56, weight: .semibold))
            .foregroundColor(tokens.accent)
            .accessibilityHidden(true)
    }

    private var headlineText: String {
        switch controller.state {
        case .idle:
            return "Ready to Listen"
        case .requestingPermission:
            return "Requesting Microphone Access…"
        case .listening(let transcript):
            return transcript.isEmpty ? "Listening…" : "\"\(transcript)\""
        case .permissionDenied:
            return "Permission Required"
        case .unavailable:
            return "Voice Search Unavailable"
        case .failed:
            return "Could Not Hear That"
        }
    }

    private var detailText: String {
        switch controller.state {
        case .idle:
            return "Tap Start Listening and say a song, artist, album, or playlist."
        case .requestingPermission:
            return "Allow Speech Recognition and Microphone access to search by voice."
        case .listening(let transcript):
            return transcript.isEmpty
                ? "Speak a song, artist, album, or playlist title."
                : "Tap Search to use this transcript."
        case .permissionDenied(let reason):
            return reason
        case .unavailable(let reason):
            return reason
        case .failed(let message):
            return message
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        let transcript = controller.state.currentTranscript
            .trimmingCharacters(in: .whitespacesAndNewlines)

        HStack(spacing: tokens.spacingMedium) {
            if !transcript.isEmpty {
                Button {
                    controller.stopListening()
                    onCommitQuery(transcript)
                    dismiss()
                } label: {
                    Text("Search")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.onAccent)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .frame(minWidth: 110, minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .fill(tokens.accent)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search for \(transcript)")
            }

            if controller.state.isListening {
                Button {
                    controller.stopListening()
                } label: {
                    Text("Stop")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .frame(minWidth: 96, minHeight: 44)
                        .astralCardChrome(tokens: tokens)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop listening")
            } else {
                Button {
                    controller.startListening()
                } label: {
                    Text("Try Again")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.onAccent)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .frame(minWidth: 110, minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .fill(tokens.accent)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Try voice search again")
            }
        }
    }
}
