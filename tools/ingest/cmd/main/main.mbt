///|
fn get_opt(m : @argparse.Matches, key : String, default : String) -> String {
  match m.values.get(key) {
    Some([v, ..]) => v
    _ => default
  }
}

///|
fn parse_non_neg_int_opt(
  m : @argparse.Matches,
  key : String,
  default : Int32,
) -> Int32 {
  match m.values.get(key) {
    Some([v, ..]) => {
      let parsed : Int32 = @string.from_str(v.trim()) catch {
        _ => {
          println("Error: --\{key} must be a non-negative integer, got '\{v}'")
          @env.exit(2)
        }
      }
      if parsed < 0 {
        println("Error: --\{key} must be >= 0, got \{parsed}")
        @env.exit(2)
      }
      parsed
    }
    _ => default
  }
}

///|
fn parse_non_neg_double_opt(
  m : @argparse.Matches,
  key : String,
  default : Double,
) -> Double {
  match m.values.get(key) {
    Some([v, ..]) => {
      let parsed : Double = @string.from_str(v.trim()) catch {
        _ => {
          println("Error: --\{key} must be a non-negative number, got '\{v}'")
          @env.exit(2)
        }
      }
      if parsed.is_nan() || parsed.is_inf() || parsed < 0.0 {
        println("Error: --\{key} must be a finite number >= 0, got '\{v}'")
        @env.exit(2)
      }
      parsed
    }
    _ => default
  }
}

///|
fn get_flag(m : @argparse.Matches, key : String) -> Bool {
  m.flags.get(key).unwrap_or(false)
}

///|
fn build_cli() -> @argparse.Command {
  let build_cmd = @argparse.Command(
    "build",
    about="Parse Timeline.json, untappd-checkins.csv, exposure-mentions.json, and places-cache.json into database.json",
    options=[
      @argparse.OptionArg(
        "timeline",
        long="timeline",
        default_values=["../../Timeline.json"],
        about="Path to iOS Google Maps Timeline.json",
      ),
      @argparse.OptionArg(
        "untappd",
        long="untappd",
        default_values=["../../untappd-checkins.csv"],
        about="Path to Untappd check-ins CSV export",
      ),
      @argparse.OptionArg(
        "exposure",
        long="exposure",
        about="Path to structured Exposure mentions JSON (default: ../../data/exposure-mentions.json)",
      ),
      @argparse.OptionArg(
        "places-cache",
        long="places-cache",
        about="Path to cached Google Places JSON (default: ../../data/places-cache.json)",
      ),
      @argparse.OptionArg(
        "out",
        long="out",
        default_values=["../../data/database.json"],
        about="Output path for merged database.json",
      ),
    ],
    flags=[
      @argparse.FlagArg(
        "include-home-work",
        long="include-home-work",
        about="Include Timeline places labeled purely as Home or Work",
      ),
      @argparse.FlagArg(
        "no-preserve",
        long="no-preserve",
        about="Do not preserve existing triage status/notes from output file",
      ),
    ],
  )
  let resolve_cmd = @argparse.Command(
    "resolve-places",
    about="Resolve unseen Timeline placeIDs via Google Places API (New) into places-cache.json",
    options=[
      @argparse.OptionArg(
        "timeline",
        long="timeline",
        default_values=["../../Timeline.json"],
        about="Path to iOS Google Maps Timeline.json",
      ),
      @argparse.OptionArg(
        "places-cache",
        long="places-cache",
        default_values=["../../data/places-cache.json"],
        about="Path to cached Google Places JSON",
      ),
      @argparse.OptionArg(
        "api-key",
        long="api-key",
        env="GOOGLE_PLACES_API_KEY",
        about="Google Places API key (or GOOGLE_PLACES_API_KEY env var)",
      ),
      @argparse.OptionArg(
        "limit",
        long="limit",
        default_values=["0"],
        about="Max number of places to resolve in this run (0 = all eligible)",
      ),
      @argparse.OptionArg(
        "min-duration",
        long="min-duration",
        default_values=["0"],
        about="Minimum max visit duration in minutes to resolve",
      ),
      @argparse.OptionArg(
        "concurrency",
        long="concurrency",
        default_values=["8"],
        about="Max concurrent Google Places API requests",
      ),
      @argparse.OptionArg(
        "delay-ms",
        long="delay-ms",
        default_values=["0"],
        about="Optional delay in milliseconds per worker after each request",
      ),
      @argparse.OptionArg(
        "checkpoint-every",
        long="checkpoint-every",
        default_values=["50"],
        about="Save places-cache.json every N resolved places",
      ),
    ],
  )
  let stats_cmd = @argparse.Command(
    "stats",
    about="Print a summary report from database.json",
    options=[
      @argparse.OptionArg(
        "db",
        long="db",
        default_values=["../../data/database.json"],
        about="Path to database.json",
      ),
      @argparse.OptionArg(
        "top",
        long="top",
        default_values=["25"],
        about="Number of top candidates to display",
      ),
    ],
  )
  let export_web_cmd = @argparse.Command(
    "export-web",
    about="Export a compact JSON catalog of classified venues for the web frontend",
    options=[
      @argparse.OptionArg(
        "db",
        long="db",
        default_values=["../../data/database.json"],
        about="Path to database.json",
      ),
      @argparse.OptionArg(
        "out",
        long="out",
        default_values=["../../web/catalog.json"],
        about="Output path for compact web catalog JSON",
      ),
    ],
    flags=[
      @argparse.FlagArg(
        "include-other",
        long="include-other",
        about="Also include unclassified 'other' Timeline places",
      ),
    ],
  )
  let push_cmd = @argparse.Command(
    "push",
    about="Push classified venues from local database.json into a Golem Hops & Amps backend",
    options=[
      @argparse.OptionArg(
        "db",
        long="db",
        default_values=["../../data/database.json"],
        about="Path to database.json",
      ),
      @argparse.OptionArg(
        "url",
        long="url",
        default_values=["http://pubs.localhost:9006"],
        about="Base URL of the Golem Hops & Amps server",
      ),
      @argparse.OptionArg(
        "batch-size",
        long="batch-size",
        default_values=["50"],
        about="Number of venues per /api/import/catalog batch (1-200)",
      ),
      @argparse.OptionArg(
        "test-auth-email",
        long="test-auth-email",
        default_values=[""],
        about="Local dev X-Test-Auth email (e.g. editor@local.test)",
      ),
      @argparse.OptionArg(
        "cookie",
        long="cookie",
        default_values=[""],
        env="PUBS_AUTH_COOKIE",
        about="Session Cookie header for authenticated remote deployments",
      ),
    ],
    flags=[
      @argparse.FlagArg(
        "include-other",
        long="include-other",
        about="Also push unclassified 'other' Timeline places",
      ),
      @argparse.FlagArg(
        "dry-run",
        long="dry-run",
        about="Parse and count batches without sending HTTP requests",
      ),
    ],
  )
  @argparse.Command(
    "pubs-ingest",
    about="Deterministic ingestion and merging tool for personal craft beer & rock club catalog",
    version="0.1.0",
    subcommand_required=true,
    subcommands=[build_cmd, resolve_cmd, stats_cmd, export_web_cmd, push_cmd],
  )
}

