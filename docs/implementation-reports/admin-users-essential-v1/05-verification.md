# Relatório 5 — Verificação (v1-r1)

## Estático
- `bunx tsgo --noEmit`: OK.
- Busca `rg "\.update\(" ... role|status`: nenhum caminho residual em
  `user_profiles` fora do adaptador oficial.
- `supabaseAdmin` em `user_profiles`: apenas leitura na listagem Admin
  Essencial e update de `full_name` em `updateUserProfile`.

## Contratos alinhados (SQL ↔ TS)
Retorno padronizado de cada RPC:
```
{ ok: boolean, noop: boolean, reason_code: string|null,
  target_profile_id: uuid|null, before: object|null, after: object|null }
```
- `same_role`, `already_disabled`, `already_active` são no-ops silenciosos
  (sem auditoria).
- `reactivate_transition_forbidden` e `status_transition_invalid` são erros
  bloqueantes e ganharam tradução dedicada no adaptador.

## Concorrência
Ordem inegociável nas três RPCs:
1. Valida `auth.uid()` e parâmetros;
2. `pg_advisory_xact_lock(738001)`;
3. `SELECT ... FROM user_profiles WHERE auth_user_id = auth.uid() FOR UPDATE`;
4. Reconfirma `role='admin' AND status='active'`;
5. `SELECT ... WHERE id = _target_profile_id FOR UPDATE`;
6. Máquina de estados + admin pool + UPDATE + auditoria (transacional).

`search_path` fechado como `pg_catalog, public, pg_temp` e funções internas
qualificadas (`pg_catalog.btrim`, `pg_catalog.char_length`,
`pg_catalog.pg_advisory_xact_lock`, `public.app_role`).

## Máquina de status
| Ação        | active → | pending →              | disabled → | outros                     |
|-------------|----------|------------------------|------------|----------------------------|
| disable     | disabled | disabled               | no-op      | `status_transition_invalid` |
| reactivate  | no-op    | `reactivate_transition_forbidden` | active | `status_transition_invalid` |

`pending → active` deve ocorrer apenas via fluxo de primeiro acesso
(convite/onboarding), fora do escopo desta versão.

## Acesso de disabled
- `ProfileGate` bloqueia render para `disabled`/`pending` (auditado).
- `has_role`/`is_admin`/`is_management` exigem `status='active'` (auditado).
- Após qualquer mutação Admin Essencial, o front invalida
  `["current-user-profile"]`; auto-desativação leva o próprio ator ao
  `/auth` no próximo tick do gate.

## Técnicos
UI Admin Essencial mostra apenas a contagem/lista de técnicos vinculados.
A ação `Gerenciar técnicos` redireciona para `/team`, que continua sendo o
módulo oficial (`team-management.functions.ts`) — nenhum caminho paralelo é
criado.

## Aplicação
Nenhum SQL foi executado. A aplicação depende de autorização explícita do
operador via ferramenta oficial de migrations.
