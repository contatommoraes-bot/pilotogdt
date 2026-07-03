// Project-specific fallback middleware — runs after `attachSupabaseAuth`.
// If the generated attacher didn't populate the Authorization header (e.g.
// `supabase.auth.getSession()` returned null during a transient refresh right
// after a mutation), read the persisted Supabase session directly from
// localStorage and attach the bearer token so the subsequent serverFn call
// doesn't fail with "Unauthorized: No authorization header provided".
import { createMiddleware } from '@tanstack/react-start';

const PROJECT_REF =
  (import.meta as any).env?.VITE_SUPABASE_PROJECT_ID ||
  ((import.meta as any).env?.VITE_SUPABASE_URL || '')
    .replace('https://', '')
    .split('.')[0];

const STORAGE_KEY = PROJECT_REF ? `sb-${PROJECT_REF}-auth-token` : null;

function readLocalToken(): string | null {
  if (typeof window === 'undefined' || !STORAGE_KEY) return null;
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    const token =
      parsed?.access_token ||
      parsed?.currentSession?.access_token ||
      parsed?.session?.access_token ||
      null;
    if (!token) return null;
    const expiresAt =
      parsed?.expires_at ||
      parsed?.currentSession?.expires_at ||
      parsed?.session?.expires_at ||
      0;
    if (expiresAt && Date.now() / 1000 > Number(expiresAt)) return null;
    return token as string;
  } catch {
    return null;
  }
}

export const attachSupabaseAuthFallback = createMiddleware({ type: 'function' }).client(
  async ({ next, request }) => {
    const existing =
      (request as any)?.headers?.Authorization ||
      (request as any)?.headers?.authorization;
    if (existing) return next();
    const token = readLocalToken();
    if (!token) return next();
    return next({ headers: { Authorization: `Bearer ${token}` } });
  },
);
