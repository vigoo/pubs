///|
/// Hierarchy synchronization (`TownAgent` / `CountryAgent`) for single mutations
/// and full authoritative country rebuilds, using typed `CountryKey` / `TownKey`
/// wrappers so country and town keys can never be transposed.

///|
/// Propagate a single place change into `TownAgent` and `CountryAgent` (handling
/// country/town reparenting and removal when status transitions to `Ignored`/`Deleted`).
async fn sync_hierarchy_for_upsert(
  prev : Place?,
  next : Place,
) -> Result[Unit, ApiError] {
  let prev_active = match prev {
    Some(old) => is_active_place(old)
    None => false
  }
  let next_active = is_active_place(next)
  let next_ck = place_country_key_typed(next)
  let next_tk = place_town_key_typed(next)
  let next_cn = place_country_name(next)
  let next_tn = place_town_name(next)

  if prev is Some(old) && prev_active {
    let old_ck = place_country_key_typed(old)
    let old_tk = place_town_key_typed(old)
    if !next_active || old_ck != next_ck || old_tk != next_tk {
      let old_cn = place_country_name(old)
      let old_town_summary = match
        with_town_agent(old_ck, old_tk, async fn(t) { t.remove_pub(old.id) }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      match
        with_country_agent(old_ck, async fn(c) {
          c.upsert_town(old_cn, old_town_summary)
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
  }

  if next_active {
    let summary = place_to_summary(next)
    let town_summary = match
      with_town_agent(next_ck, next_tk, async fn(t) {
        t.upsert_pub(next_cn, next_tn, summary)
      }) {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match
      with_country_agent(next_ck, async fn(c) {
        c.upsert_town(next_cn, town_summary)
      }) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(())
}

///|
/// Remove a deleted place from its parent `TownAgent` and `CountryAgent`.
async fn sync_hierarchy_for_delete(old : Place) -> Result[Unit, ApiError] {
  if !is_active_place(old) {
    return Ok(())
  }
  let ck = place_country_key_typed(old)
  let tk = place_town_key_typed(old)
  let cn = place_country_name(old)
  let town_summary = match
    with_town_agent(ck, tk, async fn(t) { t.remove_pub(old.id) }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  match
    with_country_agent(ck, async fn(c) { c.upsert_town(cn, town_summary) }) {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

///|
/// Authoritatively synchronize one `CountryAgent` and all of its child `TownAgent`s
/// from `CatalogAgent`'s materialized places map, clearing any orphaned towns.
async fn CatalogAgent::rebuild_single_country_hierarchy(
  self : Self,
  ck : @domain.CountryKey,
  cn : String,
) -> Result[Unit, ApiError] {
  let gen_before = self.hydration.generation()
  let ck_str = ck.as_str()
  let desired_towns : Map[String, (String, Array[PubSummary])] = Map([])
  for _, p in self.places {
    if !is_active_place(p) || place_country_key(p) != ck_str {
      continue
    }
    let tk = place_town_key(p)
    let tn = place_town_name(p)
    match desired_towns.get(tk) {
      Some((existing_name, arr)) => {
        arr.push(place_to_summary(p))
        desired_towns[tk] = (existing_name, arr)
      }
      None => desired_towns[tk] = (tn, [place_to_summary(p)])
    }
  }
  let existing_towns : Array[TownSummary] = try {
    with_country_agent(ck, async fn(c) { c.list_towns() })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err =>
      return Err(
        Upstream("CountryAgent '\{ck_str}' list_towns RPC failed: \{repr(err)}"),
      )
  }
  for old_t in existing_towns {
    if !desired_towns.contains(old_t.town_key) {
      let old_tk = @domain.TownKey::from_raw(old_t.town_key)
      let clear_res : Result[TownSummary, ApiError] = try {
        with_town_agent(ck, old_tk, async fn(t) {
          t.replace_all_pubs(cn, old_t.name, [])
        })
      } catch {
        err if @asyncCore.is_being_cancelled() => raise err
        err =>
          Err(
            Upstream(
              "TownAgent '\{ck_str}/\{old_t.town_key}' clear RPC failed: \{repr(err)}",
            ),
          )
      }
      match clear_res {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
  }
  let town_summaries : Array[TownSummary] = []
  for tk_str, entry in desired_towns {
    let (tn, pubs) = entry
    let tk = @domain.TownKey::from_raw(tk_str)
    let town_res : Result[TownSummary, ApiError] = try {
      with_town_agent(ck, tk, async fn(t) { t.replace_all_pubs(cn, tn, pubs) })
    } catch {
      err if @asyncCore.is_being_cancelled() => raise err
      err =>
        Err(
          Upstream(
            "TownAgent '\{ck_str}/\{tk_str}' replace RPC failed: \{repr(err)}",
          ),
        )
    }
    match town_res {
      Ok(ts) => town_summaries.push(ts)
      Err(e) => return Err(e)
    }
  }
  let country_res : Result[CountrySummary, ApiError] = try {
    with_country_agent(ck, async fn(c) {
      c.replace_all_towns(cn, town_summaries)
    })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err =>
      Err(
        Upstream(
          "CountryAgent '\{ck_str}' replace_all_towns RPC failed: \{repr(err)}",
        ),
      )
  }
  match country_res {
    Ok(_) => {
      if self.hydration.is_current(gen_before) {
        self.hydration.mark_country_done(ck_str)
      }
      Ok(())
    }
    Err(e) => Err(e)
  }
}

///|
/// Editor-only maintenance endpoint to authoritatively resynchronize `TownAgent` and
/// `CountryAgent` from `CatalogAgent`'s materialized places map, pruning any orphaned
/// pubs or ghost towns left behind by partial failures.
#derive.endpoint(post="/admin/rebuild-hierarchy")
#derive.endpoint_auth(true)
pub async fn CatalogAgent::rebuild_hierarchy(
  self : Self,
  principal : @common.Principal,
) -> Result[Int32, ApiError] {
  match require_editor(principal, self.allowed_editor_emails) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  // Collect all known countries (active, ignored, and tombstoned) so ghost towns can be pruned
  let country_names : Map[String, String] = Map([])
  let mut active_count = 0
  for _, p in self.places {
    let ck = place_country_key(p)
    if !country_names.contains(ck) {
      country_names[ck] = place_country_name(p)
    }
    if is_active_place(p) {
      active_count += 1
    }
  }
  for ts in self.tombstones.values() {
    let raw_cn = match ts.country {
      Some(c) if !c.trim().is_empty() => c.trim().to_owned()
      _ => "Unknown Country"
    }
    let ck = @domain.CountryKey::from_name(raw_cn).as_str()
    if !country_names.contains(ck) {
      country_names[ck] = raw_cn
    }
  }
  for ck_str, cn in country_names {
    match
      self.rebuild_single_country_hierarchy(
        @domain.CountryKey::from_raw(ck_str),
        cn,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(active_count)
}
