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
  let next_ck = place_country_key(next)
  let next_tk = place_town_key(next)
  let next_cn = place_country_name(next)
  let next_tn = place_town_name(next)

  if prev is Some(old) && prev_active {
    let old_ck = place_country_key(old)
    let old_tk = place_town_key(old)
    if !next_active || old_ck != next_ck || old_tk != next_tk {
      let old_cn = place_country_name(old)
      let old_town_res = TownAgentClient::scoped(old_ck, old_tk, async fn(t) {
        t.remove_pub(old.id)
      })
      let old_town_summary = match old_town_res {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      match
        CountryAgentClient::scoped(old_ck, async fn(c) {
          c.upsert_town(old_cn, old_town_summary)
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
  }

  if next_active {
    let summary = place_to_summary(next)
    let town_res = TownAgentClient::scoped(next_ck, next_tk, async fn(t) {
      t.upsert_pub(next_cn, next_tn, summary)
    })
    let town_summary = match town_res {
      Ok(s) => s
      Err(e) => return Err(e)
    }
    match
      CountryAgentClient::scoped(next_ck, async fn(c) {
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
  let ck = place_country_key(old)
  let tk = place_town_key(old)
  let cn = place_country_name(old)
  let town_res = TownAgentClient::scoped(ck, tk, async fn(t) {
    t.remove_pub(old.id)
  })
  let town_summary = match town_res {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  match
    CountryAgentClient::scoped(ck, async fn(c) {
      c.upsert_town(cn, town_summary)
    }) {
    Ok(_) => Ok(())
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
  // country_key -> (town_key -> (town_name, Array[PubSummary]))
  let by_country : Map[String, Map[String, (String, Array[PubSummary])]] = Map([])
  let mut active_count = 0

  for _, p in self.places {
    let ck = place_country_key(p)
    let cn = place_country_name(p)
    if !country_names.contains(ck) {
      country_names[ck] = cn
    }
    if !is_active_place(p) {
      continue
    }
    let tk = place_town_key(p)
    let tn = place_town_name(p)
    let towns_map = match by_country.get(ck) {
      Some(m) => m
      None => {
        let m : Map[String, (String, Array[PubSummary])] = Map([])
        by_country[ck] = m
        m
      }
    }
    match towns_map.get(tk) {
      Some((existing_name, arr)) => {
        arr.push(place_to_summary(p))
        towns_map[tk] = (existing_name, arr)
      }
      None => towns_map[tk] = (tn, [place_to_summary(p)])
    }
    active_count += 1
  }
  for _, ts in self.tombstones {
    if ts.country is Some(c) && !c.trim().is_empty() {
      let ck = slug_key(c)
      if !ck.is_empty() && !country_names.contains(ck) {
        country_names[ck] = c.trim().to_owned()
      }
    }
  }

  for ck, cn in country_names {
    let desired_towns = by_country.get(ck).unwrap_or(Map([]))
    // Query currently indexed towns in CountryAgent so orphaned towns are explicitly cleared
    let existing_towns = CountryAgentClient::scoped(ck, async fn(c) {
      c.list_towns()
    })
    for old_t in existing_towns {
      if !desired_towns.contains(old_t.town_key) {
        match
          TownAgentClient::scoped(ck, old_t.town_key, async fn(t) {
            t.replace_all_pubs(cn, old_t.name, [])
          }) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
    }
    let town_summaries : Array[TownSummary] = []
    for tk, entry in desired_towns {
      let (tn, pubs) = entry
      match
        TownAgentClient::scoped(ck, tk, async fn(t) {
          t.replace_all_pubs(cn, tn, pubs)
        }) {
        Ok(ts) => town_summaries.push(ts)
        Err(e) => return Err(e)
      }
    }
    match
      CountryAgentClient::scoped(ck, async fn(c) {
        c.replace_all_towns(cn, town_summaries)
      }) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(active_count)
}

///|
async fn CatalogAgent::rebuild_single_country_hierarchy(
  self : Self,
  ck : String,
  cn : String,
) -> Result[Unit, ApiError] {
  let desired_towns : Map[String, (String, Array[PubSummary])] = Map([])
  for _, p in self.places {
    if !is_active_place(p) || place_country_key(p) != ck {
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
    CountryAgentClient::scoped(ck, async fn(c) { c.list_towns() })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err =>
      return Err(
        Upstream("CountryAgent '\{ck}' list_towns RPC failed: \{repr(err)}"),
      )
  }
  for old_t in existing_towns {
    if !desired_towns.contains(old_t.town_key) {
      let clear_res : Result[TownSummary, ApiError] = try {
        TownAgentClient::scoped(ck, old_t.town_key, async fn(t) {
          t.replace_all_pubs(cn, old_t.name, [])
        })
      } catch {
        err if @asyncCore.is_being_cancelled() => raise err
        err =>
          Err(
            Upstream(
              "TownAgent '\{ck}/\{old_t.town_key}' clear RPC failed: \{repr(err)}",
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
  for tk, entry in desired_towns {
    let (tn, pubs) = entry
    let town_res : Result[TownSummary, ApiError] = try {
      TownAgentClient::scoped(ck, tk, async fn(t) {
        t.replace_all_pubs(cn, tn, pubs)
      })
    } catch {
      err if @asyncCore.is_being_cancelled() => raise err
      err =>
        Err(
          Upstream("TownAgent '\{ck}/\{tk}' replace RPC failed: \{repr(err)}"),
        )
    }
    match town_res {
      Ok(ts) => town_summaries.push(ts)
      Err(e) => return Err(e)
    }
  }
  let country_res : Result[CountrySummary, ApiError] = try {
    CountryAgentClient::scoped(ck, async fn(c) {
      c.replace_all_towns(cn, town_summaries)
    })
  } catch {
    err if @asyncCore.is_being_cancelled() => raise err
    err =>
      Err(
        Upstream("CountryAgent '\{ck}' replace_all_towns RPC failed: \{repr(err)}"),
      )
  }
  match country_res {
    Ok(_) => {
      self.pending_country_rebuilds.remove(ck)
      Ok(())
    }
    Err(e) => Err(e)
  }
}
