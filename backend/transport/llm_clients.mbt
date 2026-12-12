///|
/// Pluggable web-grounded LLM provider adapters (Gemini, OpenAI, Anthropic)
/// using OpenAPI-generated clients over `WasiHttpP3Transport`.

///|
fn format_transport_err(
  provider : String,
  err : @runtime.TransportError,
) -> String raise {
  @asyncCore.check_cancellation()
  match err {
    @runtime.TransportError::Cancelled => "\{provider} request cancelled"
    other => "\{provider} transport error: \{repr(other)}"
  }
}

///|
async fn call_gemini(
  transport : @wasiP3.WasiHttpP3Transport[@wasiP3.WasiP3ClientFn],
  model : String,
  key : String,
  system_prompt : String,
  user_prompt : String,
) -> Result[@llm.ParsedEnrichment, String] {
  let req = @geminiModel.GenerateContentRequest::new(
    system_instruction=@geminiModel.Content::new(
      parts=[@geminiModel.Part::new(text=system_prompt)],
    ),
    contents=[
      @geminiModel.Content::new(
        role="user",
        parts=[@geminiModel.Part::new(text=user_prompt)],
      ),
    ],
    tools=[@geminiModel.Tool::new(google_search=Json::empty_object())],
    generation_config=@geminiModel.GenerationConfig::new(temperature=0.2),
  )
  let resp = @gemini.GeminiClient::new(transport).generate_content(
    model~,
    x_goog_api_key=key,
    body=req,
  ) catch {
    @gemini.ApiError::Api(status~, ..) =>
      return Err("Gemini API returned HTTP \{status}")
    @gemini.ApiError::Transport(e) =>
      return Err(format_transport_err("Gemini", e))
    @gemini.ApiError::Decode(message~, ..) =>
      return Err("Gemini decode error: \{message}")
    @gemini.ApiError::InvalidParam(message~, ..) =>
      return Err("Gemini parameter error: \{message}")
  }
  match @llm.extract_gemini_response(resp) {
    Ok((text, citations)) =>
      @llm.parse_llm_enrichment_json(text, extra_sources=citations)
    Err(e) => Err(e)
  }
}

///|
async fn call_openai(
  transport : @wasiP3.WasiHttpP3Transport[@wasiP3.WasiP3ClientFn],
  model : String,
  key : String,
  system_prompt : String,
  user_prompt : String,
) -> Result[@llm.ParsedEnrichment, String] {
  let req = @openaiModel.CreateResponseRequest::new(
    model~,
    instructions=system_prompt,
    tools=[{ type_: "web_search_preview" }],
    input=user_prompt,
  )
  let resp = @openai.OpenAiClient::new(transport).create_response(
    authorization="Bearer " + key,
    body=req,
  ) catch {
    @openai.ApiError::Api(status~, ..) =>
      return Err("OpenAI API returned HTTP \{status}")
    @openai.ApiError::Transport(e) =>
      return Err(format_transport_err("OpenAI", e))
    @openai.ApiError::Decode(message~, ..) =>
      return Err("OpenAI decode error: \{message}")
    @openai.ApiError::InvalidParam(message~, ..) =>
      return Err("OpenAI parameter error: \{message}")
  }
  match @llm.extract_openai_response(resp) {
    Ok((text, citations)) =>
      @llm.parse_llm_enrichment_json(text, extra_sources=citations)
    Err(e) => Err(e)
  }
}

///|
async fn call_anthropic(
  transport : @wasiP3.WasiHttpP3Transport[@wasiP3.WasiP3ClientFn],
  model : String,
  key : String,
  system_prompt : String,
  user_prompt : String,
) -> Result[@llm.ParsedEnrichment, String] {
  let req = @anthropicModel.CreateMessageRequest::new(
    model~,
    max_tokens=2048,
    system=system_prompt,
    tools=[
      @anthropicModel.WebSearchTool::new(
        type_="web_search_20250305",
        name="web_search",
        max_uses=3,
      ),
    ],
    messages=[{ role: "user", content: user_prompt }],
  )
  let resp = @anthropic.AnthropicClient::new(transport).create_message(
    x_api_key=key,
    anthropic_version="2023-06-01",
    body=req,
  ) catch {
    @anthropic.ApiError::Api(status~, ..) =>
      return Err("Anthropic API returned HTTP \{status}")
    @anthropic.ApiError::Transport(e) =>
      return Err(format_transport_err("Anthropic", e))
    @anthropic.ApiError::Decode(message~, ..) =>
      return Err("Anthropic decode error: \{message}")
    @anthropic.ApiError::InvalidParam(message~, ..) =>
      return Err("Anthropic parameter error: \{message}")
  }
  match @llm.extract_anthropic_response(resp) {
    Ok((text, citations)) =>
      @llm.parse_llm_enrichment_json(text, extra_sources=citations)
    Err(e) => Err(e)
  }
}

///|
/// Call the configured LLM provider with live web search enabled and dedicated
/// system-instruction separation.
pub async fn call_configured_llm(
  provider : String,
  model : String,
  key : String,
  system_prompt : String,
  user_prompt : String,
) -> Result[@llm.ParsedEnrichment, String] {
  let transport = wasi_p3_transport()
  match provider {
    "gemini" => call_gemini(transport, model, key, system_prompt, user_prompt)
    "openai" => call_openai(transport, model, key, system_prompt, user_prompt)
    "anthropic" =>
      call_anthropic(transport, model, key, system_prompt, user_prompt)
    other => Err("Unsupported llm_provider '\{other}'")
  }
}
