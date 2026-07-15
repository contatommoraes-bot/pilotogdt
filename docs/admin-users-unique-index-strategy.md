# admin-users-unique-index-strategy.md — estratégia de índices únicos

## Índices únicos criados

| índice | tabela | colunas | condição | motivo |
|---|---|---|---|---|
| `uir_active_email_uniq` | `user_invitation_requests` | `email` | `WHERE status IN ('pending_invite','invite_sent','abandon_pending')` | Não bloqueia reservas em `linked`, `expired`, `failed`, `abandoned`, `superseded` — permite superseding e histórico. |
| `user_roles.UNIQUE (user_id, role)` | `user_roles` | `(user_id, role)` | — | Evita duplicação de role concedida ao mesmo usuário. |
| implícito por `PK` | `audit_action_registry` | `action` | — | Ação única no registry. |
| implícito por `PK` | `role_action_whitelist` | `(role, action)` | — | Matriz idempotente. |
| implícito por `PK` | `extra_permissions_whitelist` | `permission` | — | — |

## `user_extra_permissions`

O SQL declara `ON CONFLICT (user_profile_id, permission)` em A10. Se a constraint UNIQUE ainda não existir (verificar em preflight), §D deve adicionar antes de A10 ser criado:

```sql
ALTER TABLE public.user_extra_permissions
  ADD CONSTRAINT user_extra_permissions_uniq UNIQUE (user_profile_id, permission);
```

Preflight query:
```sql
SELECT conname FROM pg_constraint
 WHERE conrelid='public.user_extra_permissions'::regclass AND contype='u';
```

## Comportamento sob concorrência

- Duas A10 concorrentes na mesma `(user_profile_id, permission)`: `ON CONFLICT DO UPDATE` — a segunda atualiza `granted_at`; consistente.
- Dois A1 concorrentes com o mesmo email pending: o segundo falha por `uir_active_email_uniq`. A retentativa correta é A3 ou A16.

Fim.
