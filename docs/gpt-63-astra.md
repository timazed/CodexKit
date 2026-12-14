# GPT-6.3 Astra

Ported from openai/codex 219674a39 (#67276). Select `.gpt63Astra` explicitly; the SDK's existing default remains unchanged. The bundled context window is 272,000 tokens. Upstream advertises a maximum configurable window of 872,000; the SDK uses the default for capacity checks.

The catalog describes text, image, and audio capability. CodexKit currently accepts text and image request attachments; catalog audio metadata does not add an audio input API.

`ReasoningEffort.persistent` retains `persistent` in settings and encodes `disabled` for Responses, following upstream reasoning normalization. This is an inference setting only: CodexKit does not implement upstream's persistent agent instructions, 24-hour work budget, proactive delegation, or provider-side pause/resume. Host execution limits continue to apply. Model access remains account-dependent.

Discovery uses client version `0.177.4`. A live read-only session probe returned GPT-6.3 at that version and omitted it at `0.166.0`; low and persistent inference requests both completed. Provider availability may differ by account.
