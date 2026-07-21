# Admin Essencial v1-r2 — Gate e técnicos

## Gate de acesso
- `has_role`, `is_admin` e `is_management` (SQL) já exigem
  `user_profiles.status = 'active'`; nenhuma alteração foi necessária nesta
  rodada (auditado).
- `src/components/ProfileGate.tsx` bloqueia `disabled` / `pending` no
  frontend (comportamento existente, sem alteração).
- Após qualquer mutação em `/admin-users` (perfil, desativação, migração),
  a UI invalida `["current-user-profile"]` e `["admin-essential-users"]`.
  Quando o alvo for o próprio admin autenticado, o gate re-avalia e
  redireciona para `/auth` conforme o novo estado.

## Provisionamento (temporariamente desabilitado)
Nesta rodada, o provisionamento por Auth Admin ficou **fora do escopo**:
- `inviteUser` e `generateAccessLink` em
  `src/lib/api/user-management.functions.ts` são stubs que rejeitam com a
  mensagem "Novas contas são provisionadas temporariamente pelo processo
  administrativo." Não chamam Auth nem banco.
- `updateUserProfile` aceita **apenas** `{ id, full_name? }`. Qualquer
  payload contendo `role` ou `status` é rejeitado explicitamente pela
  validação de entrada (não é ignorado silenciosamente).
- A tela `Gestão de Usuários` (`src/pages/UserManagement.tsx`) não
  contém mais o `InviteCard`, o dropdown "Acessos" (reenviar convite /
  gerar link) nem o `AccessLinkDialog`. `action_link` nunca é retornado
  para a UI.
- Reset de senha por e-mail (`sendPasswordReset`) permanece disponível
  como fluxo independente, apenas para usuários que já realizaram o
  primeiro acesso.

## Técnicos
- Vínculos de técnicos são **somente leitura** no Admin Essencial.
  A coluna "Técnicos" exibe apenas contagem/tooltip.
- Toda mutação de vínculo/desvínculo ocorre em `/team` via
  `src/lib/api/team-management.functions.ts`. O adaptador Admin Essencial
  não expõe (e nunca chamou) `assignTechniciansBatch` ou
  `unassignTechnician`.

## Migração de perfis legados
- Usuários com `role ∈ { supervisor, consulta }` continuam exibindo badge
  "Legado" na tela `/admin-users`.
- Ação dedicada "Migrar perfil" abre um diálogo próprio (não um `Select`
  controlado com valor legado ausente das opções) que permite escolher
  **apenas** um destino entre `admin | gerencia | coordenacao | supervisao`
  e exige motivo (3–500 caracteres). O submit chama
  `rpc_admin_essential_change_role` e a lista é atualizada após sucesso.