///|
fn print_stats(db : @model.Database, top_n : Int32) -> Unit {
  let s = db.stats
  println("=== Database Summary (schema v\{db.schema_version}) ===")
  println("Total candidates:        \{s.total_candidates}")
  println(
    "  craft_beer:            \{s.craft_beer_count} | rock_club: \{s.rock_club_count} | pub_bar: \{s.pub_bar_count} | other: \{s.other_count}",
  )
  println(
    "Sources:                 timeline=\{s.from_timeline}, untappd=\{s.from_untappd}, exposure=\{s.from_exposure}",
  )
  println("Merged Timeline+Untappd: \{s.merged_timeline_untappd}")
  println("Matched Exposure named:  \{s.matched_exposure_named}")
  println(
    "Google Places resolved:  \{s.resolved_google_places} (unresolved: \{s.unresolved_google_places})",
  )
  println(
    "Raw activity:            \{s.total_timeline_visits} timeline visits, \{s.total_untappd_checkins} untappd check-ins, \{s.total_trips} trips",
  )
  println("Unnamed Exposure notes:  \{db.unmatched_exposure_mentions.length()}")
  let countries : Map[String, Int32] = Map([])
  for c in db.candidates {
    if c.category == "other" {
      continue
    }
    let cn = c.country.unwrap_or("Unknown")
    countries[cn] = countries.get(cn).unwrap_or(0) + 1
  }
  let country_pairs : Array[(String, Int32)] = []
  for k, v in countries {
    country_pairs.push((k, v))
  }
  country_pairs.sort_by((a, b) => {
    if b.1 != a.1 {
      b.1.compare(a.1)
    } else {
      a.0.compare(b.0)
    }
  })
  println("\nTop countries (craft_beer / rock_club / pub_bar):")
  let max_c = if country_pairs.length() < 12 {
    country_pairs.length()
  } else {
    12
  }
  for i in 0..<max_c {
    let (cn, cnt) = country_pairs[i]
    println("  \{cn}: \{cnt}")
  }
  println("\nTop \{top_n} ranked candidates:")
  let limit = if db.candidates.length() < top_n {
    db.candidates.length()
  } else {
    top_n
  }
  for i in 0..<limit {
    let c = db.candidates[i]
    let loc_label = match (c.city, c.country) {
      (Some(ci), Some(co)) => "\{ci}, \{co}"
      (None, Some(co)) => co
      (Some(ci), None) => ci
      (None, None) => "-"
    }
    let srcs = c.sources.join("+")
    println(
      "  \{i + 1}. [\{c.relevance_score}] \{c.name} (\{loc_label}) — \{c.category} | \{srcs} | visits=\{c.visit_count} checkins=\{c.untappd_checkin_count} exp=\{c.exposure_mentions.length()}",
    )
  }
}

