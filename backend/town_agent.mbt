///|
/// Durable aggregate agent indexing all active pubs within a single `(country_key, town_key)`.
#derive.agent(snapshotting="every_n(20)")
#derive(ToJson, FromJson)
pub struct TownAgent {
  priv country_key : String
  priv town_key : String
  priv mut country_name : String
  priv mut town_name : String
  priv pubs : Map[String, PubSummary]
}

///|
fn TownAgent::new(country_key : String, town_key : String) -> TownAgent {
  {
    country_key,
    town_key,
    country_name: country_key,
    town_name: town_key,
    pubs: Map([]),
  }
}

///|
fn TownAgent::build_summary(self : Self) -> TownSummary {
  let mut pub_count = 0
  let mut craft_beer_count = 0
  let mut rock_club_count = 0
  let mut pub_bar_count = 0
  for _, s in self.pubs {
    if s.status == Deleted || s.status == Ignored {
      continue
    }
    pub_count += 1
    match s.category {
      CraftBeer => craft_beer_count += 1
      RockClub => rock_club_count += 1
      PubBar => pub_bar_count += 1
      Other => ()
    }
  }
  {
    town_key: self.town_key,
    name: self.town_name,
    pub_count,
    craft_beer_count,
    rock_club_count,
    pub_bar_count,
  }
}

///|
/// List all active pub summaries in this town, sorted by relevance score desc then name asc.
#derive.read_only
pub fn TownAgent::list_pubs(self : Self) -> Array[PubSummary] {
  let out : Array[PubSummary] = []
  for _, s in self.pubs {
    if s.status != Deleted && s.status != Ignored {
      out.push(s)
    }
  }
  out.sort_by((a, b) => {
    if b.relevance_score != a.relevance_score {
      b.relevance_score.compare(a.relevance_score)
    } else {
      a.name.compare(b.name)
    }
  })
  out
}

///|
/// Return lightweight summary statistics for this town.
#derive.read_only
pub fn TownAgent::get_summary(self : Self) -> TownSummary {
  self.build_summary()
}

///|
/// Register or update a pub summary inside this town and return the updated `TownSummary`.
pub fn TownAgent::upsert_pub(
  self : Self,
  country_name : String,
  town_name : String,
  summary : PubSummary,
  principal : @common.Principal,
) -> Result[TownSummary, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !country_name.trim().is_empty() {
    self.country_name = country_name.trim().to_owned()
  }
  if !town_name.trim().is_empty() {
    self.town_name = town_name.trim().to_owned()
  }
  if summary.status == Deleted || summary.status == Ignored {
    self.pubs.remove(summary.id)
  } else {
    self.pubs[summary.id] = summary
  }
  Ok(self.build_summary())
}

///|
/// Remove a pub from this town and return the updated `TownSummary`.
pub fn TownAgent::remove_pub(
  self : Self,
  pub_id : String,
  principal : @common.Principal,
) -> Result[TownSummary, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.pubs.remove(pub_id)
  Ok(self.build_summary())
}

///|
/// Authoritatively replace all pubs in this town (used by `rebuild_hierarchy`
/// to remove any orphaned pubs cleanly in one RPC).
pub fn TownAgent::replace_all_pubs(
  self : Self,
  country_name : String,
  town_name : String,
  pubs : Array[PubSummary],
  principal : @common.Principal,
) -> Result[TownSummary, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !country_name.trim().is_empty() {
    self.country_name = country_name.trim().to_owned()
  }
  if !town_name.trim().is_empty() {
    self.town_name = town_name.trim().to_owned()
  }
  self.pubs.clear()
  for s in pubs {
    if s.status != Deleted && s.status != Ignored {
      self.pubs[s.id] = s
    }
  }
  Ok(self.build_summary())
}
