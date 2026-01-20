//
//  AliFunAsrClient.swift
//  Curio
//
//  Created by John (Apple Developer Relations Partner) on 1/20/26.
//

import Foundation
import AVFoundation

// MARK: - Delegate Interface
public protocol AliFunAsrDelegate: AnyObject {
    func funAsr(_ client: AliFunAsrClient, didOutput text: String, isFinal: Bool)
    func funAsr(_ client: AliFunAsrClient, didFail error: Error)
    func funAsr(_ client: AliFunAsrClient, isRecording: Bool)
}

// MARK: - Client Implementation
public final class AliFunAsrClient: NSObject, @unchecked Sendable {
    
    // MARK: - Configuration
    public struct Config: Sendable {
        let apiKey: String
        let token: String? // FunASR often requires a token vs just API Key depending on gateway
        let serverURL: String
        let model: String
        
        public static func standard(apiKey: String) -> Config {
            .init(apiKey: apiKey, token: nil,
                  serverURL: "wss://dashscope.aliyuncs.com/api-ws/v1/inference",
                  model: "fun-asr-realtime")
        }
    }
    
    // MARK: - Properties
    public weak var delegate: AliFunAsrDelegate?
    
    private let config: Config
    private let nui: NeoNui? = .get_instance()
    private let audioEngine = AVAudioEngine()
    private let queue = DispatchQueue(label: "com.curio.asr.queue", qos: .userInteractive)
    
    // Audio Buffering (Thread-Safe)
    private let bufferLock = NSLock()
    private var pcmBuffer = Data()
    
    // State
    private var isEngineRunning = false
    
    // MARK: - Lifecycle
    public init(config: Config) {
        self.config = config
        super.init()
        setupSDK()
    }
    
    deinit {
        destroy()
    }
    
    // MARK: - Public API
    public func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.configureAudioSession()
            
            // 1. Configure NUI
            let cfg = [
                "model": self.config.model,
                "sr_format": "pcm",
                "sample_rate": 16000,
                "semantic_punctuation_enabled": true
            ] as [String : Any]
            
            guard let cfgData = try? JSONSerialization.data(withJSONObject: ["nls_config": cfg, "service_type": 4]),
                  let cfgStr = String(data: cfgData, encoding: .utf8) else { return }
            
            self.nui?.nui_set_params(cfgStr.cString(using: .utf8))
            