///|
async fn run_build(m : @argparse.Matches) -> Unit {
  let timeline_path = get_opt(m, "timeline", "../../Timeline.json")
  let untappd_path = get_opt(m, "untappd", "../../untappd-checkins.csv")
  let exposure_opt = m.values.get("exposure")
  let exposure_explicit = exposure_opt is Some([_, ..])
  let exposure_path = get_opt(
    m, "exposure", "../../data/exposure-mentions.json",
  )
  let cache_opt = m.values.get("places-cache")
  let cache_explicit = cache_opt is Some([_, ..])
  let cache_path = get_opt(m, "places-cache", "../../data/places-cache.json")
  let out_path = get_opt(m, "out", "../../data/database.json")
  let include_hw = get_flag(m, "include-home-work")
  let preserve = !get_flag(m, "no-preserve")
  println("Reading Timeline from \{timeline_path}...")
  let timeline_raw = @fs.read_text(timeline_path)
  let tl_data = @timeline.parse_timeline(
    timeline_raw,
    include_home_work=include_hw,
  )
  println(
    "  Parsed \{tl_data.places.length()} places, \{tl_data.total_visits} visits, \{tl_data.trips.length()} trips (skipped \{tl_data.skipped_home_work_places} Home/Work places / \{tl_data.skipped_home_work_visits} visits)",
  )
  println("Reading Untappd CSV from \{untappd_path}...")
  let untappd_raw = @fs.read_text(untappd_path)
  let untappd_data = @untappd.parse_untappd(untappd_raw)
  println(
    "  Parsed \{untappd_data.venues.length()} venues from \{untappd_data.total_checkins} check-ins (skipped \{untappd_data.skipped_no_venue} blank, \{untappd_data.skipped_home} home)",
  )
  println("Reading Exposure mentions from \{exposure_path}...")
  let exposure_data : @model.ExposureDataset = if @fs.exists(exposure_path) {
    let raw = @fs.read_text(exposure_path)
    @exposure.parse_exposure(raw)
  } else if exposure_explicit {
    println("Error: --exposure file not found: \{exposure_path}")
    @env.exit(1)
  } else {
    println(
      "  WARN: default Exposure file not found (\{exposure_path}); continuing without Exposure mentions.",
    )
    { source: "", scanned_at: "", total_stories: 0, stories: [], mentions: [], }
  }
  println(
    "  Loaded \{exposure_data.mentions.length()} Exposure mentions across \{exposure_data.stories.length()} stories",
  )
  if cache_explicit && !@fs.exists(cache_path) {
    println("Error: --places-cache file not found: \{cache_path}")
    @env.exit(1)
  } else if !@fs.exists(cache_path) {
    println(
      "  WARN: default places cache not found (\{cache_path}); continuing without Google Places enrichment.",
    )
  }
  let places_cache = load_places_cache(cache_path)
  println("Loaded \{places_cache.length()} cached Google Places details")
  let existing : @model.Database? = if preserve && @fs.exists(out_path) {
    let raw = @fs.read_text(out_path)
    if raw.trim().is_empty() {
      None
    } else {
      let j = @json.parse(raw) catch {
        err => {
          println(
            "Error: existing \{out_path} is not valid JSON (\{err}). Re-run with --no-preserve to overwrite.",
          )
          @env.exit(1)
        }
      }
      let db : @model.Database = @json.from_json(j) catch {
        err => {
          println(
            "Error: existing \{out_path} failed schema decode (\{err}). Re-run with --no-preserve to overwrite.",
          )
          @env.exit(1)
        }
      }
      Some(db)
    }
  } else {
    None
  }
  println("Merging sources...")
  let db = @merge.build_database(
    timeline=tl_data,
    untappd=untappd_data,
    exposure=exposure_data,
    places_cache~,
    existing?,
  )
  println("Writing \{out_path} atomically...")
  let out_json = @json.to_json(db).stringify(indent=2)
  atomic_write_text(out_path, out_json)
  println("Done!\n")
  print_stats(db, 20)
}

