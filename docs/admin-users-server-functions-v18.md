# admin-users-server-functions-v18.md

Server functions TanStack (`createServerFn`, RLS via `requireSupabaseAuth`).

## Estado na fatia r3-a

O arquivo `docs/admin-users-server-functions-v18.ts` **permanece igual ao
r2** nesta fatia r3-a. O TypeScript **ainda não está alinhado** ao SQL
r3-a: continua chamando as 12 RPCs faltantes listadas na revisão do
usuário (`rpc_admin_user_invite_attempt_start`,
`rpc_admin_user_invite_attempt_confirm`,
`rpc_admin_user_disable_start`, `rpc_admin_user_disable_confirm`,
`rpc_admin_user_reactivate_start`, `rpc_admin_user_reactivate_confirm`,
`rpc_admin_access_link_start`, `rpc_admin_access_link_confirm`,
`rpc_admin_invitation_reconcile`, `rpc_admin_extra_permission_list`,
`rpc_admin_extra_permission_set`, `rpc_admin_user_list`), enquanto o SQL
publica apenas as 33 RPCs A/C/R originais.

Não revisar esta fatia como pacote funcional completo. O alinhamento
TS ↔ SQL ocorrerá no r3-b, junto com a criação real das 12 RPCs e do
teste automático `RPCs_TS EXCEPT RPCs_SQL = ∅`.

Nenhuma implementação está autorizada.
