# admin-users-server-functions.md — código integral das server functions alteradas

**Documento inerte.** Este arquivo mostra o conteúdo que os arquivos reais em `src/` **teriam** após a implementação. **Nada é aplicado a `src/` no v16.**

## Escopo

Arquivo real afetado após aprovação:
- `src/lib/api/user-management.functions.ts` (substituído integralmente)
- `src/hooks/use-current-profile.ts` (mantém interface, muda RPC subjacente)
- `src/components/ProfileGate.tsx` (passa a chamar `rpc_get_my_access_state`)

Nenhum outro arquivo de aplicação é alterado.

## 1. `src/lib/api/user-management.functions.ts` (integral pós-v16)

```typescript
import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

export type AppRole = "admin" | "gerencia" | "coordenacao" | "supervisao" | "consulta" | "supervisor";
export type UserStatus = "active" | "pending" | "disabled";

export const APP_ROLES: AppRole[] = ["admin","gerencia","coordenacao","supervisao","consulta"];
export const ROLE_LABELS: Record<AppRole,string> = {
  admin:"Administrador", gerencia:"Gerência", coordenacao:"Coordenação",
  supervisao:"Supervisão", consulta:"Consulta", supervisor:"Supervisor (legado)",
};

export interface UserProfileRow {
  id: string; auth_user_id: string; email: string; full_name: string | null;
  role: AppRole; status: UserStatus; last_login_at: string | null;
  created_at: string; updated_at: string;
}
export interface AccessState {
  profile_id: string; auth_user_id: string; email: string;
  full_name: string | null; role: AppRole; status: UserStatus;
  needs_first_access: boolean; is_blocked: boolean;
  block_reason: string | null; generated_at: string;
}

/** R1 — bootstrap universal (pending/active/disabled). */
export const getMyAccessState = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("rpc_get_my_access_state");
    if (error) throw new Error(error.message);
    return data as AccessState;
  });

/** A17 — chamado quando needs_first_access=true. */
export const finalizeFirstAccess = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("rpc_admin_user_finalize_first_access");
    if (error) throw new Error(error.message);
    return data as { ok: boolean; noop?: boolean };
  });

/** R2 — lista usuários (admin). */
export const listUsers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("rpc_admin_users_list");
    if (error) throw new Error(error.message);
    return (data ?? []) as UserProfileRow[];
  });

/** A1 → A2 → C1 orquestra service_role no Auth. */
export const inviteUser = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { email: string; full_name?: string; role: AppRole; redirect_to?: string }) => d)
  .handler(async ({ data, context }) => {
    const { data: invitationId, error: e1 } = await context.supabase
      .rpc("rpc_admin_user_invite_start",
        { _email: data.email, _role: data.role, _full_name: data.full_name ?? null });
    if (e1) throw new Error(e1.message);

    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data: invited, error: eInv } = await supabaseAdmin.auth.admin
      .inviteUserByEmail(data.email, { data: { gdt_invitation_id: invitationId }, redirectTo: data.redirect_to });

    if (eInv || !invited?.user) {
      await supabaseAdmin.rpc("rpc_admin_invitation_complete",
        { _invitation_id: invitationId, _outcome: "failed", _auth_probe: { error: eInv?.message ?? null } });
      throw new Error(eInv?.message ?? "invite_failed");
    }

    await context.supabase.rpc("rpc_admin_user_invite_mark_sent", { _invitation_id: invitationId });
    return { ok: true, invitation_id: invitationId };
  });

/** A8 → C6 — link de acesso. */
export const generateAccessLink = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string; email: string; redirect_to?: string }) => d)
  .handler(async ({ data, context }) => {
    const { data: attemptId, error: e1 } = await context.supabase
      .rpc("rpc_admin_access_link_start", { _target_profile_id: data.target_profile_id });
    if (e1) throw new Error(e1.message);

    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data: link, error: eLink } = await (supabaseAdmin as any).auth.admin
      .generateLink({ type: "recovery", email: data.email,
                      options: data.redirect_to ? { redirectTo: data.redirect_to } : undefined });
    if (eLink) throw new Error(eLink.message);

    await supabaseAdmin.rpc("rpc_admin_access_link_confirm", {
      _attempt_id: attemptId,
      _target_profile_id: data.target_profile_id,
      _action_link: link?.properties?.action_link ?? null,
    });
    return { ok: true, action_link: link?.properties?.action_link, attempt_id: attemptId };
  });

/** A10/A11 — extras. */
export const grantExtraPermission = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { user_profile_id: string; permission: string; reason: string }) => d)
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_admin_extra_permission_grant",
      { _target_profile_id: data.user_profile_id, _permission: data.permission, _reason: data.reason });
    if (error) throw new Error(error.message); return { ok: true };
  });

export const revokeExtraPermission = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { user_profile_id: string; permission: string; reason: string }) => d)
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_admin_extra_permission_revoke",
      { _target_profile_id: data.user_profile_id, _permission: data.permission, _reason: data.reason });
    if (error) throw new Error(error.message); return { ok: true };
  });

/** A5/A6 — mudanças auditadas. */
export const changeUserRole = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string; new_role: AppRole; reason: string }) => d)
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_admin_user_role_change",
      { _target_profile_id: data.target_profile_id, _new_role: data.new_role, _reason: data.reason });
    if (error) throw new Error(error.message); return { ok: true };
  });

export const changeUserStatus = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string; new_status: UserStatus; reason: string }) => d)
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_admin_user_status_change_request",
      { _target_profile_id: data.target_profile_id, _new_status: data.new_status, _reason: data.reason });
    if (error) throw new Error(error.message);

    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    await supabaseAdmin.rpc("rpc_admin_user_status_change_confirm",
      { _target_profile_id: data.target_profile_id, _new_status: data.new_status });
    return { ok: true };
  });

/** R4 — matriz. */
export const listInvitationMatrix = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("rpc_admin_invitation_matrix");
    if (error) throw new Error(error.message);
    return data as any[];
  });

/** R5 — auditoria. */
export const listAuditRecent = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target?: string; limit?: number }) => d)
  .handler(async ({ data, context }) => {
    const { data: rows, error } = await context.supabase.rpc("rpc_admin_audit_recent",
      { _target: data.target ?? null, _limit: data.limit ?? 100 });
    if (error) throw new Error(error.message);
    return rows as any[];
  });
```

## 2. `src/hooks/use-current-profile.ts` (pós-v16)

```typescript
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getMyAccessState, type AccessState } from "@/lib/api/user-management.functions";

export function useCurrentProfile() {
  const fn = useServerFn(getMyAccessState);
  return useQuery<AccessState | null>({
    queryKey: ["current-user-access-state"],
    queryFn: () => fn(),
    staleTime: 60_000,
  });
}
```

## 3. `ProfileGate.tsx` (pós-v16, apenas trecho relevante)

```tsx
const { data: state, isLoading } = useCurrentProfile();
useEffect(() => {
  if (state?.needs_first_access) {
    finalizeFn().then(() => queryClient.invalidateQueries({ queryKey: ["current-user-access-state"] }));
  }
}, [state?.needs_first_access]);
if (state?.is_blocked) return <BlockedScreen reason={state.block_reason} />;
```

Fim.
