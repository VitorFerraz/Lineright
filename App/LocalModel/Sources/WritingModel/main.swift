import Foundation
import MLXLLM
import MLXLMCommon

guard CommandLine.arguments.count >= 2 else { exit(1) }
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let model = try await LLMModelFactory.shared.loadContainer(
    configuration: ModelConfiguration(directory: directory))
if CommandLine.arguments.last == "--review" {
    // One request per line. Share only the weights, never a previous field's chat.
    while let line = readLine() {
        guard let prompt = try? JSONDecoder().decode([String].self, from: Data(line.utf8)),
              prompt.count == 4 else { exit(1) }
        let session = ChatSession(model, instructions: prompt[0],
                                  history: [.user(prompt[1]), .assistant(prompt[2])],
                                  generateParameters: GenerateParameters(maxTokens: 512, temperature: 0))
        let answer = try await session.respond(to: prompt[3])
        print(String(decoding: try JSONEncoder().encode(answer), as: UTF8.self))
        fflush(stdout)
    }
} else {
    let session = ChatSession(model, generateParameters: GenerateParameters(maxTokens: 32, temperature: 0))
    let answer = try await session.respond(to: "Correct the grammar. Return only the corrected sentence: She are happy.")
    guard answer.lowercased().contains("she is happy") else { exit(1) }
    print(answer)
}
