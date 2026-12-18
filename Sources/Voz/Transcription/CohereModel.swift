import FluidAudio
import Foundation

enum CohereModel {
    static let checkpoint = CohereAsrConfig.Model.transcribe2Nano

    static var directory: URL {
        MLModelConfigurationUtils.defaultModelsDirectory(for: checkpoint.repo)
    }

    /// The word timestamp set carries the `x * x` encoder and v4 decoder; the base set still squares with fp16 `pow`,
    /// which decodes garbage on some Neural Engines (FluidAudio #1242).
    static var isDownloaded: Bool {
        ModelNames.CohereTranscribe.requiredModelsWithWordTimestamps.allSatisfy {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    static func language(for languages: [SpeechLanguage]) -> CohereAsrConfig.Language? {
        guard languages.count == 1, let language = languages.first else { return nil }
        return CohereAsrConfig.Language(rawValue: language.rawValue)
    }
}
