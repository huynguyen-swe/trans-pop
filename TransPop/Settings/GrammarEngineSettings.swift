import AppKit
import SwiftUI

/// Settings → Engines → Grammar and polish engine: Apple Intelligence (with its status) or a custom LLM
/// (API URL, key, model, Test). Used by Fix grammar and Polish.
struct GrammarEngineSettings: View {
    @Bindable var settings: AppSettings

    @State private var apiKey = ""
    @State private var testResult: TestResult?
    @State private var isTesting = false

    /// Read when Settings opens and when TransPop becomes active again, as after a visit to System Settings.
    @State private var unavailability = Self.readUnavailability()

    enum TestResult: Equatable {
        case connected
        case failed(String)
    }

    var body: some View {
        Picker(selection: $settings.rewriteEngine) {
            ForEach(RewriteEngineKind.allCases, id: \.self) { engine in
                Text(engine.displayName).tag(engine)
            }
        } label: {
            Text("Grammar and polish engine")
            Text(engineNote)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            unavailability = Self.readUnavailability()
        }
        if settings.rewriteEngine == .appleIntelligence,
           unavailability == .appleIntelligenceNotEnabled {
            Button("Open System Settings…") { AppleIntelligenceModel.openSystemSettings() }
        }
        if settings.rewriteEngine == .customLLM {
            TextField("API URL", text: $settings.customLLMURL, prompt: Text("https://api.example.com/v1"))
            if !settings.customLLMURL.isEmpty, case .failure(let problem) = settings.customLLM.endpoint() {
                Text(problem.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
            SecureField("API key", text: $apiKey, prompt: Text("Optional"))
                .onChange(of: apiKey) { _, key in settings.customLLMKey = key }
            TextField("Model", text: $settings.customLLMModel, prompt: Text("Model name"))
            LabeledContent {
                Button(isTesting ? "Testing…" : "Test") { test() }
                    .disabled(isTesting || !settings.customLLM.isComplete)
            } label: {
                switch testResult {
                case .connected?:
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed(let message)?:
                    Text(message).foregroundStyle(.red)
                case nil:
                    Text("Sends “Hello world” to check the settings.").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))
        }
    }

    private var engineNote: String {
        switch settings.rewriteEngine {
        case .customLLM:
            return "Text you fix or polish is sent to this server."
        case .appleIntelligence:
            return Self.appleIntelligenceNote(unavailability)
        }
    }

    static func appleIntelligenceNote(_ unavailability: ModelUnavailability?) -> String {
        switch unavailability {
        case nil:
            "On this Mac; nothing is sent over the network."
        case .appleIntelligenceNotEnabled?:
            "Apple Intelligence is turned off. Fix grammar only checks spelling, and Polish isn't available."
        case .modelNotReady?:
            "Apple Intelligence is still getting ready. Until then, Fix grammar only checks spelling, and Polish isn't available."
        case .deviceNotEligible?:
            "This Mac doesn't support Apple Intelligence. To fix grammar and polish text, choose Custom LLM."
        }
    }

    /// `--selftest-settings --apple-intelligence off|preparing|unsupported` shows that state instead of the Mac's.
    private static func readUnavailability() -> ModelUnavailability? {
        #if DEBUG
        let arguments = CommandLine.arguments
        if arguments.contains("--selftest-settings"), let index = arguments.firstIndex(of: "--apple-intelligence"),
           arguments.indices.contains(index + 1) {
            switch arguments[index + 1] {
            case "off": return .appleIntelligenceNotEnabled
            case "preparing": return .modelNotReady
            case "unsupported": return .deviceNotEligible
            default: break
            }
        }
        #endif
        return AppleIntelligenceModel().unavailability
    }

    init(settings: AppSettings) {
        self.settings = settings
        _apiKey = State(initialValue: settings.customLLMKey)
    }

    private func test() {
        isTesting = true
        testResult = nil
        let model = ChatCompletionsModel(configuration: settings.customLLM)
        let task = GrammarFixTask()
        let request = TaggedPrompt.request(for: "Hello world", instructions: task.instructions, task: task.task(tag:))
        Task {
            defer { isTesting = false }
            do {
                _ = try await model.respond(to: request)
                testResult = .connected
            } catch RewriteModelError.cutOff {
                testResult = .connected
            } catch RewriteModelError.serviceRefused(let issue) {
                testResult = .failed(issue.message)
            } catch RewriteModelError.serviceUnreachable(let reason) {
                testResult = .failed("Couldn't reach the server (\(reason)).")
            } catch {
                testResult = .failed("The test failed.")
            }
        }
    }
}