            // 2. Start Dialog
            let auth = ["apikey": self.config.apiKey]
            let authStr = (try? JSONSerialization.data(withJSONObject: auth)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            self.nui?.nui_dialog_start(MODE_P2T, dialogParam: authStr.cString(using: .utf8))
        }
    }
    
    public func stop() {
        queue.async { [weak self] in
            self?.nui?.nui_dialog_cancel(false)
            self?.stopAudioEngine()
        }
    }
    
    public func destroy() {
        stop()
        nui?.nui_release()
    }
    
    // MARK: - Internal Setup
    private func setupSDK() {
        // NUI requires a writable path for logs/assets
        let cachePath = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("asr_core").path
        try? FileManager.default.createDirectory(atPath: cachePath, withIntermediateDirectories: true)
        
        let params: [String: Any] = [
            "url": config.serverURL,
            "apikey": config.apiKey, 
            "service_mode": "1",
            "debug_path": cachePath
        ]
        
        if let json = (try? JSONSerialization.data(withJSONObject: params)).flatMap({ String(data: $0, encoding: .utf8) }) {
            nui?.delegate = self
            nui?.nui_initialize(json.cString(using: .utf8), logLevel: NUI_LOG_LEVEL_NONE, saveLog: false)
        }
    }
    
    private func configureAudioSession() {
        // Essential for iOS mic access
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - NeoNui Delegate (C-Bridge)
extension AliFunAsrClient: NeoNuiSdkDelegate {
    
    public func onNuiAudioStateChanged(_ state: NuiAudioState) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch state {
            case STATE_OPEN:
                self.startAudioEngine()
                self.delegate?.funAsr(self, isRecording: true)
            case STATE_CLOSE, STATE_PAUSE:
                self.stopAudioEngine()
                self.delegate?.funAsr(self, isRecording: false)
            default: break
            }
        }
    }
    
    public func onNuiNeedAudioData(_ audioData: UnsafeMutablePointer<Int8>?, length len: Int32) -> Int32 {
        bufferLock.lock()
        defer { bufferLock.unlock() }
        
        let reqSize = Int(len)
        guard pcmBuffer.count >= reqSize, let ptr = audioData else { return 0 }
        
        // Efficient copy
        pcmBuffer.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            ptr.withMemoryRebound(to: UInt8.self, capacity: reqSize) { targetPtr in
                targetPtr.update(from: baseAddress.assumingMemoryBound(to: UInt8.self), count: reqSize)
            }
        }
        
        // Optimized removal: In Swift 6, use new Data slicing or reset strategy.
        // For simplicity and safety in this specific bridged context:
        pcmBuffer.removeFirst(reqSize)
        
        return len
    }
    
    public func onNuiEventCallback(_ event: NuiCallbackEvent, dialog: Int, kwsResult: UnsafePointer<Int8>?, asrResult: UnsafePointer<Int8>?, ifFinish: Bool, retCode: Int32) {
        
        if event == EVENT_ASR_ERROR {
            Task { @MainActor in delegate?.funAsr(self, didFail: NSError(domain: "AliAsr", code: Int(retCode))) }
            return
        }
        
        guard (event == EVENT_ASR_PARTIAL_RESULT || event == EVENT_SENTENCE_END),
              let resultPtr = nui?.nui_get_all_response(),
              let json = try? JSONSerialization.jsonObject(with: Data(bytes: resultPtr, count: Int(strlen(resultPtr)))) as? [String: Any],
              let payload = json["payload"] as? [String: Any],
              let output = payload["output"] as? [String: Any],
              let sentence = output["sentence"] as? [String: Any],
              let text = sentence["text"] as? String, !text.isEmpty
        else { return }
        
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.delegate?.funAsr(self, didOutput: text, isFinal: event == EVENT_SENTENCE_END)
        }
    }
    
    // Unused stubs required by protocol
    public func onNuiRmsChanged(_ rms: Float) {}
    public func onNuiLogTrackCallback(_ level: NuiSdkLogLevel, logMessage: UnsafePointer<Int8>?) {}
}

// MARK: - Audio Engine (The Heavy Lifting)
private extension AliFunAsrClient {
    
    func startAudioEngine() {
        guard !isEngineRunning else { return }
        isEngineRunning = true
        
        // Clear buffer safely
        bufferLock.lock()
        pcmBuffer.removeAll()
        bufferLock.unlock()
        
        let inputNode = audioEngine.inputNode
        let bus = 0
        let inputFormat = inputNode.outputFormat(forBus: bus)
        
        // Target: 16k, Mono, PCM Int16
        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            print("[ASR] Format Error")
            return
        }
        
        inputNode.removeTap(onBus: bus)
        inputNode.installTap(onBus: bus, bufferSize: 1024, format: inputFormat) { [weak self] (buffer, _) in
            guard let self else { return }
            
            // Calculate frame capacity for resampling
            let ratio = 16000 / inputFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
            
            guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            
            var error: NSError?
            let inputBlock: AVAudioConverterInputBlock = { _, status in
                status.pointee = .haveData
                return buffer
            }
            
            converter.convert(to: outputBuffer, error: &error, withInputFrom: inputBlock)
            
            if let channelData = outputBuffer.int16ChannelData {
                let bytes = Data(bytes: channelData[0], count: Int(outputBuffer.frameLength) * 2)
                self.bufferLock.lock()
                self.pcmBuffer.append(bytes)
                self.bufferLock.unlock()
            }
        }
        
        audioEngine.prepare()
        try? audioEngine.start()
    }
    
    func stopAudioEngine() {
        guard isEngineRunning else { return }
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        isEngineRunning = false
    }
}

