import FluidAudio
import Foundation

struct TranscriptionResult: Sendable {
    let text: String
    let audioSeconds: Double
    let processingSeconds: Double
    let model: String
}

enum TranscriberError: Error {
    case notParakeet(String)
    case superseded
    case modelKeepsFailing
}

actor Transcriber {
    typealias StatusReport = @Sendable (SpeechModel, ModelState) -> Void

    private var loaded: (model: SpeechModel, manager: AsrManager)?
    private var loading: (model: SpeechModel, task: Task<AsrManager, Error>)?
    private let report: StatusReport
    private let booster = VocabularyBooster()
    private var scriptFilter: Language?
    private let coherePipeline = CoherePipeline()
    private var cohere: CoherePipeline.LoadedModels?
    private var cohereLoading: Task<CoherePipeline.LoadedModels, Error>?
    private var cohereLanguage: CohereAsrConfig.Language?
    private static let downloadableVersions: [AsrModelVersion] = [.ultra, .redux, .v2, .v3]

    init(report: @escaping StatusReport = { _, _ in }) {
        self.report = report
    }

    func isReady(_ model: SpeechModel) -> Bool {
        model == .cohereNano ? cohere != nil : loaded?.model == model
    }

    func prepareVocabulary(_ terms: [VocabularyTerm]) async throws {
        try await booster.prepare(terms: terms)
    }

    func setLanguages(_ languages: [SpeechLanguage]) {
        scriptFilter = SpeechLanguage.scriptFilter(for: languages)
        cohereLanguage = CohereModel.language(for: languages)
    }

    /// Choosing a model stops the download of any other, also when the chosen one is already loaded, and deletes its partial files
    func prepare(_ model: SpeechModel) async throws {
        if let loading, loading.model != model {
            loading.task.cancel()
            self.loading = nil
            if let version = loading.model.modelVersion, !loading.model.isDownloaded {
                Task { await remove(version) }
            }
        }
        if model == .cohereNano {
            _ = try await cohereModels()
            return
        }
        guard model.modelVersion != nil else { return }
        _ = try await manager(for: model)
    }

    /// macOS drops an idle model from the Neural Engine, and the next transcription then waits for it to load again,
    /// behind whatever else the system is compiling. A second of silence makes that wait happen now.
    func keepWarm() async {
        let started = ContinuousClock.now
        if let cohere {
            _ = try? await coherePipeline.transcribe(audio: Self.silence, models: cohere, language: .english)
        } else if let loaded {
            await Self.warmUp(loaded.manager)
        } else {
            return
        }
        let elapsed = ContinuousClock.now - started
        if elapsed > .seconds(1) { Log.app.notice("Speech model had gone cold, back in \(elapsed.wholeMilliseconds) ms") }
    }

    func removeUnusedModels(keeping model: SpeechModel) async {
        let inUse = [model.modelVersion, loading?.model.modelVersion].compactMap { $0 }
        for version in Self.downloadableVersions where !inUse.contains(version) {
            await remove(version)
        }
        if model != .cohereNano, cohereLoading == nil, FileManager.default.fileExists(atPath: CohereModel.directory.path) {
            cohere = nil
            try? FileManager.default.removeItem(at: CohereModel.directory)
            report(.cohereNano, .notLoaded)
            Log.app.notice("Removed unused model \(CohereModel.checkpoint.rawValue)")
        }
    }

    /// Waits for a load of the model to end, also one that was just cancelled, before deleting its files
    private func remove(_ version: AsrModelVersion) async {
        let directory = AsrModels.defaultCacheDirectory(for: version)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try await ModelLoadGuard.speechModel(version).remove()
            if let removed = SpeechModel.allCases.first(where: { $0.modelVersion == version }) {
                report(removed, .notLoaded)
            }
            Log.app.notice("Removed unused model \(directory.lastPathComponent)")
        } catch {
            Log.app.error("Removing unused model \(directory.lastPathComponent) failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    func transcribe(_ samples: [Float], model: SpeechModel, vocabulary: [String]) async throws -> TranscriptionResult {
        if model == .cohereNano {
            let result = try await coherePipeline.transcribeLong(audio: samples, models: cohereModels(), language: cohereLanguage)
            let seconds = Double(samples.count) / Double(CohereAsrConfig.sampleRate)
            return TranscriptionResult(text: result.text, audioSeconds: seconds, processingSeconds: result.totalSeconds, model: model.rawValue)
        }
        let manager = try await manager(for: model)
        var decoderState = TdtDecoderState.make()
        let result = try await manager.transcribe(samples, decoderState: &decoderState, language: scriptFilter)
        let text = await booster.rescore(result, samples: samples, words: vocabulary)
        return TranscriptionResult(text: text, audioSeconds: result.duration, processingSeconds: result.processingTime, model: model.rawValue)
    }

    /// FluidAudio shares one progress stream per model, and two readers crash it. Live chunks run side by side, so they pass no `progress`.
    func recognize(_ samples: [Float], model: SpeechModel, progress: (@Sendable (Double) -> Void)? = nil) async throws -> ASRResult {
        let manager = try await manager(for: model)
        var reporter: Task<Void, any Error>?
        if let progress {
            let fractions = await manager.transcriptionProgressStream
            reporter = Task {
                for try await fraction in fractions { progress(fraction) }
            }
        }
        defer { reporter?.cancel() }
        var decoderState = TdtDecoderState.make()
        return try await manager.transcribe(samples, decoderState: &decoderState, language: scriptFilter)
    }

    private func manager(for model: SpeechModel) async throws -> AsrManager {
        if let loaded, loaded.model == model { return loaded.manager }
        let task: Task<AsrManager, Error>
        if let loading, loading.model == model {
            task = loading.task
        } else {
            loading?.task.cancel()
            task = makeLoadTask(for: model)
            loading = (model, task)
        }
        defer { if loading?.task == task { loading = nil } }
        do {
            let manager = try await task.value
            guard !task.isCancelled else { throw CancellationError() }
            loaded = (model, manager)
            return manager
        } catch where task.isCancelled {
            report(model, .notLoaded)
            throw TranscriberError.superseded
        } catch TranscriberError.modelKeepsFailing {
            Log.app.error("Model \(model.rawValue) skipped: its last three loads never finished")
            report(model, .failed("This model keeps failing to load. Pick another one"))
            throw TranscriberError.modelKeepsFailing
        } catch {
            Log.app.error("Model \(model.rawValue) failed: \(error.localizedDescription, privacy: .public)")
            report(model, .failed(model.isDownloaded ? "Could not load the model" : "Download failed. Check your connection"))
            throw error
        }
    }

    private func makeLoadTask(for model: SpeechModel) -> Task<AsrManager, Error> {
        let report = report
        return Task {
            guard let version = model.modelVersion else { throw TranscriberError.notParakeet(model.rawValue) }
            let loadStart = ContinuousClock.now
            report(model, .downloading(fraction: 0))
            let loaded = try await ModelLoadGuard.speechModel(version).run { start in
                let models = try await AsrModels.downloadAndLoad(version: version) { progress in
                    start.coreML(on: progress)
                    switch progress.phase {
                    case .listing, .downloading:
                        report(model, .downloading(fraction: progress.fractionCompleted))
                    case .compiling:
                        report(model, .compiling)
                    }
                }
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                return manager
            }
            guard let manager = loaded else { throw TranscriberError.modelKeepsFailing }
            let loadMs = (ContinuousClock.now - loadStart).wholeMilliseconds
            let warmStart = ContinuousClock.now
            await Self.warmUp(manager)
            let warmMs = (ContinuousClock.now - warmStart).wholeMilliseconds
            Log.app.notice("Parakeet \(model.rawValue) cold load \(loadMs) ms, warm-up \(warmMs) ms")
            report(model, .ready(bytes: Self.directorySize(AsrModels.defaultCacheDirectory(for: version))))
            return manager
        }
    }

    private func cohereModels() async throws -> CoherePipeline.LoadedModels {
        if let cohere { return cohere }
        let task = cohereLoading ?? makeCohereLoadTask()
        cohereLoading = task
        defer { if cohereLoading == task { cohereLoading = nil } }
        do {
            let models = try await task.value
            cohere = models
            return models
        } catch {
            Log.app.error("Model \(SpeechModel.cohereNano.rawValue) failed: \(error.localizedDescription, privacy: .public)")
            report(.cohereNano, .failed(CohereModel.isDownloaded ? "Could not load the model" : "Download failed. Check your connection"))
            throw error
        }
    }

    private func makeCohereLoadTask() -> Task<CoherePipeline.LoadedModels, Error> {
        let report = report
        let pipeline = coherePipeline
        return Task {
            let model = SpeechModel.cohereNano
            let directory = CohereModel.directory
            let loadStart = ContinuousClock.now
            if !CohereModel.isDownloaded {
                report(model, .downloading(fraction: 0))
                try await ModelHub.download(CohereModel.checkpoint.repo, to: MLModelConfigurationUtils.defaultModelsDirectory()) { progress in
                    switch progress.phase {
                    case .listing, .downloading:
                        report(model, .downloading(fraction: progress.fractionCompleted))
                    case .compiling:
                        report(model, .compiling)
                    }
                }
            }
            report(model, .compiling)
            let models = try await CoherePipeline.loadModels(
                encoderDir: directory, decoderDir: directory, vocabDir: directory,
                model: CohereModel.checkpoint, wordTimestamps: false)
            _ = try? await pipeline.transcribe(audio: Self.silence, models: models, language: .english)
            Log.app.notice("Cohere \(CohereModel.checkpoint.rawValue) ready in \((ContinuousClock.now - loadStart).wholeMilliseconds) ms")
            report(model, .ready(bytes: Self.directorySize(directory)))
            return models
        }
    }

    private static let silence = [Float](repeating: 0, count: Int(RecordingFilter.sampleRate))

    private static func warmUp(_ manager: AsrManager) async {
        var decoderState = TdtDecoderState.make()
        do {
            _ = try await manager.transcribe(silence, decoderState: &decoderState)
        } catch {
            Log.app.error("Parakeet warm-up failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    private static func directorySize(_ directory: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys)
        return (files?.allObjects as? [URL] ?? []).reduce(0) { total, url in
            let size = (try? url.resourceValues(forKeys: Set(keys)).totalFileAllocatedSize) ?? 0
            return total + Int64(size)
        }
    }
}

extension SpeechModel {
    var isDownloaded: Bool {
        if self == .cohereNano { return CohereModel.isDownloaded }
        guard let modelVersion else { return true }
        return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: modelVersion), version: modelVersion)
    }

    var modelVersion: AsrModelVersion? {
        switch self {
        case .parakeetUltra: .ultra
        case .parakeetEnglish: .v2
        case .cohereNano, .appleSpeech: nil
        }
    }
}

final class SpeechEngine: Sendable {
    private let parakeet: Transcriber
    private let apple = AppleSpeechTranscriber()

    init(parakeet: Transcriber) {
        self.parakeet = parakeet
    }

    func prepare(_ model: SpeechModel) async throws {
        try await parakeet.prepare(model)
        if model == .appleSpeech {
            try await apple.prepare(locale: Self.locale)
        }
    }

    func keepWarm() async {
        await parakeet.keepWarm()
    }

    func transcribe(_ samples: [Float], model: SpeechModel, vocabulary: [String]) async throws -> TranscriptionResult {
        if await parakeet.isReady(model) {
            return try await parakeet.transcribe(samples, model: model, vocabulary: vocabulary)
        }
        if model != .appleSpeech { Log.app.notice("Parakeet not ready, using Apple speech") }
        return try await apple.transcribe(samples, locale: Self.locale, vocabulary: vocabulary)
    }

    func transcribeFile(_ url: URL, model: SpeechModel, vocabulary: [String]) async throws -> TranscriptionResult {
        let samples = try AudioConverter().resampleAudioFile(url)
        return try await transcribe(samples, model: model, vocabulary: vocabulary)
    }

    static var locale: Locale {
        Locale.current.language.languageCode == "de" ? Locale(identifier: "de_DE") : Locale(identifier: "en_US")
    }
}
