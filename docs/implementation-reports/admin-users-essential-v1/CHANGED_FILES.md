# Admin Essencial v1-r2 — Arquivos alterados

## Backend documental (NÃO aplicado)
- `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql` — inalterado
  em relação a r1. `search_path` fechado; advisory lock 738001; máquina de
  estados; proteção do Admin Pool; contrato padronizado.

## Adaptador TypeScript
- `src/lib/api/admin-essential-users.functions.ts`
  - `normalizeMutation` agora valida estritamente o envelope. Falha vira
    `rpc_response_invalid` → mensagem "Não foi possível confirmar o
    resultado da operação.".
  - `translateRpcError` reconhece `rpc_response_invalid`.
  - Handlers das três mutações capturam falhas de normalização e as
    traduzem antes de propagar.
  - Vínculos de técnicos permanecem somente leitura.

## Caminhos legados fechados
- `src/lib/api/user-management.functions.ts`
  - `inviteUser` → **stub** que rejeita com
    `provisioning_temporarily_disabled`. Não chama Auth nem banco.
    Removidos os fallbacks de listUsers/upsert de `user_profiles` com
    `role`/`status`.
  - `generateAccessLink` → **stub** que rejeita com
    `provisioning_temporarily_disabled`. Não retorna `action_link`.
  - `updateUserProfile` aceita apenas `{ id, full_name? }`. Payload
    contendo `role` ou `status` é rejeitado explicitamente.
  - `sendPasswordReset` mantido inalterado (fluxo independente).

- `src/pages/UserManagement.tsx`
  - Removidos: `InviteCard`, dropdown "Acessos" (reenviar convite /
    gerar link), `AccessLinkDialog`, imports de `inviteUser` e
    `generateAccessLink`, `Select` de perfil, botões de ativação.
  - Mantidos: visualização, reset de senha por e-mail para quem já
    acessou, diálogo de permissões extras.
  - Mensagem obrigatória: "Novas contas são provisionadas temporariamente
    pelo processo administrativo."

## UI Admin Essencial
- `src/pages/AdminUsersEssential.tsx`
  - Adicionada ação "Migrar perfil" para perfis legados.
  - Novo `MigrateDialog` com `Select` cujos itens são somente
    `admin | gerencia | coordenacao | supervisao`, motivo obrigatório
    3–500 caracteres, chamada a `changeUserRole`.
  - `Select` de role da linha permanece somente para perfis atribuíveis;
    perfis legados exibem badge "Legado" e a ação dedicada de migração.

## Navegação
- `src/components/AppSidebar.tsx` — sem novas alterações nesta rodada
  (item `/admin-users` já introduzido em r1).

## Documentação
- Relatórios 01–05 reescritos integralmente para refletir r2.
- `TEST_RESULTS.md` reescrito com comandos reais, códigos de saída e
  buscas estáticas completas.
- `POST_APPLY_PROBES.sql` completado com roteiro reproduzível
  (Sessão A / Sessão B) para os cenários de concorrência e auditoria.
- `ROLLBACK.md` mantido: como nada foi aplicado, rollback = reverter o
  arquivo SQL documental.
