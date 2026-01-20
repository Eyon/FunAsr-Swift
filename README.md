# AliFunAsr-Swift

[![Swift 6](https://img.shields.io/badge/Swift-6.0-orange.svg)](https://swift.org)
[![Platform](https://img.shields.io/badge/Platform-iOS-lightgrey.svg)]()
[![License](https://img.shields.io/badge/License-MIT-blue.svg)]()

这是一个针对 **阿里云 FunASR 实时语音转写 (Real-time ASR)** 的现代化 Swift 封装库。

它将原本复杂的 C/C++ 风格底层 SDK (`nuisdk.framework`) 封装为符合 **Swift Concurrency** 标准的接口，解决了指针操作、内存管理、音频流处理和线程安全问题，让开发者可以在 SwiftUI 或 UIKit 中轻松实现实时语音识别。

---

## 📂 项目文件结构

*   `AliFunAsrSdkClient.swift`: **核心文件**。包含了对阿里 SDK 的封装、AVAudioEngine 音频处理和 Swift 并发逻辑。
*   `SimpleDemoView.swift`: **示例文件**。一个极简的 SwiftUI 视图，演示如何调用核心类。

---

## 🛠 集成指南 (Integration)

请严格按照以下顺序进行集成，确保 **Core Logic** (你的代码) 和 **Binary SDK** (阿里 SDK) 均被正确引入。

### 1. 导入核心 Swift 代码
将本仓库中的 **`AliFunAsrSdkClient.swift`** 文件拖入你的 Xcode 工程目录中。
*   *注意：确保在拖入时勾选 "Copy items if needed" 以及你的 "Target"。*

### 2. 下载并导入阿里底层 SDK
由于阿里 SDK 是二进制文件，无法直接包含在代码库中，你需要手动下载。

1.  **下载**: 前往阿里云官网下载最新的 iOS SDK 整合包：
    *   [官方下载地址 & 文档](https://help.aliyun.com/zh/model-studio/ios-sdk-for-fun-asr-real-time-service)
2.  **导入**: 解压下载包，将其中的 **`nuisdk.framework`** 拖入你的 Xcode 工程。
3.  **配置 Embed**: 在 Xcode Target 设置中：
    *   **General** -> **Frameworks, Libraries, and Embedded Content**
    *   找到 `nuisdk.framework`，将 Embed 选项务必设置为 **Embed & Sign**。

### 3. 配置 Bridging Header (桥接文件)
由于 `nuisdk` 是 C++ 编写的，Swift 项目需要桥接文件才能调用它。

1.  如果你的项目中没有 `YourProject-Bridging-Header.h`，请创建一个。
2.  在桥接文件中添加以下导入语句：
    ```objective-c
    #import <nuisdk/NeoNui.h>
    ```
3.  确保在 **Build Settings** -> **Swift Compiler - General** -> **Objective-C Bridging Header** 中正确指定了该文件的路径。

### 4. 权限设置
在 `Info.plist` 中添加麦克风权限描述，否则 App 会崩溃：
```xml
<key>NSMicrophoneUsageDescription</key>
<string>我们需要访问麦克风以进行实时语音识别。</string>
```


## 🚀 快速开始 (Usage)

你可以直接参考或复制 `SimpleDemoView.swift` 中的代码。以下是核心调用逻辑：

### 1. 初始化 Client

```swift
import SwiftUI

// 在 ViewModel 或 Controller 中持有 Client 实例
// 请前往阿里云控制台获取 appKey
let config = AliFunAsrClient.Config.standard(apiKey: "YOUR_ALI_API_KEY")
let client = AliFunAsrClient(config: config)
```

### 2. 实现代理 (Delegate)

```swift
class SpeechManager: AliFunAsrDelegate {
    
    init() {
        // 设置代理以接收回调
        client.delegate = self
    }
    
    // MARK: - AliFunAsrDelegate
    
    // 识别结果回调 (主线程)
    func funAsr(_ client: AliFunAsrClient, didOutput text: String, isFinal: Bool) {
        if isFinal {
            print("句子结束: \(text)") // 已确认的文本
        } else {
            print("实时流: \(text)")   // 正在变动的文本
        }
    }
    
    // 错误处理
    func funAsr(_ client: AliFunAsrClient, didFail error: Error) {
        print("识别出错: \(error.localizedDescription)")
    }
    
    // 录音状态变化
    func funAsr(_ client: AliFunAsrClient, isRecording: Bool) {
        print(isRecording ? "正在录音..." : "录音停止")
    }
}
```

### 3. 控制开始/停止

```swift
// 开始识别
client.start()

// 停止识别
client.stop()

// 销毁资源 (页面退出或不再使用时务必调用)
client.destroy()
```

---

## 📋 底层原理说明

本封装库 (`AliFunAsrSdkClient.swift`) 严格遵循阿里云官方推荐的生命周期，并做了 Swift 现代化改造：

1.  **Initialize**: 内部调用 `nui_initialize` 加载配置。
2.  **Start**: 
    - 建立 WebSocket 连接 (`nui_dialog_start`)。
    - 监听 `onNuiAudioStateChanged` 自动启动 `AVAudioEngine`。
3.  **Audio Loop (核心优化)**: 
    - 利用 `AVAudioEngine` 采集 PCM 数据。
    - **自动重采样**: 将麦克风默认采样率 (如 44.1k/48k) 实时转换为阿里要求的 **16k 16bit Mono**。
    - 通过 `onNuiNeedAudioData` 将数据喂给 SDK。
4.  **Stop**: 安全停止音频引擎并取消会话。

---

## 🔗 参考资料

*   [阿里云 FunASR iOS SDK 文档](https://help.aliyun.com/zh/model-studio/ios-sdk-for-fun-asr-real-time-service)

---

## License

MIT License.
Disclaimer: This project is an unofficial wrapper and is not affiliated with Alibaba Cloud.
