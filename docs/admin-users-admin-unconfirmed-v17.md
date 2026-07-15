# admin-users-admin-unconfirmed-v17.md

Cenário: perfil com role='admin' mas `first_access_admin_confirmed = FALSE`.

## Regra

- Perfis promovidos a admin **em A5** já saem com
  `first_access_admin_confirmed = TRUE` (aplicado dentro da RPC).
- Perfis criados pelo trigger `consume_invitation` herdam o valor da reserva
  `admin_confirmed`. Como A1 já grava `admin_confirmed = (role='admin')`, o
  fluxo canônico produz perfis Admin sempre confirmados.

## Excepcionalidades históricas

Perfis Admin legados sem confirmação existem em ambientes anteriores. O v17
**não altera dados** durante a migration (idempotência inerte). A regularização
individual pode ser feita via `docs/admin-users-role-repair-v17.sql`
(documento inerte), a ser aplicado sob autorização explícita — nunca dentro
da migration principal.

Consequência de compatibilidade:
- A17 rejeita finalize se `first_access_admin_confirmed = FALSE`, exigindo
  regularização prévia.

Fim.
