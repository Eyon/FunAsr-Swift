//
//  SimpleDemoView.swift
//  AliFunAsrSdk
//
//  Created by John on 1/20/26.
//

import SwiftUI

// 1. 极简适配器 (ViewModel)
@Observable @MainActor
final class AsrDemoModel: AliFunAsrDelegate {
    var text = "Waiting..."
    var isRecording = false
    
    // 请提醒用户替换为真实的 API Key
    private let client = AliFunAsrClient(config: .standard(apiKey: "YOUR_ALI_API_KEY"))

    init() { client.delegate = self }

    func toggle() {
        isRecording ? client.stop() : client.start()
    }

    // Delegate 回调
    nonisolated func funAsr(_ client: AliFunAsrClient, didOutput content: String, isFinal: Bool) {
        Task { @MainActor in
            // 简单的拼接演示：仅追加最终确认的句子
            if isFinal { text += content }
        }
    }

    nonisolated func funAsr(_ client: AliFunAsrClient, didFail error: Error) {
        Task { @MainActor in text = "Error: \(error.localizedDescription)" }
    }

    nonisolated func funAsr(_ client: AliFunAsrClient, isRecording: Bool) {
        Task { @MainActor in self.isRecording = isRecording }
    }
}

// 2. 极简视图
struct SimpleDemoView: View {
    @State private var model = AsrDemoModel()

    var body: some View {
        VStack(spacing: 20) {
            ScrollView {
                Text(model.text)
                    .padding()
            }
            
            Button(model.isRecording ? "Stop Recording" : "Start Recording") {
                model.toggle()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}

#Preview {
    SimpleDemoView()
}
