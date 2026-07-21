# Admin Essencial v1-r1 — Arquivos alterados

## Backend documental (NÃO aplicado)
- `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql`
  - `search_path` fechado como `pg_catalog, public, pg_temp`.
  - Ordem inegociável: validação → `pg_advisory_xact_lock(738001)` → ator
    `FOR UPDATE` → reconfirmação admin+active → alvo `FOR UPDATE` → máquina de
    estados → UPDATE + auditoria.
  - Máquina de estados fechada:
    - `disable`: `active|pending → disabled`; `disabled → no-op`; demais
      abortam com `status_transition_invalid`.
    - `reactivate`: `disabled → active`; `active → no-op`; `pending` gera
      `reactivate_transition_forbidden`; demais `status_transition_invalid`.
  - Contrato padronizado de retorno: `{ ok, noop, reason_code,
    target_profile_id, before, after }`.

## Adaptador TypeScript
- `src/lib/api/admin-essential-users.functions.ts`
  - `MutationResult` alinhado ao contrato SQL (`reason_code`,
    `target_profile_id`, `before`, `after` sempre presentes).
  - Erros brutos passam por `translateRpcError`; nunca vazam para a UI.
  - Novo tratamento de `reactivate_transition_forbidden` e
    `status_transition_invalid`.
  - Vínculos de técnicos não são mais mutados aqui — apenas listados.

## Caminhos legados fechados
- `src/lib/api/user-management.functions.ts` — `updateUserProfile` deixa de
  aceitar `role` e `status`; ignora esses campos e atualiza apenas
  `full_name`. Novo comentário JSDoc informa o novo caminho autoritativo.
- `src/pages/UserManagement.tsx`
  - Removidos: `Select` de role e botões `Ativar`/`Desativar`.
  - Adicionado: badge de role com marcador `Legado` para `supervisor`/`consulta`.
  - Cabeçalho passa a apontar explicitamente para `/admin-users` como caminho
    de mudanças de perfil/status.

## UI Admin Essencial
- `src/pages/AdminUsersEssential.tsx`
  - `navigate` de acesso não autorizado movido para `useEffect`.
  - Removidos vinculação/desvinculação de técnicos no diálogo dedicado; a
    coluna Técnicos permanece somente leitura e a ação `Gerenciar técnicos`
    redireciona para `/team`.
  - Após mutação, invalida `["admin-essential-users"]` e
    `["current-user-profile"]`; se o alvo for o próprio admin (por
    `auth_user_id`), o `ProfileGate` re-avalia e envia para `/auth` quando
    aplicável.
  - Removidos termos técnicos de `user_profiles.role/status` no texto.

## Navegação
- `src/components/AppSidebar.tsx` — adicionado item `/admin-users`
  (`adminOnly: true`) acima de `Gestão de Usuários`.

## Nenhuma alteração
- `src/components/ProfileGate.tsx` — já bloqueia `disabled/pending`.
- `src/lib/api/team-management.functions.ts` — reutilizado apenas via UI de
  Gestão de Equipe.
- Funções SQL `has_role`, `is_admin`, `is_management` — já exigem
  `status='active'` (auditado; nenhum patch necessário).
