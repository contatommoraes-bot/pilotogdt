# Relatório 3 — Migration aditiva mínima (NÃO APLICADA)

Arquivo: `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql`

## Escopo estrito
Cria SOMENTE três funções:
- `public.rpc_admin_essential_change_role(_target_profile_id uuid, _new_role text, _reason text) → jsonb`
- `public.rpc_admin_essential_disable_user(_target_profile_id uuid, _reason text) → jsonb`
- `public.rpc_admin_essential_reactivate_user(_target_profile_id uuid, _reason text) → jsonb`

Não altera tabelas consolidadas, não cria `user_roles`, não implementa
convites, ban/unban, retries, watchdog ou reconciliação.

## Regras comuns
- `LANGUAGE plpgsql SECURITY DEFINER`.
- `SET search_path = public, pg_temp` (fechado).
- Rejeita `auth.uid() IS NULL`.
- Localiza o ator por `auth_user_id`; exige `status='active'` e `role='admin'`.
- Motivo obrigatório com 3–500 caracteres (`btrim`).
- `pg_advisory_xact_lock(738001)` ANTES de qualquer `FOR UPDATE`.
- Alvo bloqueado com `SELECT … FOR UPDATE`; rejeita se não existir.
- UPDATE + INSERT de auditoria na MESMA transação.
- `REVOKE EXECUTE … FROM PUBLIC, anon` + `GRANT EXECUTE … TO authenticated`.

## Chave de advisory lock
- **738001** (fixa e documentada, admin pool).
- Nenhuma função implantada usa esta chave (grep em `pg_proc.prosrc` não
  detectou conflito). Caso apareça futuramente, substituir antes de aplicar
  e atualizar este relatório.

## Ajustes de tipo vs. o solicitado
- `_new_role` chega como `text` e é convertido em `app_role`. Se o texto não
  for um valor válido do enum, `invalid_text_representation` é traduzido em
  `role_not_assignable`.
- `user_status` é enum: usamos literais `'active'` / `'disabled'`.
- Whitelist de roles atribuíveis: `admin`, `gerencia`, `coordenacao`,
  `supervisao`. `supervisor` e `consulta` NÃO são aceitas como destino.

## Proteção do último admin
Admin ativo := `role='admin' AND status='active'`. Bloqueio ocorre em:
- Rebaixamento de admin ativo (change_role para valor ≠ 'admin').
- Desativação de admin ativo (disable).

Após o advisory lock e o `FOR UPDATE` do alvo, executa
`SELECT count(*) FROM user_profiles WHERE role='admin' AND status='active'`.
Se `≤ 1`, lança `admin_pool_would_be_empty` (SQLSTATE `P0001`).

Cenários cobertos:
- Auto-desativação e auto-rebaixamento do último admin (o próprio ator
  é o alvo).
- Duas operações concorrentes tentando remover administradores diferentes
  (serializadas pelo `pg_advisory_xact_lock(738001)`).

Promoção de outro perfil a admin não é bloqueada.

## No-ops (sem auditoria)
- `change_role`: destino igual ao atual → `{ ok:true, noop:true, reason_code:'same_role' }`.
- `disable`: alvo já `disabled` → `{ ok:true, noop:true, reason_code:'already_disabled' }`.
- `reactivate`: alvo já `active` → `{ ok:true, noop:true, reason_code:'already_active' }`.

## Auditoria
Insere em `public.user_audit_log` com:
- `actor_user_id = auth.uid()`
- `actor_profile_id = perfil do ator`
- `target_user_profile_id = alvo`
- `action ∈ { user_role_changed, user_disabled, user_enabled }`
- `details = { source: 'admin_users_essential_v1', reason, before, after }`
- `created_at` = default (`now()`).

## Aplicação
**Nenhum SQL foi executado.** Para aplicar, o operador deve usar a ferramenta
oficial de migrations com autorização explícita.