///|
async fn run_resolve(m : @argparse.Matches) -> Unit {
  let timeline_path = get_opt(m, "timeline", "../../Timeline.json")
  let cache_path = get_opt(m, "places-cache", "../../data/places-cache.json")
  let api_key = get_opt(m, "api-key", "")
  if api_key.is_empty() {
    println(
      "Error: Google Places API key required via --api-key or GOOGLE_PLACES_API_KEY",
    )
    @env.exit(1)
  }
  let limit = parse_non_neg_int_opt(m, "limit", 0)
  let min_dur = parse_non_neg_double_opt(m, "min-duration", 0.0)
  let concurrency = parse_non_neg_int_opt(m, "concurrency", 8)
  let delay_ms = parse_non_neg_int_opt(m, "delay-ms", 0)
  let checkpoint_every = parse_non_neg_int_opt(m, "checkpoint-every", 50)
  println("Reading Timeline from \{timeline_path}...")
  let tl_raw = @fs.read_text(timeline_path)
  let tl_data = @timeline.parse_timeline(tl_raw)
  let cache = load_places_cache(cache_path)
  let base_transport = @core_async.CoreAsyncTransport::new(timeout_ms=15000)
  defer base_transport.close()
  let transport = @runtime.RetryTransport::new(
    base_transport,
    sleep_ms=ms => @async.sleep(ms),
    jitter=make_retry_jitter(),
  )
  let fetched_at = @timeutil.utc_date_from_unix_ms(@async.now())
  let stats = @places.resolve_places_into_cache(
    tl_data.places,
    cache~,
    transport~,
    api_key~,
    fetched_at~,
    min_duration_minutes=min_dur,
    limit~,
    concurrency~,
    delay_ms~,
    checkpoint_every~,
    on_checkpoint=c => save_places_cache(cache_path, c),
    on_log=msg => println(msg),
  )
  println(
    "Finished resolving: \{stats.resolved} resolved, \{stats.not_found} not_found (cached), \{stats.failed} failed.",
  )
  if stats.aborted_auth ||
    (stats.failed > 0 && stats.resolved == 0 && stats.not_found == 0) {
    @env.exit(1)
  }
}

///|
async fn run_stats(m : @argparse.Matches) -> Unit {
  let db_path = get_opt(m, "db", "../../data/database.json")
  let top_n = parse_non_neg_int_opt(m, "top", 25)
  let raw = @fs.read_text(db_path)
  let j = @json.parse(raw)
  let db : @model.Database = @json.from_json(j)
  print_stats(db, top_n)
}

///|
async fn run_export_web(m : @argparse.Matches) -> Unit {
  let db_path = get_opt(m, "db", "../../data/database.json")
  let out_path = get_opt(m, "out", "../../web/catalog.json")
  let include_other = get_flag(m, "include-other")
  let raw = @fs.read_text(db_path)
  let j = @json.parse(raw)
  let db : @model.Database = @json.from_json(j)
  let web_places : Array[@model.PlaceCandidate] = []
  for c in db.candidates {
    if !include_other && c.category == "other" {
      continue
    }
    if c.status == "ignored" {
      continue
    }
    web_places.push({ ..c, timeline_visits: [], })
  }
  let out_json = @json.to_json(web_places).stringify()
  atomic_write_text(out_path, out_json)
  let js_path = if out_path.has_suffix(".json") {
    let prefix = out_path.strip_suffix(".json").unwrap().to_owned()
    "\{prefix}_data.js"
  } else {
    "\{out_path}.js"
  }
  // Escape `<` and JS line/paragraph separators so inline `<script>` embedding is airtight
  let safe_js_json = out_json
    .replace_all(old="<", new="\\u003c")
    .replace_all(old="\u{2028}", new="\\u2028")
    .replace_all(old="\u{2029}", new="\\u2029")
  atomic_write_text(js_path, "window.__PUBS_CATALOG__ = \{safe_js_json};\n")
  println(
    "Exported \{web_places.length()} places (\{out_json.length()} chars) to \{out_path} and \{js_path}",
  )
}

///|
async fn main {
  let cmd = build_cli()
  let raw_args = @env.args()
  let argv : Array[String] = if raw_args.length() > 1 {
    raw_args[1:].to_owned()
  } else {
    []
  }
  match cmd.parse_outcome(argv~, env=@env.get_env_vars()) {
    @argparse.ParseOutcome::Help(text) => println(text)
    @argparse.ParseOutcome::Version(text) => println(text)
    @argparse.ParseOutcome::Failed(err) => {
      println(err.to_string())
      @env.exit(2)
    }
    @argparse.ParseOutcome::Parsed(matches) =>
      try {
        match matches.subcommand {
          Some(("build", sub)) => run_build(sub)
          Some(("resolve-places", sub)) => run_resolve(sub)
          Some(("stats", sub)) => run_stats(sub)
          Some(("export-web", sub)) => run_export_web(sub)
          Some(("push", sub)) => run_push(sub)
          _ => println(cmd.render_help())
        }
      } catch {
        err => {
          println("Fatal error: \{err}")
          @env.exit(1)
        }
      }
  }
}
