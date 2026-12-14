// Port of upstream 9ee453916 and ed02716c0 (compact_remote_v2_attempt.rs).
enum CodexCompactionOutputFormat {
    static func resolve(_ format: AgentStructuredOutputFormat?, model: String) -> AgentStructuredOutputFormat? {
        let model = model.hasPrefix("openai.") ? String(model.dropFirst("openai.".count)) : model
        let legacy = model == "gpt-5" || model.hasPrefix("gpt-5-") ||
            model == "gpt-5.1" || model.hasPrefix("gpt-5.1-") ||
            ((model == "gpt-5.2" || model.hasPrefix("gpt-5.2-")) && !model.hasPrefix("gpt-5.2-codex")) ||
            model == "gpt-5.4-nano" || model.hasPrefix("gpt-5.4-nano-")
        return legacy ? nil : format
    }
}
