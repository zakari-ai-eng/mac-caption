import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import Speech

final class SystemAudioCaptionService: NSObject {
    var onTranscript: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audioQueue = DispatchQueue(label: "LiveCaptionTransparent.AudioQueue")

    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var stream: SCStream?
    private var isRunning = false

    func start() async {
        guard !isRunning else { return }

        let speechAuthorized = await requestSpeechAuthorization()
        guard speechAuthorized else {
            onStatus?("Speech recognition permission was denied.")
            return
        }

        guard requestScreenCaptureAccess() else {
            onStatus?("Screen Recording permission is required for system audio capture.")
            return
        }

        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            onStatus?("Speech recognizer is currently unavailable.")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        recognitionRequest = request
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result {
                self?.onTranscript?(result.bestTranscription.formattedString)
                self?.onStatus?("Capturing the default Mac audio output.")
            }

            if let error {
                self?.onStatus?("Speech recognition stopped: \(error.localizedDescription)")
            }
        }

        do {
            try await startSystemAudioStream()
            isRunning = true
            onStatus?("Capturing the default Mac audio output.")
        } catch {
            stopRecognition()
            onStatus?("Unable to start system audio capture: \(error.localizedDescription)")
        }
    }

    func stop() async {
        guard isRunning else { return }
        isRunning = false

        do {
            try await stream?.stopCapture()
        } catch {
            onStatus?("Failed to stop capture cleanly: \(error.localizedDescription)")
        }

        stream = nil
        stopRecognition()
    }

    private func stopRecognition() {
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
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
}

extension SystemAudioCaptionService: SCStreamDelegate, SCStreamOutput {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStatus?("System audio capture stopped: \(error.localizedDescription)")
        stopRecognition()
        isRunning = false
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio else { return }
        guard let request = recognitionRequest else { return }
        guard sampleBuffer.isValid else { return }
        guard let pcmBuffer = makePCMBuffer(from: sampleBuffer) else { return }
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
