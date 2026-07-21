# Relatório 2 — Contrato do Adaptador

Arquivo: `src/lib/api/admin-essential-users.functions.ts`

## Tipos públicos
- `AssignableRole = "admin" | "gerencia" | "coordenacao" | "supervisao"`
- `LegacyRole = "supervisor" | "consulta"`
- `AnyRole = AssignableRole | LegacyRole`
- `UserStatus = "active" | "pending" | "disabled"`
- `EssentialUserRow` (DTO consumida pela UI)
  - `profile_id`, `auth_user_id`, `email`, `full_name`
  - `role: AnyRole`, `role_is_legacy: boolean`
  - `status: UserStatus`
  - `created_at`, `updated_at`, `last_login_at`
  - `technicians: EssentialAssignedTechnician[]` (ativos)
- `MutationResult { ok, noop, reason_code?, target_profile_id?, before?, after? }`

## Server functions
- `listEssentialUsers()` — leitura; exige admin ativo.
- `changeUserRole({ target_profile_id, new_role, reason })` → RPC.
- `disableUser({ target_profile_id, reason })` → RPC.
- `reactivateUser({ target_profile_id, reason })` → RPC.

## Reuso homologado
Vínculo de técnicos usa `team-management.functions.ts` exclusivamente:
- `listTeamTechnicians`
- `assignTechniciansBatch`
- `unassignTechnician`

Estas server functions já operam sob `is_management`, gravam
`user_technician_assignments.assigned_by` e respeitam o unique key
`(user_profile_id, technician_id)`. Nenhuma escrita direta foi introduzida.

## Contrato de substituição futura por `user_roles`
Alterar somente o `handler` de `listEssentialUsers` e das mutações,
preservando `EssentialUserRow` e as assinaturas. UI e chamadas externas
permanecem inalteradas.

## Tradução de erros do Postgres
`translateRpcError` normaliza `admin_pool_would_be_empty`, `forbidden_actor`,
`target_not_found`, `role_not_assignable`, `reason_length_invalid`.

## Cast controlado
Como a migration não foi aplicada, `Database["public"]["Functions"]` ainda
não conhece as novas RPCs; usamos `(context.supabase as any).rpc(...)`
localmente nas 3 mutações. Após aplicação da migration + regeneração de tipos,
o cast pode ser removido.
