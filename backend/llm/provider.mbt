///|
/// Strongly typed LLM provider configuration and enrichment confidence levels.

///|
#derive(Debug, Eq)
pub(all) enum LlmProvider {
  Gemini
  OpenAi
  Anthropic
}

///|
/// Validated LLM provider + safe model name, constructible exclusively via `parse_llm_config`.
#derive(Debug, Eq)
pub struct ResolvedLlmConfig {
  priv provider : LlmProvider
  priv model : String
}

///|
pub fn ResolvedLlmConfig::provider(self : ResolvedLlmConfig) -> LlmProvider {
  self.provider
}

///|
pub fn ResolvedLlmConfig::model(self : ResolvedLlmConfig) -> String {
  self.model
}

///|
/// Parse and validate `llm_provider` and `llm_model` up front so misconfiguration
/// fails early with a clear validation message.
pub fn parse_llm_config(
  provider_raw : String,
  model_raw : String,
) -> Result[ResolvedLlmConfig, String] {
  let provider = provider_raw.trim().to_owned().to_lower()
  let model_clean = model_raw.trim().to_owned()
  match provider {
    "gemini" => {
      let model = if model_clean.is_empty() {
        "gemini-2.5-flash"
      } else {
        model_clean
      }
      if !is_safe_model_name(model) {
        return Err("Invalid Gemini model name configured")
      }
      Ok({ provider: Gemini, model })
    }
    "" | "openai" => {
      let model = if model_clean.is_empty() {
        "gpt-6.1-terra"
      } else {
        model_clean
      }
      if !is_safe_model_name(model) {
        return Err("Invalid OpenAI model name configured")
      }
      Ok({ provider: OpenAi, model })
    }
    "anthropic" => {
      let model = if model_clean.is_empty() {
        "claude-sonnet-4-5"
      } else {
        model_clean
      }
      if !is_safe_model_name(model) {
        return Err("Invalid Anthropic model name configured")
      }
      Ok({ provider: Anthropic, model })
    }
    other =>
      Err(
        "Unsupported llm_provider '\{other}'. Expected 'gemini', 'openai', or 'anthropic'.",
      )
  }
}

///|
#derive(Debug, Eq)
pub(all) enum Confidence {
  High
  Medium
  Low
}

///|
pub fn Confidence::from_sources(
  has_google : Bool,
  has_llm : Bool,
) -> Confidence {
  match (has_google, has_llm) {
    (true, true) => High
    (true, false) | (false, true) => Medium
    (false, false) => Low
  }
}

///|
pub fn Confidence::to_wire(self : Confidence) -> String {
  match self {
    High => "high"
    Medium => "medium"
    Low => "low"
  }
}
