///|
/// Pluggable web-grounded LLM provider adapters (Gemini, OpenAI, Anthropic)
/// using OpenAPI-generated clients over `WasiHttpP3Transport`.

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
    "gemini" => {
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
      let client = @gemini.GeminiClient::new(transport)
      let resp = client.generate_content(
        model~,
        x_goog_api_key=key,
        body=req,
      ) catch {
        @gemini.ApiError::Transport(@runtime.TransportError::Cancelled) => {
          @asyncCore.check_cancellation()
          return Err("Gemini request cancelled")
        }
        @gemini.ApiError::Api(status~, ..) =>
          return Err("Gemini API returned HTTP \{status}")
        @gemini.ApiError::Transport(e) => {
          @asyncCore.check_cancellation()
          return Err("Gemini transport error: \{repr(e)}")
        }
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
    "openai" => {
      let req = @openaiModel.CreateResponseRequest::new(
        model~,
        instructions=system_prompt,
        tools=[{ type_: "web_search_preview" }],
        input=user_prompt,
      )
      let client = @openai.OpenAiClient::new(transport)
      let resp = client.create_response(
        authorization="Bearer " + key,
        body=req,
      ) catch {
        @openai.ApiError::Transport(@runtime.TransportError::Cancelled) => {
          @asyncCore.check_cancellation()
          return Err("OpenAI request cancelled")
        }
        @openai.ApiError::Api(status~, ..) =>
          return Err("OpenAI API returned HTTP \{status}")
        @openai.ApiError::Transport(e) => {
          @asyncCore.check_cancellation()
          return Err("OpenAI transport error: \{repr(e)}")
        }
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
    "anthropic" => {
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
      let client = @anthropic.AnthropicClient::new(transport)
      let resp = client.create_message(
        x_api_key=key,
        anthropic_version="2023-06-01",
        body=req,
      ) catch {
        @anthropic.ApiError::Transport(@runtime.TransportError::Cancelled) => {
          @asyncCore.check_cancellation()
          return Err("Anthropic request cancelled")
        }
        @anthropic.ApiError::Api(status~, ..) =>
          return Err("Anthropic API returned HTTP \{status}")
        @anthropic.ApiError::Transport(e) => {
          @asyncCore.check_cancellation()
          return Err("Anthropic transport error: \{repr(e)}")
        }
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
    other => Err("Unsupported llm_provider '\{other}'")
  }
}
