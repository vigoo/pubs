///|
/// Full-viewport authentication & access gate rendered whenever the user is
/// unauthenticated, session status is still being checked, or the signed-in
/// user has been banned by an administrator.
pub fn view_auth_gate(
  s : @state.AppState,
  emit : @cmd.Emit[@state.Msg],
) -> @html.Html {
  let card_body : Array[@html.Html] = [
    @html.div(class="auth-gate-brand", [
      @html.h1(class="auth-gate-title", "Pubs"),
      @html.p(class="auth-gate-sub", "Craft Beer & Rock Club Atlas"),
    ]),
  ]
  if !s.session_checked {
    card_body.push(
      @html.div(
        class="auth-gate-status",
        attrs=@html.Attrs::build().role("status").aria_live("polite"),
        "Checking your session...",
      ),
    )
  } else if s.session.authenticated && s.session.banned {
    let who = s.session.email.unwrap_or("Your account")
    card_body.push(
      @html.div(
        class="auth-gate-banned",
        attrs=@html.Attrs::build().role("alert"),
        [
          @html.h2(class="auth-gate-heading", "Access Denied"),
          @html.p(
            class="auth-gate-copy",
            "Signed in as \{who}. This account does not have access to this Pubs catalog.",
          ),
          match s.session.ban_reason {
            Some(reason) if !reason.trim().is_empty() =>
              @html.p(class="auth-gate-reason", "Reason: \{reason}")
            _ => @html.nothing
          },
        ],
      ),
    )
    card_body.push(
      @html.div(class="auth-gate-actions", [
        @html.button(
          type_="button",
          class="action-btn primary auth-gate-btn",
          on_click=emit(SignOut),
          "Sign out",
        ),
      ]),
    )
  } else {
    card_body.push(
      @html.p(
        class="auth-gate-copy",
        "This personal travel atlas is private. Sign in with your Google account to browse the map and venues.",
      ),
    )
    if s.auth_error is Some(err) {
      card_body.push(
        @html.div(
          class="form-error",
          attrs=@html.Attrs::build().role("alert"),
          err,
        ),
      )
    }
    let actions : Array[@html.Html] = [
      @html.button(
        type_="button",
        class="action-btn primary auth-gate-btn",
        disabled=s.auth_starting,
        on_click=emit(StartLogin),
        if s.auth_starting {
          "Signing in..."
        } else if s.is_localhost {
          "Sign in (Local Admin)"
        } else {
          "Sign in with Google"
        },
      ),
    ]
    if s.is_localhost {
      actions.push(
        @html.button(
          type_="button",
          class="action-btn auth-gate-btn",
          disabled=s.auth_starting,
          on_click=emit(DevSignInLocalReader),
          "Sign in as Local Reader (guest@local.test)",
        ),
      )
    }
    card_body.push(@html.div(class="auth-gate-actions", actions))
  }
  @html.div(
    class="auth-gate",
    attrs=@html.Attrs::build().role("region").aria_label("Authentication"),
    [@html.div(class="auth-gate-card", card_body)],
  )
}
