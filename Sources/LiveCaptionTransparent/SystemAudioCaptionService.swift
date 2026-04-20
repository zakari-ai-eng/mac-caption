import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import Speech

final class SystemAudioCaptionService: NSObject {
    private enum Limits {
        static let maxRecognitionTranscriptCharacters = 6_000
        static let maxRecognitionSessionDurationNanoseconds: UInt64 = 120_000_000_000
        static let audioLevelPublishIntervalNanoseconds: UInt64 = 50_000_000
        static let maxCaptureRestartDelayNanoseconds: UInt64 = 5_000_000_000
    }

    var onTranscript: ((String, Bool) -> Void)?
    var onStatus: ((String) -> Void)?
    var onRecognitionSessionRestart: (() -> Void)?
    var onAudioLevel: ((Double) -> Void)?

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audioQueue = DispatchQueue(label: "LiveCaptionTransparent.AudioQueue")

    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var stream: SCStream?
    private var isRunning = false
    private var isStoppingRecognition = false
    private var activeRecognitionGeneration = 0
    private var recognitionRotationTask: Task<Void, Never>?
    private var captureRestartTask: Task<Void, Never>?
    private var captureRestartAttemptCount = 0
    private var lastPublishedTranscript = ""
    private var lastPublishedTranscriptWasFinal = false
    private var lastAudioLevelPublishNanoseconds: UInt64 = 0

    func start() async {
        guard !isRunning else { return }

        let speechAuthorized = await requestSpeechAuthorization()
        guard speechAuthorized else {
            publishStatus("Speech recognition permission was denied.")
            return
        }

        guard requestScreenCaptureAccess() else {
            publishStatus("Screen Recording permission is required for system audio capture.")
            return
        }

        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            publishStatus("Speech recognizer is currently unavailable.")
            return
        }

        guard startRecognitionSession(with: recognizer) else {
            publishStatus("Unable to start the speech recognizer.")
            return
        }

        do {
            try await startSystemAudioStream()
            isRunning = true
            publishStatus("Capturing the default Mac audio output.")
        } catch {
            stopRecognition(canceledByApp: true)
            publishStatus("Unable to start system audio capture: \(error.localizedDescription)")
        }
    }

    func stop() async {
        guard isRunning else { return }
        isRunning = false
        recognitionRotationTask?.cancel()
        recognitionRotationTask = nil
        captureRestartTask?.cancel()
        captureRestartTask = nil
        captureRestartAttemptCount = 0

        do {
            try await stream?.stopCapture()
        } catch {
            publishStatus("Failed to stop capture cleanly: \(error.localizedDescription)")
        }

        stream = nil
        stopRecognition(canceledByApp: true)
        publishAudioLevel(0)
    }

    func clearDisplayedTranscript() {
        publishTranscript("", isFinal: false)
        publishAudioLevel(0)
        lastPublishedTranscript = ""
        lastPublishedTranscriptWasFinal = false

        guard isRunning else { return }
        restartRecognitionSession()
    }

    private func stopRecognition(canceledByApp: Bool) {
        isStoppingRecognition = canceledByApp
        activeRecognitionGeneration += 1
        recognitionRotationTask?.cancel()
        recognitionRotationTask = nil
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        lastPublishedTranscript = ""
        lastPublishedTranscriptWasFinal = false

        if canceledByApp {
            DispatchQueue.main.async { [weak self] in
                self?.isStoppingRecognition = false
            }
        }
    }

    private func restartRecognitionSession() {
        guard isRunning else { return }
        guard let recognizer = speechRecognizer, recognizer.isAvailable else { return }
        publishRecognitionSessionRestart()
        stopRecognition(canceledByApp: true)
        _ = startRecognitionSession(with: recognizer)
    }

    private func startRecognitionSession(with recognizer: SFSpeechRecognizer) -> Bool {
        let generation = activeRecognitionGeneration + 1
        activeRecognitionGeneration = generation

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        lastPublishedTranscript = ""
        lastPublishedTranscriptWasFinal = false
        recognitionRequest = request
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            guard self.activeRecognitionGeneration == generation else { return }

            if let result {
                let transcript = result.bestTranscription.formattedString
                let isFinal = result.isFinal
                if transcript != self.lastPublishedTranscript || isFinal != self.lastPublishedTranscriptWasFinal {
                    self.lastPublishedTranscript = transcript
                    self.lastPublishedTranscriptWasFinal = isFinal
                    self.publishTranscript(transcript, isFinal: isFinal)
                }
                self.publishStatus("Capturing the default Mac audio output.")

                if transcript.count >= Limits.maxRecognitionTranscriptCharacters {
                    self.restartRecognitionSession()
                    return
                }
            }

            if let error {
                if self.isStoppingRecognition || !self.isRunning {
                    return
                }
                self.publishStatus("Speech recognition stopped: \(error.localizedDescription)")
            }
        }

        scheduleRecognitionRotation(for: generation)

        return true
    }

    private func scheduleRecognitionRotation(for generation: Int) {
        recognitionRotationTask?.cancel()
        recognitionRotationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Limits.maxRecognitionSessionDurationNanoseconds)
            guard let self else { return }
            guard self.isRunning else { return }
            guard self.activeRecognitionGeneration == generation else { return }
            self.restartRecognitionSession()
        }
    }

    private func requestScreenCaptureAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        return CGRequestScreenCaptureAccess()
    }

    private func requestSpeechAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private func ensureRecognitionSessionActive() -> Bool {
        if recognitionRequest != nil && recognitionTask != nil {
            return true
        }

        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            return false
        }

        return startRecognitionSession(with: recognizer)
    }

    private func scheduleStreamRestart() {
        guard isRunning else { return }
        guard captureRestartTask == nil else { return }

        captureRestartAttemptCount += 1
        let delayNanoseconds = min(
            UInt64(captureRestartAttemptCount) * 1_000_000_000,
            Limits.maxCaptureRestartDelayNanoseconds
        )

        publishStatus("System audio capture was interrupted. Reconnecting...")

        captureRestartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self else { return }
            guard self.isRunning else { return }

            let recognizerReady = self.ensureRecognitionSessionActive()
            guard recognizerReady else {
                self.captureRestartTask = nil
                self.scheduleStreamRestart()
                return
            }

            do {
                try await self.startSystemAudioStream()
                self.captureRestartAttemptCount = 0
                self.captureRestartTask = nil
                self.publishStatus("Capturing the default Mac audio output.")
            } catch {
                self.captureRestartTask = nil
                self.scheduleStreamRestart()
            }
        }
    }

    private func startSystemAudioStream() async throws {
        let availableContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = availableContent.displays.first else {
            throw CaptureError.noDisplay
        }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        if #available(macOS 15.0, *) {
            configuration.captureMicrophone = false
        }
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.queueDepth = 3
        configuration.sampleRate = 48_000
        configuration.channelCount = 1

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    private func publishTranscript(_ text: String, isFinal: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onTranscript?(text, isFinal)
        }
    }

    private func publishStatus(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatus?(text)
        }
    }

    private func publishRecognitionSessionRestart() {
        DispatchQueue.main.async { [weak self] in
            self?.onRecognitionSessionRestart?()
        }
    }

    private func publishAudioLevel(_ level: Double) {
        let clamped = min(max(level, 0), 1)
        DispatchQueue.main.async { [weak self] in
            self?.onAudioLevel?(clamped)
        }
    }
}

