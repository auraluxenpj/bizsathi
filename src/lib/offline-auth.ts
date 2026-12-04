export interface AuthenticatedRouteState {
  hasSession: boolean;
  isOnline: boolean;
  hasValidatedUser: boolean;
}

/**
 * A persisted Supabase session permits entry to the app shell offline.
 * Online entry still requires successful server-side user validation.
 * This does not grant access to uncached data or bypass server authorization.
 */
export function shouldAllowAuthenticatedRoute(state: AuthenticatedRouteState): boolean {
  if (!state.hasSession) return false;
  if (!state.isOnline) return true;
  return state.hasValidatedUser;
}
