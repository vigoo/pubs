///|
let tmp_seq : Ref[Int32] = { val: 0, }

///|
/// Atomically write UTF-8 text via a unique temporary sibling file + `rename(replace=true)`,
/// cleaning up the temporary file if writing or renaming fails.
async fn atomic_write_text(path : String, text : String) -> Unit {
  tmp_seq.val += 1
  let nonce = @async.now()
  let tmp_path = "\{path}.tmp.\{nonce}.\{tmp_seq.val}"
  errdefer @async.protect_from_cancel(() => {
    try {
      if @fs.exists(tmp_path) {
        @fs.remove(tmp_path)
      }
    } catch {
      _ => ()
    }
  })
  @fs.write_text(tmp_path, text)
  @fs.rename(tmp_path, path, replace=true)
}

///|
/// Load `places-cache.json` if it exists; returns an empty map otherwise.
async fn load_places_cache(path : String) -> Map[String, @model.CachedPlace] {
  if !@fs.exists(path) {
    return Map([])
  }
  let raw = @fs.read_text(path)
  if raw.trim().is_empty() {
    return Map([])
  }
  let j = @json.parse(raw)
  @json.from_json(j)
}

///|
/// Atomically save `places-cache.json` pretty-printed.
async fn save_places_cache(
  path : String,
  cache : Map[String, @model.CachedPlace],
) -> Unit {
  let text = @json.to_json(cache).stringify(indent=2)
  atomic_write_text(path, text)
}

///|
/// Simple deterministic LCG jitter for `RetryTransport` so concurrent workers
/// desynchronize on HTTP 429 bursts without requiring external RNG crates.
fn make_retry_jitter() -> (Int32) -> Int32 {
  let state : Ref[Int64] = { val: @async.now() ^ 0x5DEECE66DL, }
  fn(delay_ms : Int32) -> Int32 {
    if delay_ms <= 0 {
      return 0
    }
    state.val = (state.val * 6364136223846793005L + 1442695040888963407L) &
      0x7FFFFFFFL
    let spread = (delay_ms / 2).max(1)
    let offset = (state.val % spread.to_int64()).to_int()
    delay_ms / 2 + offset
  }
}
