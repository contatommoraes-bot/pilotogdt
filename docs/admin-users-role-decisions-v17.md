# admin-users-role-decisions-v17.md

## D1. Fonte autoritativa de role

**user_roles** (1:1, UNIQUE(user_id)). `user_profiles.role` permanece por
compatibilidade legada, mas **não é fonte** para autorização — todo helper
consulta `user_roles`. (B3, B9)

## D2. Histórico de role

`public.user_role_history` append-only. Nenhum `DELETE FROM user_roles` no
código do bloco. Mudanças são `UPDATE` em `user_roles` + `INSERT` em history.
(B3, B4)

## D3. Autoalteração e último admin

A5 proíbe autoalteração e proíbe rebaixamento do último admin ativo via
`admin_internal.lock_admin_pool()`. Destinos `supervisor`/`consulta` são
proibidos em A5. (B10)

## D4. Confirmação Admin

- Reserva com `requested_role = 'admin'` grava `admin_confirmed = TRUE` na A1.
- Promoção a admin em A5 marca `first_access_admin_confirmed = TRUE` no perfil
  destino. (B10)

## D5. Extras vs. role

A5 revoga extras que não estão na `extra_permissions_whitelist.applies_to_roles`
para a role destino. (B10, B20)

## D6. Auth ban/unban

Mudança de status para `disabled` cria op em `user_auth_pending_ops` e a server
function chama `auth.admin.updateUserById(..., { ban_duration })`. `active`
faz o oposto. Apenas alterar `user_profiles.status` **não** bloqueia o Auth
user. (B14)

Fim.
