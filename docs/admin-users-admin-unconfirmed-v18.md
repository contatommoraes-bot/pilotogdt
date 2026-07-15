# admin-users-admin-unconfirmed-v18.md

## Comportamento com Admin não confirmado

- Perfil admin com `first_access_admin_confirmed = FALSE` **não** aparece no
  pool de admins ativos para efeito de `lock_admin_pool` (o lock considera
  `user_profiles.status='active' AND user_roles.role='admin'`, sem checar a
  flag — mas A17 exige a flag para transicionar de `pending` para `active`).
- Portanto, um perfil admin `pending` não conta como admin ativo enquanto não
  finalizar o primeiro acesso.

## Auth ausente vs. Auth por parâmetro

Auth não é declarada ausente apenas por parâmetro. O A17 consulta `auth.users`
diretamente e verifica os quatro campos (`email_confirmed_at`,
`encrypted_password`, `banned_until`, `email`). Nenhum caminho depende de flag
externa.

## Recuperação

- Admin não confirmado pode receber `access_link kind='invite'` via A8/C6.
- Se `disabled`, R1 retorna `is_blocked=true` + `block_reason`.

Fim.
