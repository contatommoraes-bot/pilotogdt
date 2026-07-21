# Admin Essencial v1-r2 — Verificação

## Busca estática (nenhuma escrita direta em role/status)

Nenhum arquivo em `src/` grava `user_profiles.role` ou
`user_profiles.status` fora das três RPCs SECURITY DEFINER. Ver
`TEST_RESULTS.md` para os comandos e saídas.

Pontos verificados:
- `.update(` em `user_profiles`: somente `last_login_at` (touchLastLogin)
  e `full_name` (updateUserProfile);
- `.upsert(` em `user_profiles`: **removido** (o único chamador anterior
  era `inviteUser`, agora um stub sem acesso a banco);
- `.insert(` em `user_profiles`: nenhum;
- `supabaseAdmin.from("user_profiles").update(...)`: apenas `full_name`;
- referências residuais a `role` / `status` em objetos gravados: nenhuma.

## Provisionamento

- `inviteUser` e `generateAccessLink` são stubs que rejeitam antes de
  qualquer chamada a Auth ou banco. Nenhum `action_link` chega à UI.
- Nenhuma chamada funcional a `inviteUser` ou `generateAccessLink`
  permanece em `src/`.

## Contrato

- `normalizeMutation` valida estritamente o envelope das RPCs. Falhas de
  contrato viram `rpc_response_invalid` e a UI exibe "Não foi possível
  confirmar o resultado da operação.", sem toast de sucesso.

## UI

- `/admin-users` oferece migração de perfis legados via diálogo dedicado
  com `Select` cujos itens são somente os quatro atribuíveis.
- `Gestão de Usuários` (legada) exibe a mensagem "Novas contas são
  provisionadas temporariamente pelo processo administrativo."; contém
  apenas visualização, reset de senha por e-mail e permissões extras.

## Build & typecheck
Ver `TEST_RESULTS.md` para comandos executados, códigos de saída e
resumos de saída.

## Banco
Nenhuma migration ou SQL foi aplicado nesta rodada. A migration
documental permanece congelada em
`docs/migrations/20260721120000_admin_essential_v1_rpcs.sql`.
