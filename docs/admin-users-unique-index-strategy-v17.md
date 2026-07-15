# admin-users-unique-index-strategy-v17.md

## Unicidades garantidas

### user_roles (B3)
- `UNIQUE (user_id)` → 1:1 estrito auth.user → role.
- `UNIQUE (user_profile_id)` → 1:1 estrito perfil → role.

### user_invitation_requests (B11)
- Índice único parcial:
  ```sql
  CREATE UNIQUE INDEX uq_invitation_reserved_email_active
    ON public.user_invitation_requests(email)
    WHERE state = 'reserved';
  ```
  Impede duas reservas ativas para o mesmo email; múltiplas reservas
  históricas (`completed`, `failed`, `superseded`) coexistem sem conflito.

### user_profiles
- `UNIQUE (auth_user_id)` — preservado do estado atual.
- `UNIQUE (email)` — preservado (CITEXT via normalização em RPCs).

### metadata_incidents
- `UNIQUE (invitation_id)` — permite `ON CONFLICT ... DO UPDATE` para versionar
  o mesmo incidente sem gerar duplicatas (B18).

## Não-unicidades intencionais

- `user_role_history` — histórico irrestrito (append-only).
- `user_audit_log` — sem UNIQUE além de PK; múltiplos INSERTs esperados.

Fim.