extension SystemAudioCaptionService: SCStreamDelegate, SCStreamOutput {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        publishAudioLevel(0)
        self.stream = nil

        guard isRunning else {
            publishStatus("System audio capture stopped: \(error.localizedDescription)")
            stopRecognition(canceledByApp: true)
            return
        }

        publishStatus("System audio capture stopped: \(error.localizedDescription)")
        scheduleStreamRestart()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio else { return }
        guard sampleBuffer.isValid else { return }
        guard let pcmBuffer = makePCMBuffer(from: sampleBuffer) else { return }

        let level = normalizedAudioLevel(from: pcmBuffer)
        let now = DispatchTime.now().uptimeNanoseconds
        if now >= lastAudioLevelPublishNanoseconds + Limits.audioLevelPublishIntervalNanoseconds {
            lastAudioLevelPublishNanoseconds = now
            publishAudioLevel(level)
        }

        guard let request = recognitionRequest else { return }
        request.append(pcmBuffer)
    }

    private func makePCMBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
            return nil
        }

        guard let format = AVAudioFormat(streamDescription: streamDescription) else {
            return nil
        }

        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }

        pcmBuffer.frameLength = frameCount
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList
        )

        guard status == noErr else {
            return nil
        }

        return pcmBuffer
    }

    private func normalizedAudioLevel(from pcmBuffer: AVAudioPCMBuffer) -> Double {
        if let channelData = pcmBuffer.floatChannelData {
            let channelCount = Int(pcmBuffer.format.channelCount)
            let frameLength = Int(pcmBuffer.frameLength)
            guard channelCount > 0, frameLength > 0 else { return 0 }

            var sumSquares: Double = 0
            var sampleCount = 0
            for channelIndex in 0..<channelCount {
                let samples = channelData[channelIndex]
                for sampleIndex in 0..<frameLength {
                    let sample = Double(samples[sampleIndex])
                    sumSquares += sample * sample
                }
                sampleCount += frameLength
            }

            guard sampleCount > 0 else { return 0 }
            return min(sqrt(sumSquares / Double(sampleCount)) * 4.2, 1)
        }

        if let channelData = pcmBuffer.int16ChannelData {
            let channelCount = Int(pcmBuffer.format.channelCount)
            let frameLength = Int(pcmBuffer.frameLength)
            guard channelCount > 0, frameLength > 0 else { return 0 }

            var sumSquares: Double = 0
            var sampleCount = 0
            let scale = Double(Int16.max)
            for channelIndex in 0..<channelCount {
                let samples = channelData[channelIndex]
                for sampleIndex in 0..<frameLength {
                    let sample = Double(samples[sampleIndex]) / scale
                    sumSquares += sample * sample
                }
                sampleCount += frameLength
            }

            guard sampleCount > 0 else { return 0 }
            return min(sqrt(sumSquares / Double(sampleCount)) * 4.2, 1)
        }

        return 0
    }
}

extension SystemAudioCaptionService {
    enum CaptureError: LocalizedError {
        case noDisplay

        var errorDescription: String? {
            switch self {
            case .noDisplay:
                return "No display was available for ScreenCaptureKit."
            }
        }
    }
}
