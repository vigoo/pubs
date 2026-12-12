///|
/// Durable aggregate agent indexing all active towns within a single country.
#derive.agent(snapshotting="every_n(20)")
#derive(ToJson, FromJson)
pub struct CountryAgent {
  priv country_key : String
  priv mut country_name : String
  priv towns : Map[String, TownSummary]
}

///|
fn CountryAgent::new(country_key : String) -> CountryAgent {
  { country_key, country_name: country_key, towns: Map([]) }
}

///|
fn CountryAgent::build_summary(self : Self) -> CountrySummary {
  let mut pub_count = 0
  let mut town_count = 0
  for _, t in self.towns {
    if t.pub_count > 0 {
      pub_count += t.pub_count
      town_count += 1
    }
  }
  {
    country_key: self.country_key,
    name: self.country_name,
    pub_count,
    town_count,
  }
}

///|
/// List all towns with active pubs in this country, sorted by pub count desc then name asc.
#derive.read_only
pub fn CountryAgent::list_towns(self : Self) -> Array[TownSummary] {
  let out : Array[TownSummary] = []
  for _, t in self.towns {
    if t.pub_count > 0 {
      out.push(t)
    }
  }
  out.sort_by((a, b) => {
    if b.pub_count != a.pub_count {
      b.pub_count.compare(a.pub_count)
    } else {
      a.name.compare(b.name)
    }
  })
  out
}

///|
/// Return summary statistics for this country.
#derive.read_only
pub fn CountryAgent::get_summary(self : Self) -> CountrySummary {
  self.build_summary()
}

///|
/// Register, update, or prune (when `pub_count == 0`) a town inside this country.
pub fn CountryAgent::upsert_town(
  self : Self,
  country_name : String,
  town : TownSummary,
  principal : @common.Principal,
) -> Result[CountrySummary, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !country_name.trim().is_empty() {
    self.country_name = country_name.trim().to_owned()
  }
  if town.pub_count <= 0 {
    self.towns.remove(town.town_key)
  } else {
    self.towns[town.town_key] = town
  }
  Ok(self.build_summary())
}

///|
/// Authoritatively replace all towns in this country (used by `rebuild_hierarchy`
/// to prune ghost towns cleanly in one RPC).
pub fn CountryAgent::replace_all_towns(
  self : Self,
  country_name : String,
  towns : Array[TownSummary],
  principal : @common.Principal,
) -> Result[CountrySummary, ApiError] {
  match require_internal_caller(principal) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !country_name.trim().is_empty() {
    self.country_name = country_name.trim().to_owned()
  }
  self.towns.clear()
  for t in towns {
    if t.pub_count > 0 {
      self.towns[t.town_key] = t
    }
  }
  Ok(self.build_summary())
}
