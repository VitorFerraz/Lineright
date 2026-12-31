import Foundation
import FoundationModels

struct Request: Decodable {
    let system: String
    let text: String
}

struct ResultRow: Encodable {
    let output: String
    let seconds: Double
    let failed: Bool
}

guard SystemLanguageModel.default.isAvailable else {
    fatalError("On-device Foundation Models unavailable")
}
while let line = readLine() {
    let request = try JSONDecoder().decode(Request.self, from: Data(line.utf8))
    let start = ProcessInfo.processInfo.systemUptime
    let session = LanguageModelSession(instructions: request.system)
    let response = try? await session.respond(
        to: request.text, options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 160))
    let row = ResultRow(output: response?.content ?? "",
                        seconds: ProcessInfo.processInfo.systemUptime - start, failed: response == nil)
    print(String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
    fflush(stdout)
}
